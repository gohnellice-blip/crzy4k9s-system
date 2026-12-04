-- =====================================================================
-- Kept prices: a pet's own price for full groom / bath & tidy (Ellice, Dec 4)
--
-- Plain English:
--   * Some pets keep their own price (e.g. Benni: $99 full groom, $88 bath &
--     tidy). DaySmart stored a price per pet; we copy each pet's most recent
--     DaySmart price for full groom and for bath & tidy as their kept price.
--   * Estimates, online bookings, Plan the year and staff bookings then use
--     the kept price instead of the menu price (catch-up / reset timing still
--     applies on top). A price changed by hand on an appointment stays as set.
--   * Staff can see, change or remove kept prices (staff screen → a pet's
--     details, and the Requests tab list). Every kept price is logged.
-- =====================================================================

create table if not exists public.pet_kept_prices (
  pet_id     uuid not null references public.pets (id) on delete cascade,
  kind       text not null check (kind in ('groom', 'bath_tidy')),
  price      numeric(10,2) not null check (price >= 0),
  source     text not null default 'staff' check (source in ('daysmart', 'staff')),
  note       text,
  updated_at timestamptz not null default now(),
  updated_by uuid references public.staff (id) on delete set null,
  primary key (pet_id, kind)
);
alter table public.pet_kept_prices enable row level security;
drop policy if exists "staff: full access" on public.pet_kept_prices;
create policy "staff: full access" on public.pet_kept_prices for all to authenticated
  using ((select private.is_staff())) with check ((select private.is_staff()));
grant select, insert, update, delete on public.pet_kept_prices to authenticated;

-- The price for this pet and service: their kept price if they have one, else the menu price.
-- Catch-up / reset timing is added on top the same way as the menu price.
create or replace function private.price_for(p_pet uuid, p_service uuid, p_days_late integer default 0)
returns numeric language plpgsql stable security definer set search_path = '' as $$
declare s public.services; kept numeric; pct numeric := 0;
begin
  select * into s from public.services where id = p_service;
  if s.category in ('groom', 'bath_tidy') then
    select price into kept from public.pet_kept_prices where pet_id = p_pet and kind = s.category;
  end if;
  if kept is null then return public.quote_price(p_service, 0, p_days_late); end if;
  select coalesce(max((r.details ->> 'percent_of_base')::numeric), 0) into pct
    from public.price_rules r
   where r.kind = 'timing_tier' and r.active
     and coalesce(p_days_late, 0) >= (r.details ->> 'min_days_late')::integer
     and (r.details ->> 'max_days_late' is null or coalesce(p_days_late, 0) <= (r.details ->> 'max_days_late')::integer);
  return case when pct = 0 then kept else public.round_to_99(kept + kept * pct / 100) end;
end;
$$;
revoke all on function private.price_for(uuid, uuid, integer) from public;

-- When a groom or bath & tidy line is booked (or its service changed), use the kept price.
create or replace function private.apply_kept_price()
returns trigger language plpgsql security definer set search_path = '' as $$
declare starts timestamptz; kept_kind text;
begin
  if new.service_id is null or new.pet_id is null then return new; end if;
  select category into kept_kind from public.services where id = new.service_id;
  if kept_kind not in ('groom', 'bath_tidy')
     or not exists (select 1 from public.pet_kept_prices where pet_id = new.pet_id and kind = kept_kind) then
    return new;
  end if;
  select starts_at into starts from public.appointments where id = new.appointment_id;
  new.quoted_price := private.price_for(new.pet_id, new.service_id,
                        coalesce(private.days_late_for(new.pet_id, private.local_date(starts)), 0));
  return new;
end;
$$;
drop trigger if exists appointment_items_kept_price on public.appointment_items;
create trigger appointment_items_kept_price before insert or update of service_id on public.appointment_items
  for each row execute function private.apply_kept_price();

-- Copy each pet's most recent DaySmart price (upcoming first, else the last 12 months).
insert into public.pet_kept_prices (pet_id, kind, price, source, note)
select distinct on (i.pet_id, k.kind) i.pet_id, k.kind, i.quoted_price, 'daysmart', 'From DaySmart: ' || i.description
  from public.appointment_items i
  join public.appointments a on a.id = i.appointment_id
  join public.pets p on p.id = i.pet_id and p.status = 'active'
  cross join lateral (select case
      when i.description ~* 'bath' then 'bath_tidy'
      when i.description ~* 'full service|groom|hand ?strip|haircut|shave' and i.description !~* 'nail|consult|matting|pelt' then 'groom'
    end as kind) k
 where i.service_id is null and k.kind is not null and coalesce(i.quoted_price, 0) > 0
   and a.status in ('booked', 'done') and a.starts_at > now() - interval '12 months'
 order by i.pet_id, k.kind, (a.starts_at > now()) desc, case when a.starts_at > now() then a.starts_at end asc, a.starts_at desc
on conflict (pet_id, kind) do nothing;

create or replace function public.site_available(p_code text, p_pet uuid, p_service uuid, p_from date, p_days integer default 7)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p_code);
  today date := (now() at time zone 'America/Toronto')::date;
  d date; result jsonb := '[]'::jsonb; times jsonb; late integer;
  svc public.services;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  if not exists (select 1 from public.pets where id = p_pet and client_id = c.id and status = 'active') then
    return jsonb_build_object('ok', false, 'error', 'pet');
  end if;
  select * into svc from public.services where id = p_service and active and online_bookable and not needs_consult;
  if svc.id is null then return jsonb_build_object('ok', false, 'error', 'service'); end if;
  perform set_config('crzy.skip_rules', '', true);  -- clients never skip rules
  for d in select generate_series(greatest(coalesce(p_from, today), today),
                                  least(greatest(coalesce(p_from, today), today) + least(greatest(coalesce(p_days, 7), 1), 14) - 1, today + 60),
                                  interval '1 day')::date loop
    select coalesce(jsonb_agg(to_char(t at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI') order by t), '[]'::jsonb)
      into times from private.client_starts(p_pet, p_service, d) t;
    late := private.days_late_for(p_pet, d);
    result := result || jsonb_build_object('date', d, 'times', times,
      'estimate', private.price_for(p_pet, p_service, late),
      'timing', case when late between 8 and 28 then 'Catch-up' when late > 28 then 'Reset' else '' end);
  end loop;
  return jsonb_build_object('ok', true, 'days', result, 'last_day', today + 60);
end;
$$;

create or replace function public.site_plans(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  return jsonb_build_object('ok', true, 'plans', coalesce((select jsonb_agg(jsonb_build_object(
      'id', pl.id, 'pet', p.name, 'species', p.species, 'service', s.name, 'weeks', pl.interval_weeks,
      'groomer', coalesce(st.display_name, ''),
      'estimate', private.price_for(pl.pet_id, s.id, 0),
      'visits', (select jsonb_agg(to_char(i.starts_at at time zone 'America/Toronto', 'FMDy Mon FMDD, YYYY "at" FMHH12:MI AM') order by i.starts_at)
                   from public.schedule_plan_items i where i.plan_id = pl.id)) order by pl.created_at)
    from public.schedule_plans pl join public.pets p on p.id = pl.pet_id join public.services s on s.id = pl.service_id
    left join public.staff st on st.id = pl.staff_id
   where pl.client_id = c.id and pl.status = 'sent'), '[]'::jsonb));
end;
$$;
