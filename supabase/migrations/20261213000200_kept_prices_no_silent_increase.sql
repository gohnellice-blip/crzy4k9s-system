-- Paste-in 108: keep existing client prices; no price goes up without the client's OK (Dec 13, 2026).
-- Ellice (Dec 13): "Keep existing client prices. Prices should only change with client acknowledgement.
--   Fair on both ends as much as is reasonable. Price lowering is auto, only kicks in when criteria is met."
--  1. Kept prices for monthly services: every current DaySmart monthly-program pet keeps its last price
--     (pet_kept_prices kinds nails / then_some / ebb, like grooms already have). Changed only by staff, with the client's OK.
--  2. A move or cancel that would RAISE an upcoming monthly price never changes it by itself:
--       - the salon's doing (Salon closed, declined request): the price simply stays;
--       - anything else: the price stays, the new price waits on the visit (price_pending), and staff get a
--         "Price check" in Requests with a ready-to-send text offering a day that keeps the program price.
--         Staff choose: send the text, "Client OK'd the new price", or "Keep the program price".
--     A LOWER price still applies automatically (only when the rule's criteria are met).
--     If the visit moves back onto the schedule, the waiting price and the Price check clear by themselves.

alter table public.appointment_items add column if not exists price_pending numeric(10,2);
comment on column public.appointment_items.price_pending is 'A higher price waiting for the client''s OK (108). quoted_price is unchanged until then.';

do $$
declare c text;
begin
  for c in select conname from pg_constraint where conrelid = 'public.pet_kept_prices'::regclass and contype = 'c'
              and pg_get_constraintdef(oid) like '%kind%' loop
    execute format('alter table public.pet_kept_prices drop constraint %I', c);
  end loop;
end $$;
alter table public.pet_kept_prices add constraint pet_kept_prices_kind_check
  check (kind in ('groom', 'bath_tidy', 'nails', 'then_some', 'ebb'));

-- Fill: each current monthly-program pet (DaySmart program line done in the last 6 months, or booked ahead)
-- keeps the price of its last done visit of that kind. A price already kept is never overwritten.
insert into public.pet_kept_prices (pet_id, kind, price, source, note)
select v.pet_id, v.kind, v.price, 'daysmart', 'Kept from DaySmart (paste-in 108): last price ' || to_char(v.last_done, 'Mon DD, YYYY')
  from (select i.pet_id, private.visit_family(i.service_id, i.description) kind,
               (array_agg(i.quoted_price order by a.starts_at desc) filter (where a.status = 'done'))[1] price,
               max(private.local_date(a.starts_at)) filter (where a.status = 'done') last_done,
               bool_or(a.status = 'booked' and a.starts_at > now()) booked_ahead
          from public.appointments a join public.appointment_items i on i.appointment_id = a.id
         where a.source = 'daysmart' and i.service_id is null
           and private.visit_family(i.service_id, i.description) is not null
         group by 1, 2) v
  join public.pets p on p.id = v.pet_id and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat')
  join public.clients c on c.id = p.client_id and not coalesce(c.is_test, false)
 where v.price is not null and (v.last_done > private.local_date(now()) - 183 or v.booked_ahead)
on conflict (pet_id, kind) do nothing;

-- The one rule (107), now with kept prices first and the last on-schedule day.
create or replace function private.program_pick(p_pet uuid, p_service uuid, p_day date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  s public.services; pick public.services; pl public.schedule_plans;
  last date; gap integer; win integer; rule text;
  grace jsonb := (select value from public.app_settings where key = 'program_grace');
  four public.services; eight public.services; single public.services; kept numeric;
begin
  select * into s from public.services where id = p_service;
  if s.id is null or s.program_family is null then return null; end if;
  if s.program_family = 'nails' then
    select * into four from public.services where program_family = 'nails' and name = 'Nail Trim, 4-week plan';
    select * into eight from public.services where program_family = 'nails' and name = 'Nail Trim, up to 8-week plan';
    select * into single from public.services where program_family = 'nails' and name = 'Nail Trim, single';
  end if;
  -- 108: a pet's own kept price (Ellice: "keep existing client prices") wins. It only changes with the client's OK.
  select k.price into kept from public.pet_kept_prices k where k.pet_id = p_pet and k.kind = s.program_family;
  if kept is not null then
    pick := case when s.program_family = 'nails' then four else s end;
    return jsonb_build_object('service', pick.id, 'name', pick.name, 'price', kept, 'rule', 'kept',
      'programPrice', kept, 'regularPrice', coalesce(s.alacarte_price, single.base_price, s.base_price),
      'minutes', pick.planned_minutes);
  end if;
  -- A year plan for this pet and this kind of service, still running.
  select pl0.* into pl from public.schedule_plans pl0 join public.services ps on ps.id = pl0.service_id
   where pl0.pet_id = p_pet and pl0.status in ('approved', 'booked') and ps.program_family = s.program_family
     and exists (select 1 from public.schedule_plan_items it where it.plan_id = pl0.id
                  and private.local_date(it.starts_at) >= p_day - 63)
   order by pl0.created_at desc limit 1;
  if pl.id is not null then
    last := private.last_visit_before(p_pet, p_day);
    gap := p_day - last;
    win := case when coalesce(pl.interval_weeks, 4) <= 4 then 35 else 63 end;
    rule := case when gap is not null and gap <= win then 'program' else 'regular' end;
  elsif grace is not null and (grace ->> 'until' is null or p_day < (grace ->> 'until')::date)
        and exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                     where i.pet_id = p_pet and a.status = 'done'
                       and private.visit_family(i.service_id, i.description) = s.program_family
                       and private.local_date(a.starts_at) < (grace ->> 'visitsBefore')::date) then
    -- Already a monthly client before 107: today's rule (nails by how long since the last visit; others the program price).
    last := private.last_visit_before(p_pet, p_day, true);
    gap := p_day - last;
    rule := 'grace';
  else
    rule := 'regular';
  end if;

  if s.program_family = 'nails' then
    pick := case
      when rule = 'regular' then single
      when rule = 'program' and gap <= 35 then four
      when rule = 'program' then eight
      when gap <= 35 then four
      when gap <= 63 then eight
      else single end;
    return jsonb_build_object('service', pick.id, 'name', pick.name, 'price', pick.base_price,
      'rule', case when rule = 'grace' and pick.id = single.id then 'regular' else rule end,
      'programPrice', four.base_price, 'regularPrice', single.base_price, 'minutes', pick.planned_minutes,
      'onScheduleBy', case when pl.id is not null and last is not null then last + win end);
  end if;
  return jsonb_build_object('service', s.id, 'name', s.name,
    'price', case when rule = 'regular' then coalesce(s.alacarte_price, s.base_price) else s.base_price end,
    'rule', rule, 'programPrice', s.base_price, 'regularPrice', coalesce(s.alacarte_price, s.base_price),
    'minutes', s.planned_minutes,
    'onScheduleBy', case when pl.id is not null and last is not null then last + win end);
end;
$$;

-- The text staff can send (ONE wording, approved by Ellice before use).
-- $32 / $109.99 (no ".00" on whole dollars).
create or replace function private.dollars(p numeric)
returns text language sql immutable set search_path = '' as $$
  select '$' || case when p = trunc(p) then trunc(p)::text else to_char(p, 'FM999999990.00') end
$$;

create or replace function private.price_check_text(p_first text, p_pet text, p_day date, p_weeks integer,
                                                   p_by date, p_now numeric, p_new numeric)
returns text language sql stable security definer set search_path = '' as $$
  select 'Hi ' || coalesce(nullif(btrim(p_first), ''), 'there') || ', it''s Crzy4k9s & Cats 2. ' || p_pet || '''s visit on '
    || to_char(p_day, 'FMDay, Mon FMDD') || ' is now outside ' || p_pet || '''s ' || p_weeks || '-week schedule. '
    || case when p_by is not null and p_by >= private.local_date(now())
            then 'To keep the program price (starting at ' || private.dollars(p_now) || ' plus HST), we can move it to a day on or before '
                 || to_char(p_by, 'FMDay, Mon FMDD') || '. '
            else '' end
    || 'Otherwise the regular price applies (starting at ' || private.dollars(p_new) || ' plus HST). '
    || 'Just reply and we''ll sort it out with you.'
$$;

-- Re-check a pet's upcoming monthly visits after a move or cancel. Lower = applied. Higher = waits for the client's OK.
drop function if exists private.reprice_program(uuid);
create or replace function private.reprice_program(p_pet uuid, p_salon boolean default false)
returns integer language plpgsql security definer set search_path = '' as $$
declare r record; pick jsonb; newp numeric; n integer := 0; pet public.pets; cl public.clients; plan_weeks integer; by_day date;
begin
  select * into pet from public.pets where id = p_pet;
  select * into cl from public.clients where id = pet.client_id;
  for r in select i.id, i.service_id, i.quoted_price, i.price_pending, i.price_rule, i.description, a.id appt, a.starts_at, s.name svc_name
             from public.appointment_items i join public.appointments a on a.id = i.appointment_id
             join public.services s on s.id = i.service_id
            where i.pet_id = p_pet and a.status in ('booked', 'requested') and a.starts_at > now()
              and i.price_rule in ('program', 'regular') and i.final_price is null and i.perk is null
            order by a.starts_at loop
    pick := private.program_pick(p_pet, r.service_id, private.local_date(r.starts_at));
    if pick is null then continue; end if;
    newp := (pick ->> 'price')::numeric;
    perform set_config('crzy.program_reprice', '1', true);
    if newp <= r.quoted_price then
      -- Same or lower: applied (and any waiting higher price is cleared: back on schedule).
      if newp < r.quoted_price or (pick ->> 'service')::uuid <> r.service_id or r.price_pending is not null then
        perform set_config('crzy.price_reason', 'Schedule price (system): back on schedule or lower', true);
        update public.appointment_items
           set service_id = (pick ->> 'service')::uuid, quoted_price = newp, price_rule = pick ->> 'rule', price_pending = null,
               description = case when description = r.svc_name then pick ->> 'name' else description end
         where id = r.id;
        update public.requests set done = true, status = 'approved', handled_at = now(),
               details = details || jsonb_build_object('resolved', 'Back on schedule: the program price stays')
         where kind = 'other' and not done and details ->> 'priceCheck' = r.id::text;
        n := n + 1;
      end if;
    elsif not p_salon and r.price_pending is distinct from newp then
      -- Higher: never by itself. The price stays; the new price waits for the client's OK; staff get a Price check.
      update public.appointment_items set price_pending = newp where id = r.id;
      if not exists (select 1 from public.requests where kind = 'other' and not done and details ->> 'priceCheck' = r.id::text) then
        select pl.interval_weeks into plan_weeks from public.schedule_plans pl join public.services ps on ps.id = pl.service_id
         where pl.pet_id = p_pet and pl.status in ('approved', 'booked')
           and ps.program_family = (select x.program_family from public.services x where x.id = r.service_id)
         order by pl.created_at desc limit 1;
        by_day := (pick ->> 'onScheduleBy')::date;
        insert into public.requests (kind, client_id, status, details)
        values ('other', cl.id, 'pending', jsonb_build_object(
          'priceCheck', r.id, 'visit', r.appt, 'pet', pet.name, 'service', r.description,
          'summary', to_char(r.starts_at at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM')
                     || ': now outside ' || pet.name || '''s ' || coalesce(plan_weeks, 4) || '-week schedule',
          'notes', 'The price stays ' || private.dollars(r.quoted_price) || ' until the client OKs '
                   || private.dollars(newp) || case when by_day is not null
                      then '. Any day on or before ' || to_char(by_day, 'Dy Mon FMDD') || ' keeps the program price.' else '.' end,
          'current', r.quoted_price, 'pending', newp, 'keepBy', by_day,
          'draft', private.price_check_text(cl.first_name, pet.name, private.local_date(r.starts_at),
                                            coalesce(plan_weeks, 4), by_day, r.quoted_price, newp)));
      end if;
      n := n + 1;
    end if;
    perform set_config('crzy.program_reprice', '', true);
    perform set_config('crzy.price_reason', '', true);
  end loop;
  return n;
end;
$$;

create or replace function private.reprice_after_move()
returns trigger language plpgsql security definer set search_path = '' as $$
declare p uuid; salon boolean;
begin
  if new.starts_at is not distinct from old.starts_at and new.status is not distinct from old.status then return null; end if;
  -- The salon's own cancellations never cost the client more.
  salon := new.status = 'cancelled' and (coalesce(new.cancel_reason, '') like 'Salon closed%' or coalesce(new.cancel_reason, '') = 'Online request declined');
  for p in select distinct pet_id from public.appointment_items where appointment_id = new.id and pet_id is not null loop
    perform private.reprice_program(p, salon);
  end loop;
  return null;
end;
$$;

-- Staff answer a Price check: the client OK'd the new price, or keep the program price.
create or replace function public.price_check_answer(p_request uuid, p_choice text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.requests; it public.appointment_items;
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  if p_choice not in ('accept', 'keep') then raise exception 'Choose accept or keep.'; end if;
  select * into r from public.requests where id = p_request and kind = 'other' and details ? 'priceCheck';
  if r.id is null then raise exception 'That price check was not found.'; end if;
  select * into it from public.appointment_items where id = (r.details ->> 'priceCheck')::uuid;
  perform set_config('crzy.program_reprice', '1', true);
  if p_choice = 'accept' and it.id is not null and it.price_pending is not null then
    perform set_config('crzy.price_reason', 'Client OK''d the regular price', true);
    update public.appointment_items set quoted_price = price_pending, price_pending = null, price_rule = 'regular' where id = it.id;
  elsif p_choice = 'keep' and it.id is not null then
    -- Kept on purpose: never re-priced automatically again (staff can still change it by hand).
    update public.appointment_items set price_pending = null, price_rule = 'staff' where id = it.id;
  end if;
  perform set_config('crzy.program_reprice', '', true);
  perform set_config('crzy.price_reason', '', true);
  update public.requests set done = true, status = case when p_choice = 'accept' then 'approved' else 'denied' end,
         handled_at = now(), handled_by = (select auth.uid()),
         details = details || jsonb_build_object('resolved', case when p_choice = 'accept' then 'Client OK''d the new price' else 'Kept the program price' end)
   where id = r.id;
  return jsonb_build_object('ok', true);
end;
$$;
revoke all on function public.price_check_answer(uuid, text) from public;
grant execute on function public.price_check_answer(uuid, text) to authenticated;
