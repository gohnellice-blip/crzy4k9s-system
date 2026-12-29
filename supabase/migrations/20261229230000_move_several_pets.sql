-- Clients can move a visit with more than one pet or service online (Ellice, Dec 29: "many clients have multiple
-- pets and services ... lets fix that"). The whole visit moves together: same groomer(s), same length, every line.
-- Function changes only: no visit, price, client or text is touched by this migration.
--   move_lines   every line of a visit, the menu service used to look up times, and which lines set the rules
--   move_ok      can this visit move online? Every pet needs one service that can be booked online.
--   move_starts  times that suit every pet on the visit, for the visit's real length
--   move_price   now adds up every line; each line follows the same price rule as before (move_line_price)

create or replace function private.move_lines(p_appt uuid)
 returns table (item uuid, n bigint, pet_id uuid, service_id uuid, found_as uuid, what text, category text, bookable boolean, main boolean)
 language sql stable security definer set search_path to ''
as $function$
  with l as (
    select i.id as item, row_number() over (order by i.created_at, i.id) as n, i.pet_id, i.service_id, s.id as found_as,
           coalesce(btrim(regexp_replace(i.description, '\s+', ' ', 'g')), s.name) as what, s.category,
           coalesce(s.active and s.online_bookable and not s.needs_consult, false) as bookable
      from public.appointment_items i
      left join public.services s on s.id = coalesce(i.service_id, private.daysmart_service(i.pet_id, i.description))
     where i.appointment_id = p_appt)
  -- An add-on sets the rules only when it's all that pet is coming for.
  select l.*, l.bookable and (l.category <> 'add_on'
           or not exists (select 1 from l l2 where l2.pet_id = l.pet_id and l2.bookable and l2.category <> 'add_on')) as main
    from l
$function$;

create or replace function private.move_ok(p_appt uuid)
 returns boolean
 language sql stable security definer set search_path to ''
as $function$
  select coalesce(bool_and(
           exists (select 1 from public.pets p where p.id = m.pet_id and p.status = 'active')
           and exists (select 1 from private.move_lines(p_appt) x where x.pet_id = m.pet_id and x.main)
           -- anything else on the visit is an extra that goes with it: an add-on, or a DaySmart extra
           and (m.bookable or m.category = 'add_on' or m.found_as is null)), false)
    from private.move_lines(p_appt) m
$function$;

create or replace function private.move_starts(p_appt uuid, p_day date)
 returns setof timestamp with time zone
 language plpgsql stable security definer set search_path to ''
as $function$
declare who uuid[]; l record; cand timestamptz[]; res timestamptz[];
begin
  if not private.move_ok(p_appt) then return; end if;
  -- Same groomer(s) (Ellice, Dec 3): only times for whoever is already on this appointment.
  select array_agg(s.staff_id) into who from public.appointment_staff s where s.appointment_id = p_appt;
  if who is null then return; end if;
  for l in select distinct m.pet_id, m.found_as, p.species from private.move_lines(p_appt) m join public.pets p on p.id = m.pet_id where m.main loop
    select coalesce(array_agg(t), '{}') into cand
      from private.client_starts_for(l.pet_id, l.found_as, p_day, who,
             not exists (select 1 from private.groomers_for(l.found_as, l.species) g where g.staff_id = any (who) and g.role = 'lead')) t;
    res := case when res is null then cand else array(select unnest(res) intersect select unnest(cand)) end;
    if cardinality(res) = 0 then return; end if;
  end loop;
  return query select t from unnest(res) t order by t;
end;
$function$;

CREATE OR REPLACE FUNCTION private.client_starts_for(p_pet uuid, p_service uuid, p_day date, p_who uuid[], p_fill_only boolean)
 RETURNS SETOF timestamp with time zone
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  pet public.pets; svc public.services; t timestamptz;
  busy boolean; notice interval; earliest timestamptz;
  empty_start time; sw uuid[];
  last_only boolean;
  mins integer;
begin
  select * into pet from public.pets where id = p_pet;
  select * into svc from public.services where id = p_service;
  if pet.id is null or svc.id is null or p_who is null then return; end if;
  -- Moving a visit: look for room for its real length, not the menu's planned minutes, so a time that is shown fits.
  mins := coalesce((select (extract(epoch from (a.ends_at - a.starts_at)) / 60)::integer from public.appointments a
                     where a.id = nullif(current_setting('crzy.moving', true), '')::uuid
                       and exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.pet_id = p_pet)),
                   svc.planned_minutes);
  last_only := private.last_spot_only(p_pet, p_service, p_day);   -- 105
  -- Minimum notice: short for nails, puppy/kitten and consults; longer for everything else.
  notice := make_interval(hours => coalesce((select (value ->> case when svc.category in ('nails', 'program', 'consult', 'add_on')
                                                                   then 'short' else 'standard' end)::integer
                                              from public.app_settings where key = 'min_notice_hours'), 24));
  earliest := now() + notice;
  -- Only a real client booking makes a day a working day (personal time never opens a day).
  busy := exists (select 1 from unnest(p_who) x where private.working_day(x, p_day));
  -- Filling only (Shauntra's easy dogs): never opens a new day for her.
  if p_fill_only and not busy then return; end if;
  -- Last spot only: never opens a day either (105).
  if last_only and not busy then return; end if;
  if not exists (select 1 from public.booking_rules where key = 'no_gaps' and active) then
    return query select st from private.starts_for(p_pet, p_service, p_day, case when cardinality(p_who) = 1 then p_who[1] end) st
                  where st >= earliest and private.online_end_ok(p_who, st, st + make_interval(mins => mins), p_pet, p_service)
                    and (not last_only or private.last_spot_ok(p_who, st, p_day));
    return;
  end if;
  -- Moving a visit: every groomer already on it has to be free, not only the usual lead.
  sw := case when nullif(current_setting('crzy.moving', true), '') is not null then p_who
             else private.slot_who(p_pet, p_service, p_who) end;
  if sw is null then return; end if;
  if not busy then
    -- Condensing: a brand-new day only when no working day within 2 weeks has room.
    if exists (select 1 from public.booking_rules where key = 'condense_days' and active)
       and private.nearby_day_fits(p_pet, p_service, p_day, p_who) then return; end if;
    -- ...never before that groomer's empty-day start (Ellice 11 am), and only the first time that works.
    empty_start := coalesce((select max(st.empty_day_start) from public.staff st where st.id = any (p_who)), '00:00'::time);
    for t in select g from generate_series((p_day + time '09:00') at time zone 'America/Toronto',
                                           (p_day + time '19:45') at time zone 'America/Toronto', interval '15 minutes') g
              where g >= earliest and private.local_time(g) >= empty_start loop
      if private.slot_free(sw, t, mins, svc.category, pet.species = 'cat')
         and private.online_end_ok(p_who, t, t + make_interval(mins => mins), p_pet, p_service) then
        return next t; return;
      end if;
    end loop;
    return;
  end if;
  -- A working day: only times right beside a booking for everyone involved, then the full check on those few.
  for t in select g from generate_series((p_day + time '09:00') at time zone 'America/Toronto',
                                         (p_day + time '19:45') at time zone 'America/Toronto', interval '15 minutes') g
            where g >= earliest
              and not exists (select 1 from unnest(p_who) x where not private.beside_booking(x, g, mins)) loop
    if (not last_only or private.last_spot_ok(p_who, t, p_day))
       and private.online_end_ok(p_who, t, t + make_interval(mins => mins), p_pet, p_service)
       and private.slot_free(sw, t, mins, svc.category, pet.species = 'cat') then
      return next t;
    end if;
  end loop;
end;
$function$;

CREATE OR REPLACE FUNCTION private.move_line_price(p_item uuid, p_day date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.appointments; i public.appointment_items; s public.services; pick jsonb; newp numeric;
        late_old integer; late_new integer; why text := '';
begin
  select * into i from public.appointment_items where id = p_item;
  select * into a from public.appointments where id = i.appointment_id;
  if a.id is null or i.id is null then return null; end if;
  select * into s from public.services where id = i.service_id;
  newp := i.quoted_price;
  if i.final_price is not null or i.perk is not null or coalesce(i.price_rule, '') in ('staff', 'kept') or s.id is null then
    null;   -- stays as it is
  elsif s.program_family is not null then
    pick := private.program_pick(i.pet_id, s.id, p_day);
    if pick is not null then
      newp := (pick ->> 'price')::numeric;
      why := case when pick ->> 'rule' = 'regular' then 'the regular price, as the new day is outside the schedule'
                  else 'the program price' end;
    end if;
  elsif s.category in ('groom', 'bath_tidy') then
    late_old := coalesce(private.days_late_for(i.pet_id, private.local_date(a.starts_at)), 0);
    late_new := coalesce(private.days_late_for(i.pet_id, p_day), 0);
    newp := i.quoted_price - private.price_for(i.pet_id, s.id, late_old) + private.price_for(i.pet_id, s.id, late_new);
    why := case when late_new between 8 and 28 then 'Catch-up pricing, as it will have been a while since the last visit'
                when late_new > 28 then 'Reset pricing, as it will have been a long while since the last visit'
                else 'on-schedule pricing' end;
  end if;
  return jsonb_build_object('current', i.quoted_price, 'price', newp, 'why', why, 'item', i.id,
    'service', case when pick is not null then (pick ->> 'service')::uuid else s.id end,
    'name', case when pick is not null then pick ->> 'name' else s.name end,
    'rule', case when pick is not null then pick ->> 'rule' else i.price_rule end,
    'timing', case when s.category in ('groom', 'bath_tidy') and late_new between 8 and 28 then 'Catch-up'
                   when s.category in ('groom', 'bath_tidy') and late_new > 28 then 'Reset' end);
end;
$function$;

create or replace function private.move_price(p_appt uuid, p_day date)
 returns jsonb
 language sql stable security definer set search_path to ''
as $function$
  with l as (select i.created_at, i.id, private.move_line_price(i.id, p_day) as j from public.appointment_items i where i.appointment_id = p_appt)
  select case when count(*) > 0 then jsonb_build_object(
      'current', sum((j ->> 'current')::numeric), 'price', sum((j ->> 'price')::numeric),
      'why', coalesce((array_agg(j ->> 'why' order by created_at, id) filter (where j -> 'price' is distinct from j -> 'current'))[1],
                      (array_agg(j ->> 'why' order by created_at, id))[1]),
      'timing', case when bool_or(j ->> 'timing' = 'Reset') then 'Reset' when bool_or(j ->> 'timing' = 'Catch-up') then 'Catch-up' end,
      'lines', jsonb_agg(j order by created_at, id)) end
    from l
$function$;

CREATE OR REPLACE FUNCTION public.site_move_options(p_code text, p_appt uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c public.clients := private.client_by_code(p_code);
  a public.appointments; l record; pet public.pets; names text; what text; cnt integer; kept boolean;
  hrs numeric; d jsonb;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  select * into a from public.appointments where id = p_appt and client_id = c.id and status in ('booked', 'requested') and starts_at > now();
  if a.id is null then return jsonb_build_object('ok', false, 'error', 'noappointment'); end if;
  if not private.move_ok(a.id) then
    return jsonb_build_object('ok', false, 'error', 'call');
  end if;
  -- The line the visit is known by: its first full line. Every pet and service is in 'lines'.
  select m.* into l from private.move_lines(a.id) m where m.main order by m.n limit 1;
  select * into pet from public.pets where id = l.pet_id;
  select string_agg(x.name, ' & ' order by x.n) into names
    from (select p.name, min(m.n) as n from private.move_lines(a.id) m join public.pets p on p.id = m.pet_id group by p.id, p.name) x;
  select string_agg(x.d, ' + ' order by x.n), sum(x.cnt), bool_or(x.kept) into what, cnt, kept
    from (select m.what as d, min(m.n) as n, count(*) as cnt, bool_or(m.service_id is null) as kept from private.move_lines(a.id) m group by m.what) x;
  hrs := extract(epoch from (a.starts_at - now())) / 3600;
  d := case when a.status = 'booked' then private.fee_decision(a.id, 'cancel') end;   -- the same rule as a cancel
  return jsonb_build_object('ok', true, 'ticket', a.id,
    -- Times to show first and last (Dec 20): a visit from next year's schedule opens on its own week, and can move
    -- up to a week past its planned date even when that is more than 60 days away.
    'windowFrom', greatest(private.local_date(now()), private.local_date(a.starts_at) - 7),
    'lastDay', private.move_last_day(a.id),
    'pet', jsonb_build_object('id', pet.id, 'name', names, 'species', pet.species),
    'service', jsonb_build_object('id', l.found_as, 'name', what),
    'when', to_char(a.starts_at at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'notice', case when hrs < 24 then 'under24' when hrs < 48 then 'under48' else 'ok' end,
    'price', (select sum(i.quoted_price) from public.appointment_items i where i.appointment_id = a.id),
    -- DaySmart lines keep their price wherever the visit moves; with several lines the one-pet price hint doesn't apply.
    'keepsPrice', kept or cnt > 1,
    'lines', (select jsonb_agg(jsonb_build_object('pet', p.name, 'species', p.species, 'service', m.what) order by m.n)
                from private.move_lines(a.id) m join public.pets p on p.id = m.pet_id),
    -- Another visit of theirs at the same time (a cat and a dog dropped off together are two visits).
    'sameTime', (select string_agg(distinct p.name, ' & ') from public.appointments a2
                   join public.appointment_items i2 on i2.appointment_id = a2.id join public.pets p on p.id = i2.pet_id
                  where a2.client_id = c.id and a2.id <> a.id and a2.status in ('booked', 'requested') and a2.starts_at = a.starts_at),
    'feePercent', coalesce((d ->> 'policy_percent')::integer, 0),
    'feeFull', coalesce((d ->> 'full_fee')::numeric, 0),
    'pass', coalesce((d ->> 'pass_available')::boolean, false),
    'courtesy', coalesce((d ->> 'courtesy')::boolean, false),
    'fee', case when coalesce((d ->> 'pass_available')::boolean, false) or coalesce((d ->> 'courtesy')::boolean, false) then 0 else coalesce((d ->> 'full_fee')::numeric, 0) end);
end;
$function$;

CREATE OR REPLACE FUNCTION public.site_move(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  o jsonb; a public.appointments; starts timestamptz; d date; hrs numeric; mins integer;
  today date := (now() at time zone 'America/Toronto')::date;
  old_when text; new_when text; fd jsonb; fee numeric := 0; pass boolean := false; court boolean := false; pct integer := 0;
  mp jsonb; ln jsonb; newp numeric; oldp numeric; told timestamptz;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  begin
    o := public.site_move_options(p ->> 'code', (p ->> 'ticket')::uuid);
    starts := ((p ->> 'start')::timestamp) at time zone 'America/Toronto';
  exception when others then return jsonb_build_object('ok', false, 'error', 'bad');
  end;
  if not (o ->> 'ok')::boolean then return o; end if;
  select * into a from public.appointments where id = (o ->> 'ticket')::uuid;
  hrs := extract(epoch from (a.starts_at - now())) / 3600;
  d := private.local_date(starts);
  if d < today or d > private.move_last_day(a.id) then return jsonb_build_object('ok', false, 'error', 'date'); end if;

  -- Short notice: the same fee rule as a cancel (110). The client sees the exact amount and ticks it.
  if a.status = 'booked' then
    fd := private.fee_decision(a.id, 'cancel');
    pct := coalesce((fd ->> 'policy_percent')::integer, 0);
    pass := coalesce((fd ->> 'pass_available')::boolean, false);
    court := coalesce((fd ->> 'courtesy')::boolean, false);
    fee := case when pass or court then 0 else coalesce((fd ->> 'full_fee')::numeric, 0) end;
    told := (fd ->> 'told_at')::timestamptz;
    if pct > 0 and ((p ->> 'acknowledged') is distinct from 'true' or coalesce((p ->> 'fee')::numeric, -1) <> fee) then
      return jsonb_build_object('ok', false, 'error', 'fee', 'fee', fee, 'feeFull', (fd ->> 'full_fee')::numeric, 'pass', pass, 'courtesy', court, 'feePercent', pct);
    end if;
  end if;

  -- A higher estimate for the new day needs the client's OK (Ellice, Dec 13: prices only change with acknowledgement).
  mp := private.move_price(a.id, d);
  newp := (mp ->> 'price')::numeric; oldp := (mp ->> 'current')::numeric;
  if newp > oldp and coalesce((p ->> 'price')::numeric, -1) <> newp then
    return jsonb_build_object('ok', false, 'error', 'price', 'price', newp, 'was', oldp, 'why', mp ->> 'why');
  end if;

  perform set_config('crzy.skip_rules', '', true);  -- clients never skip rules
  perform set_config('crzy.moving', a.id::text, true);   -- the visit being moved never blocks itself (110)
  -- Same groomer (Ellice, Dec 3): only times for the groomer(s) already on this appointment.
  if not exists (select 1 from private.move_starts(a.id, d) t where t = starts) then
    perform set_config('crzy.moving', '', true);
    return jsonb_build_object('ok', false, 'error', 'taken');
  end if;
  mins := extract(epoch from (a.ends_at - a.starts_at)) / 60;
  old_when := to_char(a.starts_at at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM');
  new_when := to_char(starts at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM');
  begin
    update public.appointments
       set starts_at = starts, ends_at = starts + make_interval(mins => mins),
           notes = concat_ws(E'\n', nullif(notes, ''), 'Moved online from ' || old_when)
     where id = a.id;
  exception when others then
    perform set_config('crzy.moving', '', true);
    return jsonb_build_object('ok', false, 'error', 'taken');
  end;
  perform set_config('crzy.moving', '', true);

  -- The new estimate (the client OK'd a higher one; a lower one applies by itself). Any Price check for it is closed.
  for ln in select * from jsonb_array_elements(mp -> 'lines') loop
    if (ln ->> 'price')::numeric is distinct from (ln ->> 'current')::numeric then
      perform set_config('crzy.program_reprice', '1', true);
      perform set_config('crzy.price_reason', case when (ln ->> 'price')::numeric > (ln ->> 'current')::numeric then 'Moved online: client OK''d the new estimate' else 'Moved online: lower estimate' end, true);
      update public.appointment_items
         set quoted_price = (ln ->> 'price')::numeric, price_pending = null,
             service_id = coalesce((ln ->> 'service')::uuid, service_id),
             description = case when description = (select x.name from public.services x where x.id = service_id) then coalesce(ln ->> 'name', description) else description end,
             price_rule = case when price_rule in ('program', 'regular') then coalesce(ln ->> 'rule', price_rule) else price_rule end,
             notes = case when coalesce(notes, '') in ('', 'Catch-up', 'Reset') then ln ->> 'timing' else notes end
       where id = (ln ->> 'item')::uuid;
      perform set_config('crzy.program_reprice', '', true);
      perform set_config('crzy.price_reason', '', true);
    end if;
    update public.appointment_items set price_pending = null where id = (ln ->> 'item')::uuid and price_pending is not null;
    update public.requests set done = true, status = 'approved', handled_at = now(),
           details = details || jsonb_build_object('resolved', 'Moved online: the client saw and OK''d the estimate')
     where kind = 'other' and not done and details ->> 'priceCheck' = ln ->> 'item';
  end loop;

  -- Short-notice fee or VIP pass, recorded like a cancel.
  if pct > 0 and pass then
    insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at)
    values (a.client_id, a.id, 'cancellation_fee', (fd ->> 'full_fee')::numeric, 'waived',
            'VIP life happens pass: moved with ' || (fd ->> 'hours_notice') || ' hours notice', null, now());
  elsif pct > 0 and court then
    insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at)
    values (a.client_id, a.id, 'cancellation_fee', (fd ->> 'full_fee')::numeric, 'waived',
            'One-time courtesy: first short-notice change in 12 months · moved with ' || (fd ->> 'hours_notice') || ' hours notice', null, now());
  elsif fee > 0 then
    insert into public.balances (client_id, appointment_id, kind, amount, reason, created_by)
    values (a.client_id, a.id, 'cancellation_fee', fee,
            pct || '% fee + HST: moved with ' || (fd ->> 'hours_notice') || ' hours notice (told us '
              || to_char(told at time zone 'America/Toronto', 'Dy Mon FMDD at FMHH12:MI AM') || ')', null);
  end if;

  insert into public.requests (kind, client_id, appointment_id, status, details)
  values ('appointment', c.id, a.id, 'approved', jsonb_build_object(
    'pet', o -> 'pet' ->> 'name', 'service', o -> 'service' ->> 'name',
    'summary', 'Moved from ' || old_when || ' to ' || new_when, 'online', true,
    'notice', case when pct = 0 then '48+ hrs notice'
                   when pass then 'Short notice: VIP life happens pass used'
                   else 'Short notice: ' || private.money_text(fee) || ' fee added to their account (they agreed online)' end,
    'estimate', newp,
    'booked', 'Moved online' || case when newp is distinct from oldp then ' (estimate now ' || private.money_text(newp) || ')' else '' end));
  return jsonb_build_object('ok', true, 'when', to_char(starts at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'pet', o -> 'pet' ->> 'name', 'service', o -> 'service' ->> 'name', 'shortNotice', pct > 0,
    'fee', fee, 'pass', pct > 0 and pass, 'courtesy', pct > 0 and court, 'estimate', newp);
end;
$function$;

CREATE OR REPLACE FUNCTION public.site_available(p_code text, p_pet uuid, p_service uuid, p_from date, p_days integer DEFAULT 7)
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
  mv uuid; mp jsonb;   -- 110: moving a visit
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
  -- 110: moving one of this client's visits: same groomer(s), the visit never blocks itself, estimates = the move price.
  mv := nullif(current_setting('crzy.moving', true), '')::uuid;
  if mv is not null and not exists (select 1 from public.appointments x where x.id = mv and x.client_id = c.id and x.status in ('booked', 'requested')) then
    mv := null;
  end if;
  for d in select generate_series(greatest(coalesce(p_from, today), today),
                                  least(greatest(coalesce(p_from, today), today) + least(greatest(coalesce(p_days, 7), 1), 14) - 1, private.move_last_day(nullif(current_setting('crzy.moving', true), '')::uuid)),
                                  interval '1 day')::date loop
    if mv is not null then
      select coalesce(array_agg(x order by x), '{}') into ts from private.move_starts(mv, d) x;
    else
      select coalesce(array_agg(x order by x), '{}') into ts from private.client_starts(p_pet, p_service, d) x;
    end if;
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
    mp := case when mv is not null then private.move_price(mv, d) end;
    result := result || jsonb_build_object('date', d, 'times', times,
      'estimate', case when private.estimate_held(p_pet) or (mv is not null and exists (select 1 from private.move_lines(mv) m where private.estimate_held(m.pet_id))) then null when mp is not null then (mp ->> 'price')::numeric
                       else private.service_price(p_pet, p_service, d, late) end,
      'priceRule', case when pick is null then null when pick ->> 'rule' = 'regular' then 'regular' else 'program' end,
      'programPrice', case when pick is not null then (pick ->> 'programPrice')::numeric end,
      'timing', case when mv is not null then coalesce(mp ->> 'timing', '') when pick is not null then ''
                     when (select category from public.services where id = p_service) not in ('groom', 'bath_tidy') then ''
                     when late between 8 and 28 then 'Catch-up' when late > 28 then 'Reset' else '' end);
  end loop;
  -- Suggested times: the best 3 (score 3+), only when there's a real choice (4+ times).
  if cardinality(all_times) >= 4 then
    select coalesce(jsonb_agg(jsonb_build_object('date', b.e ->> 'date', 'time', b.e ->> 'time') order by b.e ->> 'time'), '[]'::jsonb) into best
      from (select e from jsonb_array_elements(scored) e where (e ->> 'score')::integer >= 3
             order by (e ->> 'score')::integer desc, e ->> 'time' limit 3) b;
  end if;
  return jsonb_build_object('ok', true, 'days', result, 'best', coalesce(best, '[]'::jsonb), 'last_day', private.move_last_day(nullif(current_setting('crzy.moving', true), '')::uuid));
end;
$function$;

revoke all on function private.move_lines(uuid) from public;
revoke all on function private.move_ok(uuid) from public;
revoke all on function private.move_starts(uuid, date) from public;
revoke all on function private.move_line_price(uuid, date) from public;
