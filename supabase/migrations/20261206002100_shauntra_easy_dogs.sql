-- =====================================================================
-- Shauntra takes easy small dogs to fill her days (Ellice, Dec 10)
--
-- Plain English:
--   * Shauntra prefers cats; dogs are harder on her hands. She may take a
--     dog ONLY to fill a day she's already working (never a new day), and
--     only an "easy" dog:
--       - service: Full Service / Short Coat / Bath and Tidy, up to 20 lb
--         (app_settings 'easy_dog_services'; no curly/dense or shedding coats,
--         no nails: all dog nails stay with Ellice)
--       - dog weighs 20 lb or less (staff.easy_dogs_max_lb)
--       - been here before, on schedule (not Catch-up or Reset)
--       - no temperament, handling or coat-condition notes, no health
--         notes, no estimate hold, doesn't need both groomers
--   * Ellice's times always come first: a time goes to Shauntra only when
--     Ellice doesn't have it. Flagged answers still wait for approval, with
--     a note to check it suits Shauntra.
--   * Moving online keeps the same groomer.
-- =====================================================================

alter table public.staff add column if not exists easy_dogs_max_lb numeric;
update public.staff set easy_dogs_max_lb = 20 where display_name = 'Shauntra';

insert into public.app_settings (key, value) values ('easy_dog_services',
  '["Full Service, up to 20 lb", "Short Coat, up to 20 lb", "Bath and Tidy, up to 20 lb"]'::jsonb)
on conflict (key) do nothing;

-- Which groomer (if any) can take this pet as an "easy small dog" on that day.
create or replace function private.easy_dog_groomer(p_pet uuid, p_service uuid, p_day date)
returns uuid language plpgsql stable security definer set search_path = '' as $$
declare pet public.pets; svc public.services; g uuid;
begin
  select * into pet from public.pets where id = p_pet;
  select * into svc from public.services where id = p_service;
  if pet.species is distinct from 'dog' or svc.groomers_needed <> 1 or pet.weight_lbs is null then return null; end if;
  if not exists (select 1 from jsonb_array_elements_text(coalesce((select value from public.app_settings where key = 'easy_dog_services'), '[]'::jsonb)) n
                  where n = svc.name) then return null; end if;
  select s.id into g from public.staff s
   where s.active and s.easy_dogs_max_lb is not null and pet.weight_lbs <= s.easy_dogs_max_lb
   order by s.site_number limit 1;
  if g is null then return null; end if;
  if pet.estimate_hold is not null or pet.needs_both_groomers then return null; end if;
  if not exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                  where i.pet_id = p_pet and a.status = 'done') then return null; end if;           -- been here before
  if private.days_late_for(p_pet, p_day) > 7 then return null; end if;                              -- not Catch-up / Reset
  if exists (select 1 from public.pet_care_notes n where n.pet_id = p_pet
              and n.kind in ('temperament', 'handling', 'coat_condition')) then return null; end if;
  if exists (select 1 from public.pet_health h where h.pet_id = p_pet and nullif(btrim(coalesce(h.vet_notes, '')), '') is not null) then return null; end if;
  return g;
end;
$$;
revoke all on function private.easy_dog_groomer(uuid, uuid, date) from public;

create or replace function private.client_starts_for(p_pet uuid, p_service uuid, p_day date, p_who uuid[], p_fill_only boolean)
returns setof timestamptz language plpgsql stable security definer set search_path = '' as $$
declare
  pet public.pets; svc public.services; who uuid[]; t timestamptz; ok boolean; x uuid;
  day_start timestamptz := p_day::timestamp at time zone 'America/Toronto';
  day_end timestamptz := (p_day + 1)::timestamp at time zone 'America/Toronto';
  busy boolean; first_open timestamptz;
  notice interval;
  empty_start time;
begin
  select * into pet from public.pets where id = p_pet;
  select * into svc from public.services where id = p_service;
  -- Minimum notice: short for nails, puppy/kitten and consults; longer for everything else.
  notice := make_interval(hours => coalesce((select (value ->> case when svc.category in ('nails', 'program', 'consult', 'add_on')
                                                                   then 'short' else 'standard' end)::integer
                                              from public.app_settings where key = 'min_notice_hours'), 24));
  if not exists (select 1 from public.booking_rules where key = 'no_gaps' and active) then
    if p_fill_only and not exists (select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
                                    where s.staff_id = any (p_who) and a.status in ('booked', 'done')
                                      and a.starts_at >= day_start and a.starts_at < day_end
                                      and a.client_id not in (select st.personal_client_id from public.staff st where st.personal_client_id is not null)) then
      return;
    end if;
    return query select t from private.starts_for(p_pet, p_service, p_day, case when cardinality(p_who) = 1 then p_who[1] end) t where t >= now() + notice;
    return;
  end if;
  who := p_who;
  if who is null then return; end if;
  -- Only a real client booking makes a day a working day. Personal time and personal appointments
  -- (a staff member's own "personal client") block their own time but never open a day (Ellice, Dec 10).
  busy := exists (select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
                   where s.staff_id = any (who) and a.status in ('booked', 'done') and a.starts_at >= day_start and a.starts_at < day_end
                     and a.client_id not in (select st.personal_client_id from public.staff st where st.personal_client_id is not null));
  -- Filling only (Shauntra's easy dogs): never opens a new day for her.
  if p_fill_only and not busy then return; end if;
  if not busy then
    -- Condensing (Ellice, Dec 10): a brand-new day is only offered when no day we're already
    -- working within 2 weeks either side has a time that fits.
    if exists (select 1 from public.booking_rules where key = 'condense_days' and active)
       and private.nearby_day_fits(p_pet, p_service, p_day, who) then return; end if;
    -- ...and never before that groomer's empty-day start (Ellice: 11 am; Shauntra keeps mornings).
    empty_start := coalesce((select max(st.empty_day_start) from public.staff st where st.id = any (who)), '00:00'::time);
  end if;
  for t in select st from private.starts_for(p_pet, p_service, p_day, case when cardinality(p_who) = 1 then p_who[1] end) st where st >= now() + notice loop
    if not busy then
      if private.local_time(t) < empty_start then continue; end if;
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

revoke all on function private.client_starts_for(uuid, uuid, date, uuid[], boolean) from public;

create or replace function private.client_starts(p_pet uuid, p_service uuid, p_day date)
returns setof timestamptz language plpgsql stable security definer set search_path = '' as $$
declare
  pet public.pets; svc public.services; who uuid[]; alt uuid;
begin
  select * into pet from public.pets where id = p_pet;
  select * into svc from public.services where id = p_service;
  if pet.id is null or svc.id is null then return; end if;
  if svc.groomers_needed = 2 then
    select array_agg(staff_id) into who from private.groomers_for(p_service, pet.species);
  else
    select array[staff_id] into who from private.groomers_for(p_service, pet.species) where role = 'lead' limit 1;
  end if;
  if who is null then return; end if;
  alt := private.easy_dog_groomer(p_pet, p_service, p_day);
  return query
    select distinct t from (
      select t from private.client_starts_for(p_pet, p_service, p_day, who, false) t
      union
      select t from private.client_starts_for(p_pet, p_service, p_day, array[alt], true) t where alt is not null and not (alt = any (who))
    ) x order by t;
end;
$$;

create or replace function public.site_book(p jsonb)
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

  late := private.days_late_for(pet.id, d);
  price := case when vip then 0 else private.price_for(pet.id, svc.id, late) end;  -- kept price if the pet has one
  first_visit := not exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                              where i.pet_id = pet.id and a.status = 'done');
  mode := coalesce((select value #>> '{}' from public.app_settings where key = 'client_booking'), 'approve');
  instant := not first_visit and not pet.needs_both_groomers and (vip or pet.estimate_hold is null) and (p ->> 'flagged') is distinct from 'true' and (mode = 'instant'
          or (mode = 'instant_on_plan' and exists (
                select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                 where i.pet_id = pet.id and a.status = 'done' and a.starts_at > starts - interval '56 days')));

  insert into public.appointments (client_id, starts_at, ends_at, status, source, notes)
  values (c.id, starts, starts + make_interval(mins => svc.planned_minutes),
          case when instant then 'booked' else 'requested' end, 'client',
          nullif(concat_ws(E'\n', client_notes, case when answers is not null then 'Online answers: ' || answers end,
                           case when (p ->> 'earlier') = 'true' then 'Wants an earlier time if one opens up' end), ''))
  returning id into appt;
  insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, planned_minutes, notes, perk)
  values (appt, pet.id, svc.id, case when vip then '⭐ VIP free visit: nails, eyes & ears' else svc.name end, price, svc.planned_minutes,
          case when vip then null when late between 8 and 28 then 'Catch-up' when late > 28 then 'Reset' end,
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
    'estimate', price, 'online', true,
    'notes', client_notes, 'answers', answers,
    'earlier', case when (p ->> 'earlier') = 'true' then 'Yes: tell them if an earlier time opens up' end, 'dontWant', left(private.site_clean(p ->> 'dontWant'), 500),
    'flags', nullif(left(private.site_clean(p ->> 'flagText'), 500), ''),
    'booked', case when instant then 'Booked instantly online'
                   when pet.needs_both_groomers then 'Waiting for approval (' || pet.name || ' needs both Shauntra and Ellice: book you both)'
                   when pet.estimate_hold is not null then 'Waiting for approval (estimate pending: ' || pet.estimate_hold || ')'
                   when (p ->> 'flagged') = 'true' then 'Waiting for approval (flagged: see their answers)'
                   when first_visit then 'Waiting for approval (first visit)'
                   else 'Waiting for approval' end));

  return jsonb_build_object('ok', true, 'status', case when instant then 'booked' else 'requested' end,
    'when', to_char(starts at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'estimate', case when vip or pet.estimate_hold is null then price end,
    'service', case when vip then 'VIP free visit: nails, eyes & ears' else svc.name end, 'pet', pet.name);
end;
$function$;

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
  -- Same groomer (Ellice, Dec 3): only times for the groomer(s) already on this appointment.
  if not exists (select 1 from private.client_starts_for((o -> 'pet' ->> 'id')::uuid, (o -> 'service' ->> 'id')::uuid, d,
                   (select array_agg(s.staff_id) from public.appointment_staff s where s.appointment_id = a.id),
                   not exists (select 1 from public.appointment_staff s
                                 join private.groomers_for((o -> 'service' ->> 'id')::uuid, (select species from public.pets where id = (o -> 'pet' ->> 'id')::uuid)) g
                                   on g.staff_id = s.staff_id and g.role = 'lead'
                                where s.appointment_id = a.id)) t where t = starts) then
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
