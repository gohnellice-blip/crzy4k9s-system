-- Paste-in 107: program prices = an approved year plan; one price rule everywhere; new menu rows (Dec 13, 2026).
-- Ellice (Dec 12): monthly services are BUNDLED at a reduced price for clients on a routine year plan.
-- Everyone else pays the à la carte price for the same service. Estimates only: every price is "starting at", plus HST.
--
--  1. Menu: à la carte prices for the monthly services; cats priced by weight (up to 15 lb / over 15 lb);
--     Brushing / Combing and Small Area Matting Removal become à la carte with condition tiers (set at check-in).
--  2. ONE rule: private.program_pick() decides the price of a monthly service for a pet on a day.
--     A trigger on appointment_items applies it to EVERY new line (client booking, staff booking, check-in,
--     text helper, year plans), so no screen can show or save a different price.
--  3. Program = an approved (or staff-booked) year plan for that pet and that kind of service, and the visit is
--     on schedule: within 35 days of the previous visit (4-week plan) or 63 days (up to 8-week plan).
--  4. Transition: pets who already had a monthly service before today keep today's price rule until their
--     year plan is approved (app_settings.program_grace). No real client's price changes.
--  5. A visit that moves (or a cancelled visit that opens a gap) re-checks the price of the pet's upcoming
--     monthly visits. Prices staff typed in by hand are never touched. Every change is logged in price_changes.

-- ---------- 1. Menu ----------
alter table public.services add column if not exists alacarte_price numeric(10,2);
alter table public.services add column if not exists program_family text;
comment on column public.services.alacarte_price is 'Price when the pet is NOT on a year plan for this service (107). Null = one price for everyone.';
comment on column public.services.program_family is 'Monthly services priced by year plan (107): nails, then_some, ebb.';
alter table public.appointment_items add column if not exists price_rule text;
comment on column public.appointment_items.price_rule is 'How a monthly service was priced (107): program, regular, grace (old price kept), staff (typed by hand).';

update public.services set program_family = 'nails'
 where name in ('Nail Trim, 4-week plan', 'Nail Trim, up to 8-week plan', 'Nail Trim, single');
update public.services set program_family = 'then_some', alacarte_price = 59
 where name = 'Nail Trim and Then Some (nails, eyes, ears)';
update public.services set notes = 'Program price on a year plan; à la carte $59 otherwise.'
 where name = 'Nail Trim and Then Some (nails, eyes, ears)' and notes = 'Starting at $32.';
update public.services set program_family = 'ebb', alacarte_price = 99  where name = 'Nail Trim Extraordinaire, dog up to 40 lb';
update public.services set program_family = 'ebb', alacarte_price = 119 where name = 'Nail Trim Extraordinaire, dog over 40 lb';
update public.services set program_family = 'ebb', alacarte_price = 99  where name = 'Feline Nail Trim Extraordinaire';
update public.services set program_family = 'ebb', alacarte_price = 159, size_label = 'Over 15 lb'
 where name = 'Feline Nail Trim Extraordinaire, large cat';

-- Cats by weight (Ellice, Dec 12). The existing names stay (history, staff tools and tests look them up by name).
-- Cats by weight (Ellice, Dec 12): short $109.99 / $149.99, long $159.99 / $209.99, hairless $139.99 / $179.99.
update public.services set max_lbs = 15, size_label = 'Up to 15 lb'
 where name = 'Short Haired Feline Full Service';
update public.services set max_lbs = 15, size_label = 'Up to 15 lb'
 where name = 'Long Haired Feline Full Service';
update public.services set max_lbs = 15, size_label = 'Up to 15 lb', base_price = 139.99
 where name = 'Hairless Feline Full Service';
insert into public.services (name, species, size_label, base_price, planned_minutes, groomers_needed, needs_consult, online_bookable,
                             is_nail_service, active, sort_order, category, coat_type, max_lbs, notes)
select v.name, 'cat', 'Over 15 lb', v.price, 75, 1, false, true, false, true, v.sort, 'groom', v.coat, null, 'Cats over 15 lb. Minutes to confirm.'
  from (values ('Short Haired Feline Full Service, over 15 lb', 149.99, 'short_hair', 203),
               ('Long Haired Feline Full Service, over 15 lb', 209.99, 'long_hair', 204),
               ('Hairless Feline Full Service, over 15 lb', 179.99, 'hairless', 205)) v(name, price, coat, sort)
 where not exists (select 1 from public.services s where s.name = v.name);
-- Same groomers as the up-to-15-lb service.
insert into public.service_staff (service_id, staff_id, pet_species, role)
select distinct on (n.id, ss.staff_id, ss.pet_species) n.id, ss.staff_id, ss.pet_species, ss.role
  from public.services n
  join public.services o on o.name in ('Short Haired Feline Full Service', 'Long Haired Feline Full Service', 'Hairless Feline Full Service')
                        and o.coat_type = n.coat_type
  join public.service_staff ss on ss.service_id = o.id
 where n.name like '%Feline Full Service, over 15 lb'
   and not exists (select 1 from public.service_staff x where x.service_id = n.id and x.staff_id = ss.staff_id and x.pet_species = ss.pet_species)
 order by n.id, ss.staff_id, ss.pet_species, (ss.role = 'lead') desc
on conflict do nothing;   -- a groomer listed on two of the old lines is added once

-- À la carte: Brushing / Combing and Small Area Matting Removal, condition tiers set at check-in (20 minute block).
-- Online: the starting tier. Staff switch to Moderate / Heavy at check-in when the coat needs it.
insert into public.services (name, species, size_label, base_price, planned_minutes, groomers_needed, needs_consult, online_bookable,
                             is_nail_service, active, sort_order, category, coat_type, max_lbs, notes)
select v.name, v.species, 'Any', v.price, 20, 1, false, v.online, false, true, v.sort, 'add_on', null, null, v.note
  from (values
    ('Brushing / Combing', 'dog', 15.00, true, 390, 'À la carte. Not a groom. Condition tier set at check-in.'),
    ('Brushing / Combing, moderate', 'dog', 30.00, false, 391, 'Condition tier, set at check-in.'),
    ('Brushing / Combing, heavy', 'dog', 45.00, false, 392, 'Condition tier, set at check-in.'),
    ('Small Area Matting Removal', 'dog', 45.00, true, 393, 'À la carte. A small area only; more matting = Full service.'),
    ('Feline Brushing / Combing', 'cat', 20.00, true, 394, 'À la carte. Not a groom. Condition tier set at check-in.'),
    ('Feline Brushing / Combing, moderate', 'cat', 40.00, false, 395, 'Condition tier, set at check-in.'),
    ('Feline Brushing / Combing, heavy', 'cat', 60.00, false, 396, 'Condition tier, set at check-in.'),
    ('Feline Small Area Matting Removal', 'cat', 60.00, true, 397, 'À la carte. A small area only; more matting = Full service.')
  ) v(name, species, price, online, sort, note)
 where not exists (select 1 from public.services s where s.name = v.name);
-- Dogs = Ellice, cats = Shauntra: the same groomers as the old brushing / combing / spot matting lines.
insert into public.service_staff (service_id, staff_id, pet_species, role)
select distinct on (n.id, ss.staff_id, ss.pet_species) n.id, ss.staff_id, ss.pet_species, ss.role
  from public.services n
  join public.services o on o.name in ('Brushing, per 10 minutes', 'Feline Combing, per 10 minutes', 'Small Area / Spot Matting Removal')
  join public.service_staff ss on ss.service_id = o.id and ss.pet_species = n.species
 where n.name in ('Brushing / Combing', 'Brushing / Combing, moderate', 'Brushing / Combing, heavy', 'Small Area Matting Removal',
                  'Feline Brushing / Combing', 'Feline Brushing / Combing, moderate', 'Feline Brushing / Combing, heavy',
                  'Feline Small Area Matting Removal')
   and not exists (select 1 from public.service_staff x where x.service_id = n.id and x.staff_id = ss.staff_id and x.pet_species = ss.pet_species)
 order by n.id, ss.staff_id, ss.pet_species, (ss.role = 'lead') desc
on conflict do nothing;   -- a groomer listed on two of the old lines is added once
-- The old per-10-minute lines and the $39 flat spot matting are archived (kept for history, not offered).
update public.services set active = false, online_bookable = false
 where name in ('Brushing, per 10 minutes', 'Feline Combing, per 10 minutes', 'Small Area / Spot Matting Removal');

-- Transition (Ellice: DaySmart program clients keep today's price until their year plan is approved).
insert into public.app_settings (key, value)
values ('program_grace', '{"visitsBefore": "2026-12-13", "until": null}'::jsonb)
on conflict (key) do nothing;

-- ---------- 2. The one rule ----------
-- Which monthly service a visit line was: from the menu, or from its DaySmart name (DaySmart visits were imported
-- without a menu link). Only DaySmart's PROGRAM lines count ("Nail Trim Program", "Nail Trim & Then Some",
-- "Nail Trim Extraordinaire"); "Nail Trim" (single) and "Non Monthly ..." do not.
create or replace function private.visit_family(p_service uuid, p_description text)
returns text language sql stable security definer set search_path = '' as $$
  select coalesce((select s.program_family from public.services s where s.id = p_service),
    case when p_service is not null then null
         when p_description ~* '^\s*(feline\s+)?nail\s+trim\s+program\s*$' then 'nails'
         when p_description ~* '^\s*nail\s+trim\s*&\s*then\s+some\s*$' then 'then_some'
         when p_description ~* '^\s*(feline\s+)?nail\s+trim\s+extraordinaire\s*$' then 'ebb' end)
$$;

-- The pet's previous visit before a day: any groom, bath, nails or program visit (and any imported DaySmart visit).
create or replace function private.last_visit_before(p_pet uuid, p_day date, p_done_only boolean default false)
returns date language sql stable security definer set search_path = '' as $$
  select max(private.local_date(a.starts_at))
    from public.appointments a join public.appointment_items i on i.appointment_id = a.id
    left join public.services s on s.id = i.service_id
   where i.pet_id = p_pet and private.local_date(a.starts_at) < p_day
     and (a.status = 'done' or (not p_done_only and a.status = 'booked'))
     and (s.category in ('groom', 'bath_tidy', 'nails', 'program') or (i.service_id is null and a.source = 'daysmart'))
$$;

-- Price of a monthly service for a pet on a day. Null for every other service (they keep their own rules).
-- Returns {service, name, price, rule (program | regular | grace), programPrice, regularPrice}.
create or replace function private.program_pick(p_pet uuid, p_service uuid, p_day date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  s public.services; pick public.services; pl public.schedule_plans;
  last date; gap integer; win integer; rule text;
  grace jsonb := (select value from public.app_settings where key = 'program_grace');
  four public.services; eight public.services; single public.services;
begin
  select * into s from public.services where id = p_service;
  if s.id is null or s.program_family is null then return null; end if;
  if s.program_family = 'nails' then
    select * into four from public.services where program_family = 'nails' and name = 'Nail Trim, 4-week plan';
    select * into eight from public.services where program_family = 'nails' and name = 'Nail Trim, up to 8-week plan';
    select * into single from public.services where program_family = 'nails' and name = 'Nail Trim, single';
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
      'programPrice', four.base_price, 'regularPrice', single.base_price, 'minutes', pick.planned_minutes);
  end if;
  return jsonb_build_object('service', s.id, 'name', s.name,
    'price', case when rule = 'regular' then coalesce(s.alacarte_price, s.base_price) else s.base_price end,
    'rule', rule, 'programPrice', s.base_price, 'regularPrice', coalesce(s.alacarte_price, s.base_price),
    'minutes', s.planned_minutes);
end;
$$;

-- The price a client sees for a service on a day: monthly services by the program rule, everything else as before
-- (a kept price if the pet has one, Catch-up / Reset for grooms).
create or replace function private.service_price(p_pet uuid, p_service uuid, p_day date, p_days_late integer default 0)
returns numeric language plpgsql stable security definer set search_path = '' as $$
declare pick jsonb := private.program_pick(p_pet, p_service, p_day);
begin
  if pick is not null then return (pick ->> 'price')::numeric; end if;
  return private.price_for(p_pet, p_service, coalesce(p_days_late, 0));
end;
$$;

-- Every new line (and every service change) for a monthly service gets the rule's service + price.
create or replace function private.apply_program_price()
returns trigger language plpgsql security definer set search_path = '' as $$
declare fam text; pick jsonb; old_name text; day date;
begin
  if tg_op = 'UPDATE' and new.service_id is not distinct from old.service_id then
    -- Staff typed a different price: keep it, and never re-price it automatically.
    if new.quoted_price is distinct from old.quoted_price and old.price_rule in ('program', 'regular', 'grace')
       and coalesce(current_setting('crzy.program_reprice', true), '') <> '1' then
      new.price_rule := 'staff';
    end if;
    return new;
  end if;
  if new.service_id is null or new.pet_id is null or new.perk is not null then new.price_rule := null; return new; end if;
  select program_family, name into fam, old_name from public.services where id = new.service_id;
  if fam is null then new.price_rule := null; return new; end if;
  -- DaySmart imports and past visits keep the price they came with (no real client's price changes).
  if exists (select 1 from public.appointments a where a.id = new.appointment_id
              and (a.source = 'daysmart' or a.status not in ('booked', 'requested'))) then
    new.price_rule := null; return new;
  end if;
  select private.local_date(starts_at) into day from public.appointments where id = new.appointment_id;
  pick := private.program_pick(new.pet_id, new.service_id, coalesce(day, private.local_date(now())));
  if (pick ->> 'service')::uuid <> new.service_id then
    if new.description is null or new.description = old_name then new.description := pick ->> 'name'; end if;
    new.service_id := (pick ->> 'service')::uuid;
  end if;
  new.quoted_price := (pick ->> 'price')::numeric;
  new.price_rule := pick ->> 'rule';
  return new;
end;
$$;
drop trigger if exists appointment_items_program_price on public.appointment_items;
create trigger appointment_items_program_price before insert or update on public.appointment_items
  for each row execute function private.apply_program_price();

-- Re-check a pet's upcoming monthly visits (after a move or a cancel). Staff-typed prices and grace prices stay.
create or replace function private.reprice_program(p_pet uuid)
returns integer language plpgsql security definer set search_path = '' as $$
declare r record; pick jsonb; n integer := 0;
begin
  for r in select i.id, i.service_id, i.quoted_price, i.price_rule, i.description, a.starts_at, s.name svc_name
             from public.appointment_items i join public.appointments a on a.id = i.appointment_id
             join public.services s on s.id = i.service_id
            where i.pet_id = p_pet and a.status in ('booked', 'requested') and a.starts_at > now()
              and i.price_rule in ('program', 'regular') and i.final_price is null and i.perk is null
            order by a.starts_at loop
    pick := private.program_pick(p_pet, r.service_id, private.local_date(r.starts_at));
    if pick is null then continue; end if;
    if (pick ->> 'price')::numeric is distinct from r.quoted_price or (pick ->> 'service')::uuid <> r.service_id then
      perform set_config('crzy.program_reprice', '1', true);
      perform set_config('crzy.price_reason', 'Schedule price (system): a visit moved or the schedule changed', true);
      update public.appointment_items
         set service_id = (pick ->> 'service')::uuid, quoted_price = (pick ->> 'price')::numeric, price_rule = pick ->> 'rule',
             description = case when description = r.svc_name then pick ->> 'name' else description end
       where id = r.id;
      perform set_config('crzy.program_reprice', '', true);
      perform set_config('crzy.price_reason', '', true);
      n := n + 1;
    end if;
  end loop;
  return n;
end;
$$;

create or replace function private.reprice_after_move()
returns trigger language plpgsql security definer set search_path = '' as $$
declare p uuid;
begin
  if new.starts_at is not distinct from old.starts_at and new.status is not distinct from old.status then return null; end if;
  for p in select distinct pet_id from public.appointment_items where appointment_id = new.id and pet_id is not null loop
    perform private.reprice_program(p);
  end loop;
  return null;
end;
$$;
drop trigger if exists appointments_reprice_program on public.appointments;
create trigger appointments_reprice_program after update of starts_at, status on public.appointments
  for each row execute function private.reprice_after_move();

-- ---------- 3. Everywhere prices are shown ----------
-- Public menu: also the à la carte price (null = one price for everyone).
create or replace function public.site_price_list()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'name', s.name, 'category', s.category, 'species', s.species, 'coat', s.coat_type,
           'maxLbs', s.max_lbs, 'price', s.base_price, 'alacarte', s.alacarte_price, 'family', s.program_family)
           order by s.sort_order, s.name), '[]'::jsonb)
    from public.services s
   where s.active and s.online_bookable and not s.needs_consult
     and s.category in ('groom', 'bath_tidy', 'nails', 'program', 'consult', 'add_on')
$$;
revoke all on function public.site_price_list() from public;
grant execute on function public.site_price_list() to anon, authenticated;

-- Times + estimates: the estimate for each day uses the one price rule.
create or replace function public.site_available(p_code text, p_pet uuid, p_service uuid, p_from date, p_days integer DEFAULT 7)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c public.clients := private.client_by_code(p_code);
  today date := (now() at time zone 'America/Toronto')::date;
  d date; result jsonb := '[]'::jsonb; times jsonb; late integer;
  svc public.services; pet public.pets; lead uuid[]; alt uuid; usual record;
  all_times timestamptz[] := '{}'; ts timestamptz[]; lead_ts timestamptz[]; t timestamptz;
  scored jsonb := '[]'::jsonb; best jsonb; pick jsonb;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  select * into pet from public.pets where id = p_pet and client_id = c.id and status = 'active';
  if pet.id is null then return jsonb_build_object('ok', false, 'error', 'pet'); end if;
  select * into svc from public.services where id = p_service and active and online_bookable and not needs_consult;
  if svc.id is null then return jsonb_build_object('ok', false, 'error', 'service'); end if;
  perform set_config('crzy.skip_rules', '', true);  -- clients never skip rules
  if svc.groomers_needed = 2 then
    select array_agg(staff_id) into lead from private.groomers_for(p_service, pet.species);
  else
    select array[staff_id] into lead from private.groomers_for(p_service, pet.species) where role = 'lead' limit 1;
  end if;
  select * into usual from private.pet_usual(p_pet);
  for d in select generate_series(greatest(coalesce(p_from, today), today),
                                  least(greatest(coalesce(p_from, today), today) + least(greatest(coalesce(p_days, 7), 1), 14) - 1, today + 60),
                                  interval '1 day')::date loop
    select coalesce(array_agg(x order by x), '{}') into ts from private.client_starts(p_pet, p_service, d) x;
    times := coalesce((select jsonb_agg(to_char(x at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI') order by x) from unnest(ts) x), '[]'::jsonb);
    -- Score each time with the groomer it would go to.
    if cardinality(ts) > 0 then
      alt := private.easy_dog_groomer(p_pet, p_service, d);
      if alt is not null and svc.groomers_needed = 1 and not (alt = any (lead)) then
        select coalesce(array_agg(x), '{}') into lead_ts from private.client_starts_for(p_pet, p_service, d, lead, false) x;
      else
        lead_ts := ts;
      end if;
      foreach t in array ts loop
        scored := scored || jsonb_build_object('date', d, 'time', to_char(t at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI'),
          'score', private.time_score(case when t = any (lead_ts) then lead else array[alt] end, t, svc.planned_minutes, usual.dow, usual.tm));
      end loop;
    end if;
    all_times := all_times || ts;
    late := private.days_late_for(p_pet, d);
    pick := private.program_pick(p_pet, p_service, d);   -- 107: monthly services (program or à la carte price)
    result := result || jsonb_build_object('date', d, 'times', times,
      'estimate', case when not private.estimate_held(p_pet) then private.service_price(p_pet, p_service, d, late) end,
      'priceRule', case when pick is null then null when pick ->> 'rule' = 'regular' then 'regular' else 'program' end,
      'programPrice', case when pick is not null then (pick ->> 'programPrice')::numeric end,
      'timing', case when pick is not null then '' when late between 8 and 28 then 'Catch-up' when late > 28 then 'Reset' else '' end);
  end loop;
  -- Suggested times: the best 3 (score 3+), only when there's a real choice (4+ times).
  if cardinality(all_times) >= 4 then
    select coalesce(jsonb_agg(jsonb_build_object('date', b.e ->> 'date', 'time', b.e ->> 'time') order by b.e ->> 'time'), '[]'::jsonb) into best
      from (select e from jsonb_array_elements(scored) e where (e ->> 'score')::integer >= 3
             order by (e ->> 'score')::integer desc, e ->> 'time' limit 3) b;
  end if;
  return jsonb_build_object('ok', true, 'days', result, 'best', coalesce(best, '[]'::jsonb), 'last_day', today + 60);
end;
$function$;

-- Client booking (107): the same rule picks the price and the nail price row; no Catch-up note on monthly services.
CREATE OR REPLACE FUNCTION public.site_book(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  pet public.pets; svc public.services;
  starts timestamptz; d date; late integer; mode text; instant boolean; first_visit boolean;
  who uuid[]; appt uuid; price numeric; x uuid; alt uuid;
  today date := (now() at time zone 'America/Toronto')::date;
  answers text := left(private.site_clean(p ->> 'answers'), 800);
  client_notes text := nullif(left(btrim(coalesce(p ->> 'notes', '')), 500), '');
  vip boolean := (p ->> 'vip') = 'true';
  fees jsonb; nfees int; fees_total numeric;
  rule jsonb;   -- pet rules (104)
  pick jsonb;   -- program price (107)
  last_only boolean;   -- last spot of the day only (105)
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  if private.booking_gate(c.id) is not null then return private.booking_gate(c.id); end if;   -- blocked, or an unpaid no-show fee (103)
  begin
    select * into pet from public.pets where id = (p ->> 'pet')::uuid and client_id = c.id and status = 'active';
    select * into svc from public.services where id = (p ->> 'service')::uuid and active and online_bookable and not needs_consult;
    starts := ((p ->> 'start')::timestamp) at time zone 'America/Toronto';
  exception when others then return jsonb_build_object('ok', false, 'error', 'bad');
  end;
  if pet.id is null or svc.id is null or starts is null then return jsonb_build_object('ok', false, 'error', 'bad'); end if;
  if exists (select 1 from public.pet_health h where h.pet_id = pet.id and h.rabies_status = 'not_vaccinated') then
    return jsonb_build_object('ok', false, 'error', 'rabies');
  end if;
  if svc.species <> 'any' and svc.species <> pet.species then return jsonb_build_object('ok', false, 'error', 'service'); end if;
  -- VIP free visit (nails, eyes & ears): only for members, once between grooms.
  if vip and (svc.id is distinct from private.vip_service() or private.vip_visit_status(pet.id) <> 'ok') then
    return jsonb_build_object('ok', false, 'error', 'vip');
  end if;
  if (p ->> 'flagged') = 'true' and (p ->> 'acknowledged') is distinct from 'true' then
    return jsonb_build_object('ok', false, 'error', 'acknowledge');
  end if;
  d := private.local_date(starts);
  if d < today or d > today + 60 then return jsonb_build_object('ok', false, 'error', 'date'); end if;
  perform set_config('crzy.skip_rules', '', true);
  if not exists (select 1 from private.client_starts(pet.id, svc.id, d) t where t = starts) then
    return jsonb_build_object('ok', false, 'error', 'taken');
  end if;
  if svc.groomers_needed = 2 then
    select array_agg(staff_id) into who from private.groomers_for(svc.id, pet.species);
  else
    select array[staff_id] into who from private.groomers_for(svc.id, pet.species) where role = 'lead' limit 1;
  end if;
  -- Shauntra's easy small dogs: a time only she has goes to her (never a time Ellice has free).
  alt := private.easy_dog_groomer(pet.id, svc.id, d);
  if svc.groomers_needed = 1 and alt is not null and not (alt = any (who))
     and not exists (select 1 from private.client_starts_for(pet.id, svc.id, d, who, false) t where t = starts) then
    who := array[alt];
    client_notes := concat_ws(E'\n', client_notes, 'Booked with Shauntra (easy small dog)'
      || case when (p ->> 'flagged') = 'true' then ': ⚠ flagged answers, check it suits Shauntra or move to Ellice' else '' end);
  end if;

  -- Fees owing (late cancels, late arrivals): shown and ticked before booking; 2 or more = a request (103).
  fees := private.open_fees(c.id); nfees := jsonb_array_length(fees);
  fees_total := coalesce((select sum((f ->> 'amount')::numeric) from jsonb_array_elements(fees) f), 0);
  if nfees > 0 and (p ->> 'feesOk') is distinct from 'true' then
    return jsonb_build_object('ok', false, 'error', 'fees', 'fees', fees);
  end if;
  if nfees > 0 then
    client_notes := concat_ws(E'\n', client_notes, 'Agreed online: ' || private.money_text(fees_total) || ' in fees owing goes on this visit');
  end if;

  late := private.days_late_for(pet.id, d);
  -- 107: monthly services follow the year-plan rule (the nail price row is picked for the day); others as before.
  pick := case when vip then null else private.program_pick(pet.id, svc.id, d) end;
  if pick is not null and (pick ->> 'service')::uuid <> svc.id then
    select * into svc from public.services where id = (pick ->> 'service')::uuid;
  end if;
  price := case when vip then 0 else private.service_price(pet.id, svc.id, d, late) end;  -- kept price if the pet has one
  first_visit := not exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                              where i.pet_id = pet.id and a.status = 'done');
  mode := coalesce((select value #>> '{}' from public.app_settings where key = 'client_booking'), 'approve');
  -- Pet rules (104): consults and puppy/kitten programs always instant; pets we know on a 12-week-or-less plan instant;
  -- new-to-us grooms (groomed in the last 12 weeks) and known pets past 12 weeks = end-of-day slot (a request until step 7).
  rule := case when vip then jsonb_build_object('mode', 'instant', 'why', 'vip')
               else private.booking_rule(pet.id, svc.id, d, p ->> 'lastGroom') end;
  -- End-of-day pets and clients with 2+ missed visits (105): the times offered are already only the last spot, so instant.
  last_only := not coalesce(vip, false) and coalesce(private.last_spot_only(pet.id, svc.id, d), false);
  instant := mode <> 'approve' and rule ->> 'mode' in ('instant', 'end_of_day') and nfees < 2 and not pet.needs_both_groomers
          and (vip or svc.category = 'consult' or pet.estimate_hold is null)
          and ((p ->> 'flagged') is distinct from 'true' or svc.category = 'consult');

  insert into public.appointments (client_id, starts_at, ends_at, status, source, notes, last_spot)
  values (c.id, starts, starts + make_interval(mins => svc.planned_minutes),
          case when instant then 'booked' else 'requested' end, 'client',
          nullif(concat_ws(E'\n', client_notes, case when answers is not null then 'Online answers: ' || answers end,
                           case when (p ->> 'earlier') = 'true' then 'Wants an earlier time if one opens up' end), ''), last_only)
  returning id into appt;
  insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, planned_minutes, notes, perk)
  values (appt, pet.id, svc.id, case when vip then '⭐ VIP free visit: nails, eyes & ears' else svc.name end, price, svc.planned_minutes,
          case when vip or pick is not null then null when late between 8 and 28 then 'Catch-up' when late > 28 then 'Reset' end,
          case when vip then 'vip_visit' end);
  foreach x in array who loop
    insert into public.appointment_staff (appointment_id, staff_id) values (appt, x);
  end loop;

  -- "Anything you don't want?" goes on the pet's staff notes too.
  if private.site_clean(p ->> 'dontWant') is not null then
    insert into public.pet_care_notes (pet_id, appointment_id, kind, body)
    values (pet.id, appt, 'owner_does_not_want', left(private.site_clean(p ->> 'dontWant'), 500));
  end if;

  -- A new client's first visit: tell the groomer(s) straight away, on the staff screen.
  if first_visit then
    foreach x in array who loop
      insert into public.staff_notes (author_id, to_id, body)
      values (null, x, left('🆕 New client booked online: ' || btrim(c.first_name || ' ' || coalesce(c.last_name, '')) || ' · '
        || pet.name || ' · ' || svc.name || ' · ' || to_char(starts at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM')
        || case when instant then '' else ' (waiting for approval)' end, 500));
    end loop;
  end if;

  insert into public.requests (kind, client_id, appointment_id, status, details)
  values ('appointment', c.id, appt, case when instant then 'approved' else 'pending' end, jsonb_build_object(
    'pet', pet.name, 'service', case when vip then '⭐ VIP free visit: nails, eyes & ears' else svc.name end,
    'summary', to_char(starts at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM'),
    'estimate', price, 'online', true, 'fees_owing', case when nfees > 0 then fees_total end,
    'notes', client_notes, 'answers', answers,
    'earlier', case when (p ->> 'earlier') = 'true' then 'Yes: tell them if an earlier time opens up' end, 'dontWant', left(private.site_clean(p ->> 'dontWant'), 500),
    'flags', nullif(left(private.site_clean(p ->> 'flagText'), 500), ''),
    'booked', case when instant and last_only then 'Booked instantly online (last spot of the day)'
                   when instant then 'Booked instantly online'
                   when nfees >= 2 then 'Waiting for approval (' || nfees || ' fees owing, ' || private.money_text(fees_total) || ': have a word with them first)'
                   when pet.needs_both_groomers then 'Waiting for approval (' || pet.name || ' needs both Shauntra and Ellice: book you both)'
                   when pet.estimate_hold is not null then 'Waiting for approval (estimate pending: ' || pet.estimate_hold || ')'
                   when (p ->> 'flagged') = 'true' then 'Waiting for approval (flagged: see their answers)'
                   when rule ->> 'why' = 'new' then 'Waiting for approval (new to us: give them the last spot of the day)'
                   when rule ->> 'why' = 'over12' then 'Waiting for approval (more than 12 weeks since the last groom: last spot of the day)'
                   when rule ->> 'why' = 'first_groom' then 'Waiting for approval (first groom with us: last spot of the day)'
                   when rule ->> 'why' = 'new_long' then 'Waiting for approval (new to us, more than 12 weeks since a groom: suggest a consultation)'
                   when first_visit then 'Waiting for approval (first visit)'
                   else 'Waiting for approval' end));

  return jsonb_build_object('ok', true, 'status', case when instant then 'booked' else 'requested' end,
    'when', to_char(starts at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'estimate', case when vip or pet.estimate_hold is null then price end,
    'service', case when vip then 'VIP free visit: nails, eyes & ears' else svc.name end, 'pet', pet.name,
    'fees', case when nfees > 0 then fees_total end);
end;
$function$;

CREATE OR REPLACE FUNCTION public.site_recommend(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  pet public.pets;
  want text := coalesce(p ->> 'want', '');
  coat text := nullif(p ->> 'coat', '');
  concerns text[];
  reasons text[] := '{}';
  months numeric; gdays integer; last_nails integer;
  svc public.services; consult public.services;
  grooming boolean;
  last_svc public.services;
  flags text[] := '{}';
  seen boolean;   -- a pet we already groom (104)
  rule jsonb;
  pick jsonb;   -- program price (107)
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  begin
    select * into pet from public.pets where id = (p ->> 'pet')::uuid and client_id = c.id and status = 'active' and species in ('dog', 'cat');
  exception when others then return jsonb_build_object('ok', false, 'error', 'pet');
  end;
  if pet.id is null then return jsonb_build_object('ok', false, 'error', 'pet'); end if;
  if exists (select 1 from public.pet_health h where h.pet_id = pet.id and h.rabies_status = 'not_vaccinated') then
    return jsonb_build_object('ok', false, 'error', 'rabies');
  end if;
  select coalesce(array_agg(x), '{}') into concerns
    from jsonb_array_elements_text(case when jsonb_typeof(p -> 'concerns') = 'array' then p -> 'concerns' else '[]'::jsonb end) x;

  -- "Same as last time": the last online service, re-picked for today's weight and coat.
  if want = 'same' then
    select s.* into last_svc from public.appointment_items i
      join public.appointments a on a.id = i.appointment_id
      join public.services s on s.id = i.service_id
     where i.pet_id = pet.id and a.status in ('done', 'booked') and s.active and s.online_bookable and not s.needs_consult
       and s.category in ('groom', 'bath_tidy', 'nails', 'program')
     order by a.starts_at desc limit 1;
    if last_svc.id is null then return jsonb_build_object('ok', false, 'error', 'nosame'); end if;
    want := case
      when last_svc.category = 'bath_tidy' then 'bath'
      when last_svc.category in ('groom', 'program') then 'full'
      when last_svc.name ilike 'Nail Trim and Then Some%' then 'nails_plus'
      when last_svc.name ilike '%Extraordinaire%' then 'ebb'
      else 'nails' end;
    coat := coalesce(coat, last_svc.coat_type, nullif(pet.coat_type, ''));
  end if;

  -- "Not sure" becomes one of the others.
  if want = 'unsure' then
    want := case p ->> 'help' when 'coat' then 'full' when 'fresh' then 'bath' when 'nails' then 'nails_plus' else 'talk' end;
  end if;
  if want = 'bath' and pet.species = 'cat' then want := 'full'; end if;  -- cats: full service
  if want not in ('full', 'bath', 'nails', 'nails_plus', 'ebb', 'talk') then
    return jsonb_build_object('ok', false, 'error', 'want');
  end if;

  -- Remember the coat answer (staff can always correct it).
  if coat is not null then
    if (pet.species = 'dog' and coat in ('full', 'short', 'shedding', 'curly_dense'))
       or (pet.species = 'cat' and coat in ('short_hair', 'long_hair', 'hairless')) then
      update public.pets set coat_type = coat where id = pet.id;
    else
      coat := null;
    end if;
  end if;

  months := private.pet_age_months(pet.id);
  gdays := private.days_since_groom(pet.id);
  grooming := want in ('full', 'bath');
  -- Pet rules (104): pets we already know skip the size / age / long-time checks (we know them).
  seen := exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                   where i.pet_id = pet.id and a.status = 'done');

  -- Puppies and kittens up to 8 months start with the program (nails-only stays nails).
  if months is not null and months <= 8 and want in ('full', 'bath', 'ebb') then
    want := 'program';
    grooming := false;
  end if;

  -- Any doubt → a look first.
  if want = 'talk' then reasons := reasons || 'talk'::text; end if;
  if 'skin' = any (concerns) then reasons := reasons || 'skin'::text; end if;
  if 'health' = any (concerns) then reasons := reasons || 'health'::text; end if;
  if 'nervous' = any (concerns) and want <> 'program' then reasons := reasons || 'nervous'::text; end if;
  -- Clearer questions (paste-in 98): the old ticks are split up; each part is its own flag (same rules as before).
  if 'lump' = any (concerns) then reasons := reasons || 'lump'::text; end if;
  if 'bite' = any (concerns) then reasons := reasons || 'bite'::text; end if;
  if 'meds' = any (concerns) then reasons := reasons || 'meds'::text; end if;
  if 'different' = any (concerns) then reasons := reasons || 'different'::text; end if;
  if 'matting' = any (concerns) and want in ('full', 'bath', 'ebb') then
    -- A matted cat: a look first (104). A matted dog: a flag, as before.
    reasons := reasons || case when pet.species = 'cat' then 'matted_cat' else 'matting' end;
  end if;
  if not seen then
    if grooming and months is not null and months > 156 then reasons := reasons || 'senior'::text; end if;
    if grooming and pet.species = 'dog' and pet.weight_lbs > 60 then reasons := reasons || 'big'::text; end if;  -- over 60 lb, new to us: consult first
    -- New to us and more than 12 weeks / never groomed (or an old answer that means the same): consult first (104).
    if grooming and coalesce(p ->> 'lastGroom', '') not in ('within8', 'within12', 'under2', '8to10') then
      reasons := reasons || 'long_new'::text;
    end if;
  end if;
  if grooming and coat is null then reasons := reasons || 'coat'::text; end if;

  -- Ellice, Dec 3: let them book; the concerns go to us as flags instead of forcing a consult.
  flags := array(select r from unnest(reasons) r where r not in ('talk', 'big', 'matted_cat', 'long_new'));
  reasons := array(select r from unnest(reasons) r where r in ('talk', 'big', 'matted_cat', 'long_new'));
  if cardinality(reasons) = 0 and 'coat' = any (flags) then
    -- No coat answer: we can't pick the service, so a look first after all.
    reasons := array['coat'];
  end if;
  if cardinality(reasons) = 0 then
    if want = 'program' then
      select * into svc from public.services where active and online_bookable and category = 'program'
         and name ilike case when months <= 5 then '%up to 5 months%' else '%up to 8 months%' end limit 1;
    elsif want = 'full' then
      select * into svc from public.services where active and online_bookable and not needs_consult and category = 'groom'
         and species = pet.species and coat_type = coat
         and (max_lbs is null or pet.weight_lbs is null or max_lbs >= pet.weight_lbs)
       order by max_lbs nulls last limit 1;
    elsif want = 'bath' then
      select * into svc from public.services where active and online_bookable and not needs_consult and category = 'bath_tidy'
         and species = 'dog' and (max_lbs is null or pet.weight_lbs is null or max_lbs >= pet.weight_lbs)
       order by max_lbs nulls last limit 1;
    elsif want = 'nails' then
      -- 107: the year-plan rule picks the nail price row (4-week / up to 8-week program, or single).
      select * into svc from public.services where active and online_bookable and category = 'nails' and name = 'Nail Trim, single';
      pick := private.program_pick(pet.id, svc.id, current_date);
      if pick is not null then select * into svc from public.services where id = (pick ->> 'service')::uuid; end if;
    elsif want = 'nails_plus' then
      select * into svc from public.services where active and online_bookable and name ilike 'Nail Trim and Then Some%' limit 1;
    elsif want = 'ebb' then
      select * into svc from public.services where active and online_bookable and category = 'nails'
         and name = case
           when pet.species = 'cat' and coalesce(pet.weight_lbs, 0) > 15 then 'Feline Nail Trim Extraordinaire, large cat'
           when pet.species = 'cat' then 'Feline Nail Trim Extraordinaire'
           when coalesce(pet.weight_lbs, 0) > 40 then 'Nail Trim Extraordinaire, dog over 40 lb'
           else 'Nail Trim Extraordinaire, dog up to 40 lb' end;
    end if;
    if svc.id is null then reasons := reasons || 'talk'::text; end if;
  end if;

  if cardinality(reasons) > 0 then
    select * into consult from public.services where active and online_bookable and category = 'consult' and base_price = 0
     order by sort_order limit 1;
    return jsonb_build_object('ok', true, 'outcome', 'look', 'reasons', to_jsonb(reasons), 'flags', to_jsonb(flags),
      'consult', case when consult.id is null then null
                      else jsonb_build_object('id', consult.id, 'name', consult.name, 'price', consult.base_price) end,
      -- The in-depth Specialist Consultation (paid, its own service): offered alongside the free meet & greet.
      'paidConsultPrice', (select base_price from public.services where active and category = 'consult' and base_price > 0
                            order by sort_order limit 1),
      'specialist', (select jsonb_build_object('id', s.id, 'name', s.name, 'price', s.base_price, 'minutes', s.planned_minutes)
                       from public.services s where s.active and s.online_bookable and s.category = 'consult' and s.base_price > 0
                      order by s.sort_order limit 1));
  end if;
  select * into consult from public.services where active and online_bookable and category = 'consult' and base_price = 0
   order by sort_order limit 1;
  -- What happens when they book (104): instant, end-of-day slot (a request until step 7), or a request.
  rule := private.booking_rule(pet.id, svc.id, current_date, p ->> 'lastGroom');
  pick := private.program_pick(pet.id, svc.id, current_date);
  return jsonb_build_object('ok', true, 'outcome', 'book', 'flags', to_jsonb(flags),
    'newToUs', not seen, 'rule', rule ->> 'mode',
    'instant', rule ->> 'mode' in ('instant', 'end_of_day') and cardinality(flags) = 0,   -- end-of-day books instantly (105)
    'consult', case when consult.id is null or (cardinality(flags) = 0 and (seen or not grooming)) then null
                    else jsonb_build_object('id', consult.id, 'name', consult.name, 'price', consult.base_price) end,
    'service', jsonb_build_object('id', svc.id, 'name', svc.name, 'minutes', svc.planned_minutes,
      'price', case when pick is not null then (pick ->> 'price')::numeric else svc.base_price end,
      -- 107: monthly services: program price on a year plan, à la carte otherwise ("starting at", plus HST).
      'priceRule', case when pick is null then null when pick ->> 'rule' = 'regular' then 'regular' else 'program' end,
      'programPrice', (pick ->> 'programPrice')::numeric, 'regularPrice', (pick ->> 'regularPrice')::numeric));
end;
$function$;

CREATE OR REPLACE FUNCTION public.site_plans(p_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.clients := private.client_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  return jsonb_build_object('ok', true, 'plans', coalesce((select jsonb_agg(jsonb_build_object(
      'id', pl.id, 'pet', p.name, 'species', p.species, 'service', s.name, 'weeks', pl.interval_weeks,
      'groomer', coalesce(st.display_name, ''),
      'estimate', case when private.estimate_held(pl.pet_id) then null
                       when s.program_family = 'nails' then (select n.base_price from public.services n where n.program_family = 'nails'
                              and n.name = case when pl.interval_weeks <= 4 then 'Nail Trim, 4-week plan' else 'Nail Trim, up to 8-week plan' end)
                       when s.program_family is not null then s.base_price
                       else private.price_for(pl.pet_id, s.id, 0) end,
      -- 107: the price if a visit moves off the schedule (monthly services only).
      'regular', case when private.estimate_held(pl.pet_id) or s.program_family is null then null
                      when s.program_family = 'nails' then (select n.base_price from public.services n where n.name = 'Nail Trim, single')
                      else coalesce(s.alacarte_price, s.base_price) end,
      'visits', (select jsonb_agg(to_char(i.starts_at at time zone 'America/Toronto', 'FMDy Mon FMDD, YYYY "at" FMHH12:MI AM') order by i.starts_at)
                   from public.schedule_plan_items i where i.plan_id = pl.id)) order by pl.created_at)
    from public.schedule_plans pl join public.pets p on p.id = pl.pet_id join public.services s on s.id = pl.service_id
    left join public.staff st on st.id = pl.staff_id
   where pl.client_id = c.id and pl.status = 'sent'), '[]'::jsonb));
end;
$function$;

CREATE OR REPLACE FUNCTION public.site_booking_options(p_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.clients := private.client_by_code(p_code); g jsonb;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  g := private.booking_gate(c.id);
  if g is not null then return g; end if;
  return jsonb_build_object('ok', true,
    'fees', private.open_fees(c.id),
    'mode', coalesce((select value #>> '{}' from public.app_settings where key = 'client_booking'), 'approve'),
    'pets', coalesce((select jsonb_agg(jsonb_build_object(
        'id', p.id, 'name', p.name, 'species', p.species, 'breed', coalesce(p.breed, ''),
        'coat', coalesce(p.coat_type, ''), 'weight', p.weight_lbs,
        'rabies', coalesce((select h.rabies_status from public.pet_health h where h.pet_id = p.id), 'unknown'),
        'months', private.pet_age_months(p.id),
        'groomDays', private.days_since_groom(p.id),
        'seen', exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                         where i.pet_id = p.id and a.status = 'done'),
        'suggested', (select i.service_id from public.appointment_items i join public.appointments a on a.id = i.appointment_id
                       join public.services s on s.id = i.service_id
                      where i.pet_id = p.id and a.status in ('done', 'booked') and s.online_bookable and s.active and not s.needs_consult
                      order by a.starts_at desc limit 1),
        'lastService', (select s.name from public.appointment_items i join public.appointments a on a.id = i.appointment_id
                         join public.services s on s.id = i.service_id
                        where i.pet_id = p.id and a.status in ('done', 'booked') and s.active and s.online_bookable and not s.needs_consult
                          and s.category in ('groom', 'bath_tidy', 'nails')
                        order by a.starts_at desc limit 1),
        'services', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'price', private.service_price(p.id, s.id, private.local_date(now()), 0),
                                 'minutes', s.planned_minutes, 'category', s.category) order by s.sort_order)
                                from public.services s
                               where s.active and s.online_bookable and not s.needs_consult
                                 and (s.species = 'any' or s.species = p.species)
                                 and (p.weight_lbs is null or s.max_lbs is null or s.max_lbs >= p.weight_lbs)), '[]'::jsonb))
        order by p.name)
      from public.pets p where p.client_id = c.id and p.status = 'active' and p.merged_into is null
                          and p.species in ('dog', 'cat')), '[]'::jsonb));
end;
$function$;

CREATE OR REPLACE FUNCTION public.site_plan_answer(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  plan public.schedule_plans; it record; got timestamptz; moved integer := 0; missed integer := 0; n integer := 0;
  petname text; g jsonb;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  begin
    select * into plan from public.schedule_plans where id = (p ->> 'plan')::uuid and client_id = c.id and status = 'sent';
  exception when others then return jsonb_build_object('ok', false, 'error', 'plan');
  end;
  if plan.id is null then return jsonb_build_object('ok', false, 'error', 'plan'); end if;
  select name into petname from public.pets where id = plan.pet_id;
  if (p ->> 'approve') = 'true' then
    g := private.booking_gate(c.id);
    if g is not null then return g; end if;
    -- 107: approved first, so each visit booked below gets the program price.
    update public.schedule_plans set status = 'approved', answered_at = now() where id = plan.id;
    for it in select * from public.schedule_plan_items where plan_id = plan.id order by starts_at loop
      got := private.book_plan_visit(plan, it.id, it.starts_at);
      if got is null then missed := missed + 1;
      else n := n + 1; if got <> it.starts_at then moved := moved + 1; end if; end if;
    end loop;
    insert into public.requests (kind, client_id, status, details)
    values ('appointment', c.id, case when missed > 0 then 'pending' else 'approved' end, jsonb_build_object(
      'pet', petname, 'online', true,
      'summary', 'Approved the pre-booked schedule: ' || n || ' visits booked'
                 || case when moved > 0 then ', ' || moved || ' moved to the closest open time' else '' end
                 || case when missed > 0 then ', ' || missed || ' could not be booked: please find times' else '' end,
      'booked', 'Pre-booked schedule approved online'));
    return jsonb_build_object('ok', true, 'booked', n, 'moved', moved, 'missed', missed);
  end if;
  update public.schedule_plans set status = 'changes', answered_at = now(), client_note = left(private.site_clean(p ->> 'note'), 1000)
   where id = plan.id;
  insert into public.requests (kind, client_id, status, details)
  values ('appointment', c.id, 'pending', jsonb_build_object('pet', petname,
    'summary', 'Asked for changes to the pre-booked schedule',
    'notes', coalesce(left(private.site_clean(p ->> 'note'), 1000), '(no note)')));
  return jsonb_build_object('ok', true, 'changes', true);
end;
$function$;
