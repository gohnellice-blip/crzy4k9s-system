-- Paste-in 110: step 8 checks (Dec 13, 2026). Ellice approved step 8 on Dec 12 + "prices only change with client acknowledgement" (Dec 13).
--  1. A booking request HOLDS its time (and its last spot) as soon as it's sent; declined or cancelled = released.
--     Staff can't book over it either: approve or decline it first.
--  2. A last-spot booking can move within its own day when the new time fits (the visit no longer blocks itself).
--  3. Catch-up / Reset pricing is shown and ticked before booking online.
--  4. Online moves with under 48 hours' notice follow the cancel fee rule (50% / 100% + HST, VIP life happens pass),
--     shown as the exact amount and ticked; recorded like a cancel fee.
--  5. Online moves show the estimate for the new day; a higher one is ticked first, a lower one applies by itself.
--  6. A cancelled time opens: staff get "⏰ A time opened" with clients booked later who could move up (Offer = the
--     existing earlier-time text, sent by staff). Nothing is sent automatically.

-- ---------- 1 + 2. Holds and moves ----------
CREATE OR REPLACE FUNCTION private.sync_staff_slot()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a record;
begin
  select starts_at, ends_at, status, allow_overlap
    into a
    from public.appointments
   where id = new.appointment_id;
  new.slot := tstzrange(a.starts_at, a.ends_at, '[)');
  new.blocks_time := a.status in ('booked', 'done', 'requested') and not a.allow_overlap;   -- 110: requests hold their time
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION private.check_slot(p_staff uuid, p_starts timestamp with time zone, p_ends timestamp with time zone, p_category text, p_is_cat boolean, p_exclude uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  s public.staff;
  d date := private.local_date(p_starts);
  wd integer := extract(dow from private.local_date(p_starts));
  day_start timestamptz := d::timestamp at time zone 'America/Toronto';
  day_end timestamptz := (d + 1)::timestamp at time zone 'America/Toronto';
  week_start timestamptz := date_trunc('week', d)::timestamp at time zone 'America/Toronto';
  week_end timestamptz := (date_trunc('week', d) + interval '7 days')::timestamp at time zone 'America/Toronto';
  booked_minutes integer;
  cats integer;
  days_worked integer;
begin
  -- 110: the visit being moved online never blocks itself.
  p_exclude := coalesce(p_exclude, nullif(current_setting('crzy.moving', true), '')::uuid);
  select * into s from public.staff where id = p_staff and active;
  if not found then
    raise exception 'That groomer is not available.';
  end if;

  if private.local_date(p_ends - interval '1 second') <> d then
    raise exception 'An appointment has to start and end on the same day.';
  end if;

  if not exists (
    select 1 from public.staff_hours h
     where h.staff_id = p_staff and h.kind = 'work' and h.weekday = wd
       and h.effective_from <= d and (h.effective_to is null or h.effective_to >= d)
       and h.start_time <= private.local_time(p_starts)
       and (h.end_time >= private.local_time(p_ends) or private.local_time(p_ends) = '00:00')) then
    raise exception '% does not work at that time.', s.display_name;
  end if;

  if private.local_time(p_starts) < s.earliest_start or private.local_time(p_ends) > s.latest_end then
    raise exception 'That is outside opening hours for %.', s.display_name;
  end if;

  if p_category in ('groom', 'bath_tidy', 'specialist')
     and private.local_time(p_ends) > s.full_service_must_end_by then
    raise exception 'Full service has to finish by %.', to_char(s.full_service_must_end_by, 'FMHH12:MI AM');
  end if;
  if p_category in ('groom', 'bath_tidy', 'specialist') and s.full_service_latest_start is not null
     and private.local_time(p_starts) > s.full_service_latest_start then
    raise exception 'Full service for % starts no later than %.', s.display_name, to_char(s.full_service_latest_start, 'FMHH12:MI AM');
  end if;

  select coalesce(sum(extract(epoch from (a.ends_at - a.starts_at)) / 60), 0)::integer into booked_minutes
    from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
   where ast.staff_id = p_staff and a.status in ('booked', 'done', 'requested')
     and a.starts_at >= day_start and a.starts_at < day_end
     and (p_exclude is null or a.id <> p_exclude);
  if s.max_daily_minutes is not null
     and booked_minutes + extract(epoch from (p_ends - p_starts)) / 60 > s.max_daily_minutes then
    raise exception 'That would go past % hours for % that day.', round(s.max_daily_minutes / 60.0, 1), s.display_name;
  end if;

  if p_is_cat and s.max_cats_per_day is not null then
    select count(distinct a.id) into cats
      from public.appointments a
      join public.appointment_staff ast on ast.appointment_id = a.id
      join public.appointment_items i on i.appointment_id = a.id
      join public.pets p on p.id = i.pet_id
     where ast.staff_id = p_staff and a.status in ('booked', 'done', 'requested') and p.species = 'cat'
       and a.starts_at >= day_start and a.starts_at < day_end
       and (p_exclude is null or a.id <> p_exclude);
    if cats + 1 > s.max_cats_per_day then
      raise exception 'That would be more than % cats for % that day.', s.max_cats_per_day, s.display_name;
    end if;
  end if;

  -- Weekly day limit: only from the staff member's start date for it (Ellice: the 2027 schedule, Mar 1, 2027),
  -- and never on a day they're already working, because that doesn't add a working day (Ellice, Dec 6).
  if s.max_days_per_week is not null and d >= coalesce(s.max_days_from, '-infinity'::date)
     and not exists (select 1 from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
                      where ast.staff_id = p_staff and a.status in ('booked', 'done', 'requested')
                        and a.starts_at >= day_start and a.starts_at < day_end
                        and (p_exclude is null or a.id <> p_exclude)) then
    select count(distinct private.local_date(a.starts_at)) into days_worked
      from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
     where ast.staff_id = p_staff and a.status in ('booked', 'done', 'requested')
       and a.starts_at >= week_start and a.starts_at < week_end
       and not (a.starts_at >= day_start and a.starts_at < day_end)
       and (p_exclude is null or a.id <> p_exclude);
    if days_worked >= s.max_days_per_week then
      raise exception 'That would be more than % working days that week for %.', s.max_days_per_week, s.display_name;
    end if;
  end if;

  if exists (
    select 1 from public.time_off t
     where t.staff_id = p_staff and t.starts_at < p_ends and t.ends_at > p_starts) then
    raise exception '% has personal time then.', s.display_name;
  end if;

  -- 110: a booking request holds its time until it's answered.
  if exists (
    select 1 from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
     where ast.staff_id = p_staff and a.status = 'requested'
       and a.starts_at < p_ends and a.ends_at > p_starts
       and (p_exclude is null or a.id <> p_exclude)) then
    raise exception '% has a booking request waiting at that time. Approve or decline it first.', s.display_name;
  end if;
  if exists (
    select 1 from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
     where ast.staff_id = p_staff and a.status in ('booked', 'done', 'requested')
       and a.starts_at < p_ends and a.ends_at > p_starts
       and (p_exclude is null or a.id <> p_exclude)) then
    raise exception '% already has an appointment then.', s.display_name;
  end if;

  -- ---------- house rules (booking_rules; staff can choose to ignore them) ----------
  if not (coalesce(current_setting('crzy.skip_rules', true), '') = 'on' and private.is_staff()) then
    perform private.check_house_rules(p_staff, p_starts, p_ends, p_category, p_exclude);
  end if;
end;
$function$;

CREATE OR REPLACE FUNCTION private.last_spot_ok(p_who uuid[], p_start timestamp with time zone, p_day date)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare x uuid; last_end timestamptz;
begin
  foreach x in array p_who loop
    select max(a.ends_at) into last_end
      from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
     where s.staff_id = x and a.status in ('booked', 'done', 'requested')
       and a.starts_at >= p_day::timestamp at time zone 'America/Toronto'
       and a.starts_at < (p_day + 1)::timestamp at time zone 'America/Toronto'
       and a.client_id not in (select st.personal_client_id from public.staff st where st.personal_client_id is not null)
       and a.id is distinct from nullif(current_setting('crzy.moving', true), '')::uuid;   -- 110: moving within its own day
    if last_end is null or p_start < last_end then return false; end if;   -- never opens a day; only after her last booking
    if exists (select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
                where s.staff_id = x and a.last_spot and a.status in ('booked', 'done', 'requested')
                  and a.id is distinct from nullif(current_setting('crzy.moving', true), '')::uuid
                  and a.starts_at >= p_day::timestamp at time zone 'America/Toronto'
                  and a.starts_at < (p_day + 1)::timestamp at time zone 'America/Toronto') then
      return false;   -- one last-spot booking per groomer per day
    end if;
  end loop;
  return true;
end;
$function$;

-- Existing requests start holding their time now (none live on Dec 13).
update public.appointment_staff s set staff_id = s.staff_id from public.appointments a where a.id = s.appointment_id and a.status = 'requested';

drop function if exists public.site_available_flagged(text, uuid, uuid, date, integer, boolean);
create or replace function public.site_available_flagged(p_code text, p_pet uuid, p_service uuid, p_from date, p_days integer default 7,
                                                         p_flagged boolean default false, p_move uuid default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform set_config('crzy.flagged', case when p_flagged then 'yes' else '' end, true);
  perform set_config('crzy.moving', coalesce(p_move::text, ''), true);   -- 110: times for moving this visit (checked against the client)
  return public.site_available(p_code, p_pet, p_service, p_from, p_days);
end;
$$;
revoke all on function public.site_available_flagged(text, uuid, uuid, date, integer, boolean, uuid) from public;
grant execute on function public.site_available_flagged(text, uuid, uuid, date, integer, boolean, uuid) to anon, authenticated;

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
  mv uuid; mv_who uuid[]; mv_fill boolean; mp jsonb;   -- 110: moving a visit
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
  if mv is not null then
    select array_agg(staff_id) into mv_who from public.appointment_staff where appointment_id = mv;
    mv_fill := not exists (select 1 from public.appointment_staff s join private.groomers_for(p_service, pet.species) g
                            on g.staff_id = s.staff_id and g.role = 'lead' where s.appointment_id = mv);
  end if;
  for d in select generate_series(greatest(coalesce(p_from, today), today),
                                  least(greatest(coalesce(p_from, today), today) + least(greatest(coalesce(p_days, 7), 1), 14) - 1, today + 60),
                                  interval '1 day')::date loop
    if mv is not null then
      select coalesce(array_agg(x order by x), '{}') into ts from private.client_starts_for(p_pet, p_service, d, mv_who, mv_fill) x;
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
      'estimate', case when private.estimate_held(p_pet) then null when mp is not null then (mp ->> 'price')::numeric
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
  return jsonb_build_object('ok', true, 'days', result, 'best', coalesce(best, '[]'::jsonb), 'last_day', today + 60);
end;
$function$;

-- ---------- 3. Catch-up / Reset ticked before booking ----------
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
  -- 110: Catch-up / Reset pricing is shown and ticked before booking (prices only change with the client's OK).
  if not coalesce(vip, false) and pick is null and pet.estimate_hold is null and svc.category in ('groom', 'bath_tidy') and late >= 8
     and (p ->> 'timingOk') is distinct from 'true' then   -- (an estimate on hold shows no price: staff go over it)
    return jsonb_build_object('ok', false, 'error', 'timing', 'timing', case when late > 28 then 'Reset' else 'Catch-up' end, 'estimate', price);
  end if;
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

CREATE OR REPLACE FUNCTION private.helper_book(c clients, p_phone text, s text_sessions, p_pick integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare start_txt text := s.data -> 'times' ->> (p_pick - 1); r jsonb; appt uuid; petname text;
begin
  select name into petname from public.pets where id = (s.data ->> 'pet')::uuid;
  if start_txt is null then
    perform private.helper_reply('handoff', c, p_phone);
    return;
  end if;
  r := public.site_book(jsonb_build_object('code', c.link_code, 'pet', s.data ->> 'pet', 'service', s.data ->> 'service',
                                           'start', start_txt, 'notes', 'Requested by text',
                                           'timingOk', 'true'));   -- 110: a text request is confirmed by staff, who go over the price
  if not coalesce((r ->> 'ok')::boolean, false) then
    if r ->> 'error' = 'taken' then
      perform private.helper_offer(c, p_phone, (s.data ->> 'pet')::uuid, left(start_txt, 10)::date, 'taken');
    elsif r ->> 'error' in ('blocked', 'noshow_fee', 'fees') then   -- blocked, no-show fee to pay, or fees to agree to (103)
      delete from public.text_sessions where phone = p_phone;
      perform private.helper_reply('handoff', c, p_phone);
    else
      perform private.helper_reply('needs_details', c, p_phone, jsonb_build_object('pet', petname));
    end if;
    return;
  end if;
  -- Always a request for staff OK (even where online booking would be instant).
  select a.id into appt from public.appointments a
   where a.client_id = c.id and a.starts_at = (start_txt::timestamp at time zone 'America/Toronto') and a.source = 'client'
   order by a.created_at desc limit 1;
  if r ->> 'status' = 'booked' then
    update public.appointments set status = 'requested' where id = appt;
    update public.requests set status = 'pending', details = details || jsonb_build_object('booked', 'Requested by text (waiting for approval)')
     where appointment_id = appt and kind = 'appointment';
  else
    update public.requests set details = details || jsonb_build_object('booked', 'Requested by text (waiting for approval)')
     where appointment_id = appt and kind = 'appointment';
  end if;
  -- The helper's own "requested" reply replaces the automatic booking texts for this one.
  update public.messages set status = 'cancelled', error = 'Replaced by the text helper reply'
   where appointment_id = appt and status = 'queued' and template in ('approved', 'request_received');
  delete from public.text_sessions where phone = p_phone;
  perform private.helper_reply('requested', c, p_phone, jsonb_build_object('pet', petname,
    'day', trim(to_char(start_txt::timestamp, 'FMDay, FMMonth FMDD')),
    'time', lower(trim(to_char(start_txt::timestamp, 'FMHH12:MI AM')))));
end;
$function$;

-- ---------- 3 + 4. Online moves: exact short-notice fee (same rule as a cancel, VIP pass included) and the new estimate,
-- both shown and ticked before the move. Lower estimates apply by themselves. ----------
create or replace function public.site_move_options(p_code text, p_appt uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p_code);
  a public.appointments; i public.appointment_items; s public.services; pet public.pets;
  hrs numeric; d jsonb;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  select * into a from public.appointments where id = p_appt and client_id = c.id and status in ('booked', 'requested') and starts_at > now();
  if a.id is null then return jsonb_build_object('ok', false, 'error', 'noappointment'); end if;
  if (select count(*) from public.appointment_items where appointment_id = a.id) <> 1 then
    return jsonb_build_object('ok', false, 'error', 'call');
  end if;
  select * into i from public.appointment_items where appointment_id = a.id;
  select * into s from public.services where id = i.service_id and active;
  select * into pet from public.pets where id = i.pet_id and status = 'active';
  if s.id is null or pet.id is null or not s.online_bookable or s.needs_consult then
    return jsonb_build_object('ok', false, 'error', 'call');
  end if;
  hrs := extract(epoch from (a.starts_at - now())) / 3600;
  d := case when a.status = 'booked' then private.fee_decision(a.id, 'cancel') end;   -- the same rule as a cancel
  return jsonb_build_object('ok', true, 'ticket', a.id,
    'pet', jsonb_build_object('id', pet.id, 'name', pet.name, 'species', pet.species),
    'service', jsonb_build_object('id', s.id, 'name', coalesce(i.description, s.name)),
    'when', to_char(a.starts_at at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'notice', case when hrs < 24 then 'under24' when hrs < 48 then 'under48' else 'ok' end,
    'price', i.quoted_price,
    'feePercent', coalesce((d ->> 'policy_percent')::integer, 0),
    'feeFull', coalesce((d ->> 'full_fee')::numeric, 0),
    'pass', coalesce((d ->> 'pass_available')::boolean, false),
    'fee', case when coalesce((d ->> 'pass_available')::boolean, false) then 0 else coalesce((d ->> 'full_fee')::numeric, 0) end);
end;
$$;

create or replace function public.site_move(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  o jsonb; a public.appointments; starts timestamptz; d date; hrs numeric; mins integer;
  today date := (now() at time zone 'America/Toronto')::date;
  old_when text; new_when text; fd jsonb; fee numeric := 0; pass boolean := false; pct integer := 0;
  mp jsonb; newp numeric; oldp numeric; told timestamptz;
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
  if d < today or d > today + 60 then return jsonb_build_object('ok', false, 'error', 'date'); end if;

  -- Short notice: the same fee rule as a cancel (110). The client sees the exact amount and ticks it.
  if a.status = 'booked' then
    fd := private.fee_decision(a.id, 'cancel');
    pct := coalesce((fd ->> 'policy_percent')::integer, 0);
    pass := coalesce((fd ->> 'pass_available')::boolean, false);
    fee := case when pass then 0 else coalesce((fd ->> 'full_fee')::numeric, 0) end;
    told := (fd ->> 'told_at')::timestamptz;
    if pct > 0 and ((p ->> 'acknowledged') is distinct from 'true' or coalesce((p ->> 'fee')::numeric, -1) <> fee) then
      return jsonb_build_object('ok', false, 'error', 'fee', 'fee', fee, 'feeFull', (fd ->> 'full_fee')::numeric, 'pass', pass, 'feePercent', pct);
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
  if not exists (select 1 from private.client_starts_for((o -> 'pet' ->> 'id')::uuid, (o -> 'service' ->> 'id')::uuid, d,
                   (select array_agg(s.staff_id) from public.appointment_staff s where s.appointment_id = a.id),
                   not exists (select 1 from public.appointment_staff s
                                 join private.groomers_for((o -> 'service' ->> 'id')::uuid, (select species from public.pets where id = (o -> 'pet' ->> 'id')::uuid)) g
                                   on g.staff_id = s.staff_id and g.role = 'lead'
                                where s.appointment_id = a.id)) t where t = starts) then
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
  if newp is distinct from oldp then
    perform set_config('crzy.program_reprice', '1', true);
    perform set_config('crzy.price_reason', case when newp > oldp then 'Moved online: client OK''d the new estimate' else 'Moved online: lower estimate' end, true);
    update public.appointment_items
       set quoted_price = newp, price_pending = null,
           service_id = coalesce((mp ->> 'service')::uuid, service_id),
           description = case when description = (select x.name from public.services x where x.id = service_id) then coalesce(mp ->> 'name', description) else description end,
           price_rule = case when price_rule in ('program', 'regular') then coalesce(mp ->> 'rule', price_rule) else price_rule end,
           notes = case when coalesce(notes, '') in ('', 'Catch-up', 'Reset') then mp ->> 'timing' else notes end
     where id = (mp ->> 'item')::uuid;
    perform set_config('crzy.program_reprice', '', true);
    perform set_config('crzy.price_reason', '', true);
  end if;
  update public.appointment_items set price_pending = null where id = (mp ->> 'item')::uuid and price_pending is not null;
  update public.requests set done = true, status = 'approved', handled_at = now(),
         details = details || jsonb_build_object('resolved', 'Moved online: the client saw and OK''d the estimate')
   where kind = 'other' and not done and details ->> 'priceCheck' = mp ->> 'item';

  -- Short-notice fee or VIP pass, recorded like a cancel.
  if pct > 0 and pass then
    insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at)
    values (a.client_id, a.id, 'cancellation_fee', (fd ->> 'full_fee')::numeric, 'waived',
            'VIP life happens pass: moved with ' || (fd ->> 'hours_notice') || ' hours notice', null, now());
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
    'fee', fee, 'pass', pct > 0 and pass, 'estimate', newp);
end;
$$;

-- ---------- 5. The price of a visit if it moves to another day (one rule, used by the move screen and site_move) ----------
-- Monthly services: the year-plan rule (107/108: kept prices stay). Grooms: only the Catch-up / Reset part changes;
-- anything else on the line (handling level, kept price) stays as it is. Prices staff typed in by hand never change.
create or replace function private.move_price(p_appt uuid, p_day date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare a public.appointments; i public.appointment_items; s public.services; pick jsonb; newp numeric;
        late_old integer; late_new integer; why text := '';
begin
  select * into a from public.appointments where id = p_appt;
  select * into i from public.appointment_items where appointment_id = p_appt order by created_at limit 1;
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
$$;

-- ---------- 6. A cancelled time opens: staff get a list of clients who could move up (never sent by itself) ----------
create or replace function private.time_opened()
returns trigger language plpgsql security definer set search_path = '' as $$
declare x uuid; who text; cands jsonb;
begin
  if not (old.status = 'booked' and new.status = 'cancelled') then return null; end if;
  if coalesce(new.cancel_reason, '') like 'Salon closed%' or coalesce(new.cancel_reason, '') = 'Online request declined' then return null; end if;
  if old.starts_at < now() + interval '3 hours' or old.starts_at > now() + interval '60 days' then return null; end if;
  for x in select staff_id from public.appointment_staff where appointment_id = new.id loop
    select display_name into who from public.staff where id = x;
    -- Booked later with the same groomer (next 4 weeks) and the freed time fits them; asked-for-earlier first.
    select coalesce(jsonb_agg(c order by (c ->> 'wants')::boolean desc, c ->> 'starts'), '[]'::jsonb) into cands
      from (select jsonb_build_object('appt', a.id, 'starts', a.starts_at,
                     'when', to_char(a.starts_at at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM'),
                     'client', btrim(cl.first_name || ' ' || coalesce(cl.last_name, '')),
                     'pets', (select string_agg(distinct pp.name, ' & ') from public.appointment_items i join public.pets pp on pp.id = i.pet_id where i.appointment_id = a.id),
                     'wants', coalesce(a.notes, '') ilike '%earlier time%') c
              from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
              join public.clients cl on cl.id = a.client_id
             where s.staff_id = x and a.status = 'booked' and a.id <> new.id
               -- test clients only ever see test offers (and real clients never see test ones)
               and coalesce(cl.is_test, false) = coalesce((select t.is_test from public.clients t where t.id = new.client_id), false)
               and a.starts_at > old.starts_at and a.starts_at < old.starts_at + interval '28 days'
               and private.slot_ok_for(a.id, old.starts_at)
             order by (coalesce(a.notes, '') ilike '%earlier time%') desc, a.starts_at
             limit 5) q;
    if jsonb_array_length(cands) > 0 then
      insert into public.requests (kind, client_id, status, details)
      values ('other', new.client_id, 'pending', jsonb_build_object(
        'timeOpened', old.starts_at, 'staff', x, 'candidates', cands,
        'summary', to_char(old.starts_at at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM') || ' with ' || coalesce(who, 'staff')
                   || ' just opened (cancelled)',
        'notes', 'These clients are booked later and the time fits them. Tap Offer to text one the earlier time (they reply YES to take it).'));
    end if;
  end loop;
  return null;
end;
$$;
drop trigger if exists appointments_time_opened on public.appointments;
create trigger appointments_time_opened after update of status on public.appointments
  for each row execute function private.time_opened();
