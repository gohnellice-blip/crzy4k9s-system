-- =====================================================================
-- Same-day online booking with minimum notice (Ellice, Dec 4)
--
-- Plain English: clients can book today too, as long as there's enough
-- notice: 3 hours for nails, monthlys, puppy/kitten and consults; 24 hours
-- for full service, bath & tidy and the rest. Change the hours in
-- app_settings 'min_notice_hours' ({"short": 3, "standard": 24}).
-- Every other rule (no gaps, Saturdays, nails grouped...) still applies.
-- =====================================================================

insert into public.app_settings (key, value) values ('min_notice_hours', '{"short": 3, "standard": 24}'::jsonb)
on conflict (key) do nothing;

create or replace function private.client_starts(p_pet uuid, p_service uuid, p_day date)
returns setof timestamptz language plpgsql stable security definer set search_path = '' as $$
declare
  pet public.pets; svc public.services; who uuid[]; t timestamptz; ok boolean; x uuid;
  day_start timestamptz := p_day::timestamp at time zone 'America/Toronto';
  day_end timestamptz := (p_day + 1)::timestamp at time zone 'America/Toronto';
  busy boolean; first_open timestamptz;
  notice interval;
begin
  select * into pet from public.pets where id = p_pet;
  select * into svc from public.services where id = p_service;
  -- Minimum notice: short for nails, puppy/kitten and consults; longer for everything else.
  notice := make_interval(hours => coalesce((select (value ->> case when svc.category in ('nails', 'program', 'consult', 'add_on')
                                                                   then 'short' else 'standard' end)::integer
                                              from public.app_settings where key = 'min_notice_hours'), 24));
  if not exists (select 1 from public.booking_rules where key = 'no_gaps' and active) then
    return query select t from private.starts_for(p_pet, p_service, p_day) t where t >= now() + notice;
    return;
  end if;
  if svc.groomers_needed = 2 then
    select array_agg(staff_id) into who from private.groomers_for(p_service, pet.species);
  else
    select array[staff_id] into who from private.groomers_for(p_service, pet.species) where role = 'lead' limit 1;
  end if;
  if who is null then return; end if;
  busy := exists (select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
                   where s.staff_id = any (who) and a.status in ('booked', 'done') and a.starts_at >= day_start and a.starts_at < day_end)
       or exists (select 1 from public.time_off o where o.staff_id = any (who) and o.starts_at < day_end and o.ends_at > day_start
                     and o.ends_at - o.starts_at < interval '8 hours');
  for t in select st from private.starts_for(p_pet, p_service, p_day) st where st >= now() + notice loop
    if not busy then
      -- An empty day: only the first open time, so the day fills from the start.
      return next t; return;
    end if;
    ok := true;
    foreach x in array who loop
      if not (
        exists (select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
                 where s.staff_id = x and a.status in ('booked', 'done')
                   and ((a.ends_at between t - interval '15 minutes' and t)
                     or (a.starts_at between t + make_interval(mins => svc.planned_minutes)
                                          and t + make_interval(mins => svc.planned_minutes) + interval '15 minutes')))
        or exists (select 1 from public.time_off o
                    where o.staff_id = x and ((o.ends_at between t - interval '15 minutes' and t)
                      or (o.starts_at between t + make_interval(mins => svc.planned_minutes)
                                           and t + make_interval(mins => svc.planned_minutes) + interval '15 minutes')))) then
        ok := false; exit;
      end if;
    end loop;
    if ok then return next t; end if;
  end loop;
end;
$$;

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
      'estimate', public.quote_price(p_service, 0, late),
      'timing', case when late between 8 and 28 then 'Catch-up' when late > 28 then 'Reset' else '' end);
  end loop;
  return jsonb_build_object('ok', true, 'days', result, 'last_day', today + 60);
end;
$$;

create or replace function public.site_book(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  pet public.pets; svc public.services;
  starts timestamptz; d date; late integer; mode text; instant boolean; first_visit boolean;
  who uuid[]; appt uuid; price numeric; x uuid;
  today date := (now() at time zone 'America/Toronto')::date;
  answers text := left(private.site_clean(p ->> 'answers'), 800);
  client_notes text := nullif(left(btrim(coalesce(p ->> 'notes', '')), 500), '');
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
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

  late := private.days_late_for(pet.id, d);
  price := public.quote_price(svc.id, 0, late);
  first_visit := not exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                              where i.pet_id = pet.id and a.status = 'done');
  mode := coalesce((select value #>> '{}' from public.app_settings where key = 'client_booking'), 'approve');
  instant := not first_visit and (p ->> 'flagged') is distinct from 'true' and (mode = 'instant'
          or (mode = 'instant_on_plan' and exists (
                select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                 where i.pet_id = pet.id and a.status = 'done' and a.starts_at > starts - interval '56 days')));

  insert into public.appointments (client_id, starts_at, ends_at, status, source, notes)
  values (c.id, starts, starts + make_interval(mins => svc.planned_minutes),
          case when instant then 'booked' else 'requested' end, 'client',
          nullif(concat_ws(E'\n', client_notes, case when answers is not null then 'Online answers: ' || answers end,
                           case when (p ->> 'earlier') = 'true' then 'Wants an earlier time if one opens up' end), ''))
  returning id into appt;
  insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, planned_minutes, notes)
  values (appt, pet.id, svc.id, svc.name, price, svc.planned_minutes,
          case when late between 8 and 28 then 'Catch-up' when late > 28 then 'Reset' end);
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
    'pet', pet.name, 'service', svc.name,
    'summary', to_char(starts at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM'),
    'estimate', price, 'online', true,
    'notes', client_notes, 'answers', answers,
    'earlier', case when (p ->> 'earlier') = 'true' then 'Yes: tell them if an earlier time opens up' end, 'dontWant', left(private.site_clean(p ->> 'dontWant'), 500),
    'flags', nullif(left(private.site_clean(p ->> 'flagText'), 500), ''),
    'booked', case when instant then 'Booked instantly online'
                   when (p ->> 'flagged') = 'true' then 'Waiting for approval (flagged: see their answers)'
                   when first_visit then 'Waiting for approval (first visit)'
                   else 'Waiting for approval' end));

  return jsonb_build_object('ok', true, 'status', case when instant then 'booked' else 'requested' end,
    'when', to_char(starts at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'estimate', price, 'service', svc.name, 'pet', pet.name);
end;
$$;

create or replace function public.site_move(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  o jsonb;
  a public.appointments;
  starts timestamptz; d date; hrs numeric; mins integer;
  today date := (now() at time zone 'America/Toronto')::date;
  old_when text; new_when text; notice text;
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
  if hrs < 48 and (p ->> 'acknowledged') is distinct from 'true' then
    return jsonb_build_object('ok', false, 'error', 'acknowledge');
  end if;
  d := private.local_date(starts);
  if d < today or d > today + 60 then return jsonb_build_object('ok', false, 'error', 'date'); end if;
  perform set_config('crzy.skip_rules', '', true);  -- clients never skip rules
  if not exists (select 1 from private.client_starts((o -> 'pet' ->> 'id')::uuid, (o -> 'service' ->> 'id')::uuid, d) t where t = starts) then
    return jsonb_build_object('ok', false, 'error', 'taken');
  end if;
  mins := extract(epoch from (a.ends_at - a.starts_at)) / 60;
  old_when := to_char(a.starts_at at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM');
  new_when := to_char(starts at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM');
  begin
    -- One step: the double-booking guard re-checks the new time as it moves.
    update public.appointments
       set starts_at = starts, ends_at = starts + make_interval(mins => mins),
           notes = concat_ws(E'\n', nullif(notes, ''), 'Moved online from ' || old_when)
     where id = a.id;
  exception when others then return jsonb_build_object('ok', false, 'error', 'taken');
  end;
  notice := case when hrs < 24 then 'LESS THAN 24 HRS NOTICE (up to 100% fee acknowledged)'
                 when hrs < 48 then 'LESS THAN 48 HRS NOTICE (up to 50% fee acknowledged)'
                 else '48+ hrs notice' end;
  insert into public.requests (kind, client_id, appointment_id, status, details)
  values ('appointment', c.id, a.id, case when hrs < 48 then 'pending' else 'approved' end, jsonb_build_object(
    'pet', o -> 'pet' ->> 'name', 'service', o -> 'service' ->> 'name',
    'summary', 'Moved from ' || old_when || ' to ' || new_when, 'notice', notice, 'online', true,
    'booked', case when hrs < 48 then 'Moved online, short notice: decide on the fee' else 'Moved online' end));
  return jsonb_build_object('ok', true, 'when', to_char(starts at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'pet', o -> 'pet' ->> 'name', 'service', o -> 'service' ->> 'name', 'shortNotice', hrs < 48);
end;
$$;
