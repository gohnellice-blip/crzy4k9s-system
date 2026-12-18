-- SH-25 Touch-Up Visit (Ellice, Dec 18, 2026: name, price and "yes build").
--   * A new menu item: nails, eyes and ears between grooms, $25 plus HST.
--   * Only for pets on a full-service annual schedule (every 6 weeks or less), one per grooming cycle
--     (one between one groom and the next).
--   * Clients book it online straight to the times, like the VIP visit; it books instantly.
--   * Staff can book it for any pet (staff can override anything).
--   * "Nail Trim and Then Some" is unchanged. The VIP complimentary visit is unchanged.
--   * Breath Spray is for dogs only (Ellice, Dec 18: the spray isn't made for cats).
-- Visits already booked are not touched. Safe to run twice.

-- 1. The menu item. Same length as Then Some; same groomers as Then Some.
insert into public.services (name, species, base_price, planned_minutes, groomers_needed, online_bookable,
                             is_nail_service, category, sort_order, notes)
select 'Touch-Up Visit (nails, eyes, ears)', 'any', 25.00, 30, 1, true, false, 'nails', 308,
       'Flat $25 plus HST. One per grooming cycle, for pets on a full-service annual schedule.'
 where not exists (select 1 from public.services where name = 'Touch-Up Visit (nails, eyes, ears)');

insert into public.service_staff (service_id, staff_id, pet_species, role)
select t.id, ss.staff_id, ss.pet_species, ss.role
  from public.services t
  join public.services s on s.name ilike 'Nail Trim and Then Some%'
  join public.service_staff ss on ss.service_id = s.id
 where t.name = 'Touch-Up Visit (nails, eyes, ears)'
on conflict do nothing;

create or replace function private.touch_up_service() returns uuid
language sql stable security definer set search_path = '' as $$
  select id from public.services where active and name = 'Touch-Up Visit (nails, eyes, ears)' order by sort_order limit 1
$$;
revoke all on function private.touch_up_service() from public;

-- 2. Can this pet have a Touch-Up Visit now?
--   ok          : yes
--   no_schedule : no full-service annual schedule (approved, 6 weeks or less, still running)
--   no_groom    : no groom yet to count the cycle from
--   used        : a Touch-Up is already booked or done since the last groom
create or replace function private.touch_up_status(p_pet uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
declare pet public.pets; last_groom timestamptz; today date := (now() at time zone 'America/Toronto')::date;
begin
  select * into pet from public.pets where id = p_pet and status = 'active';
  if pet.id is null then return 'no_schedule'; end if;
  if not exists (
    select 1 from public.schedule_plans pl join public.services s on s.id = pl.service_id
     where pl.pet_id = p_pet and pl.status in ('approved', 'booked') and pl.interval_weeks <= 6
       and s.category in ('groom', 'bath_tidy', 'specialist')
       and exists (select 1 from public.schedule_plan_items it where it.plan_id = pl.id
                    and private.local_date(it.starts_at) >= today - 63)) then
    return 'no_schedule';
  end if;
  select max(a.starts_at) into last_groom
    from public.appointment_items i join public.appointments a on a.id = i.appointment_id
    join public.services s on s.id = i.service_id
   where i.pet_id = p_pet and s.category in ('groom', 'bath_tidy', 'specialist')
     and (a.status = 'done' or (a.status = 'booked' and a.ends_at < now()));
  if last_groom is null then return 'no_groom'; end if;
  -- Counted by the menu item, so a Touch-Up booked by staff counts too.
  if exists (select 1 from public.appointment_items i join public.appointments a on a.id = i.appointment_id
              where i.pet_id = p_pet and i.service_id = private.touch_up_service()
                and a.status in ('requested', 'booked', 'done') and a.starts_at > last_groom) then
    return 'used';
  end if;
  return 'ok';
end;
$$;
revoke all on function private.touch_up_status(uuid) from public;

-- 3. For the client's booking screen: which pets can have one now.
create or replace function public.site_touch_up(p_code text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  return jsonb_build_object('ok', true, 'service', private.touch_up_service(),
    'price', (select base_price from public.services where id = private.touch_up_service()),
    -- What nails, eyes and ears cost on their own (Then Some, not on a schedule), for "normally $X".
    'regular', (select coalesce(alacarte_price, base_price) from public.services
                 where active and name ilike 'Nail Trim and Then Some%' order by sort_order limit 1),
    'pets', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'status', private.touch_up_status(p.id))
                                       order by p.name)
                        from public.pets p where p.client_id = c.id and p.status = 'active' and p.merged_into is null), '[]'::jsonb));
end;
$$;
revoke all on function public.site_touch_up(text) from public;
grant execute on function public.site_touch_up(text) to anon, authenticated;

-- 4. Online booking: only eligible pets, books instantly, flat price (no Catch-up / Reset note).
--    Only these lines of site_book change; stops (and saves nothing) if a line isn't where expected.
do $patch$
declare
  def text := pg_get_functiondef('public.site_book(jsonb)'::regprocedure);
  r text[];
begin
  if def like '%private.touch_up_status%' then return; end if;
  foreach r slice 1 in array array[
    [$a$  if (p ->> 'flagged') = 'true' and (p ->> 'acknowledged') is distinct from 'true' then$a$,
     $b$  -- Touch-Up Visit (SH-25): pets on a full-service annual schedule, one per grooming cycle.
  if svc.id = private.touch_up_service() and private.touch_up_status(pet.id) <> 'ok' then
    return jsonb_build_object('ok', false, 'error', 'touch_up', 'status', private.touch_up_status(pet.id));
  end if;
  if (p ->> 'flagged') = 'true' and (p ->> 'acknowledged') is distinct from 'true' then$b$],
    [$a$rule := case when vip then jsonb_build_object('mode', 'instant', 'why', 'vip')$a$,
     $b$rule := case when vip then jsonb_build_object('mode', 'instant', 'why', 'vip')
               when svc.id = private.touch_up_service() then jsonb_build_object('mode', 'instant', 'why', 'touch_up')$b$],
    [$a$case when vip or pick is not null then null when late$a$,
     $b$case when vip or pick is not null or svc.id = private.touch_up_service() then null when late$b$]
  ] loop
    if position(r[1] in def) = 0 then raise exception 'site_book has changed; nothing was saved. Tell Claude: %', r[1]; end if;
    def := replace(def, r[1], r[2]);
  end loop;
  execute def;
end
$patch$;

-- 5. Breath Spray: dogs only (Ellice, Dec 18). Cats no longer see it on the menu or can book it.
update public.services set species = 'dog' where name = 'Breath Spray' and species <> 'dog';
delete from public.service_staff ss using public.services s
 where ss.service_id = s.id and s.name = 'Breath Spray' and ss.pet_species = 'cat';
