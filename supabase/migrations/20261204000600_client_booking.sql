-- =====================================================================
-- Smart client booking from the personal link
--
-- Plain English:
--   * Clients pick a pet and a service (their last service is suggested) and
--     only ever see times that pass every rule: hours, limits, personal time,
--     who does what, house rules (nail grouping). Never "ignore rules".
--   * One setting decides what happens next (app_settings.client_booking):
--       'approve'          every booking waits for Ellice's one-tap approval (default)
--       'instant_on_plan'  pets seen in the last 8 weeks book instantly; others wait
--       'instant'          everyone books instantly
--   * A waiting booking holds nothing; approving re-checks the time first.
--   * The estimate uses the system price, including Catch-up/Reset when the
--     pet is past its 6-week plan.
--   * Bookable: services marked online_bookable that don't need a consult,
--     from tomorrow up to 60 days ahead, after check-in is complete.
-- =====================================================================

insert into public.app_settings (key, value) values ('client_booking', to_jsonb('approve'::text))
on conflict (key) do nothing;

-- The times engine, shared by staff and clients (staff check stays in the public wrapper).
create or replace function private.starts_for(p_pet uuid, p_service uuid, p_day date, p_staff uuid default null)
returns setof timestamptz language plpgsql stable security definer set search_path = '' as $$
declare
  pet public.pets; svc public.services; t timestamptz; who uuid[]; ok boolean; x uuid;
begin
  select * into pet from public.pets where id = p_pet;
  select * into svc from public.services where id = p_service;
  if pet.id is null or svc.id is null then return; end if;
  if svc.groomers_needed = 2 then
    select array_agg(staff_id) into who from private.groomers_for(p_service, pet.species);
  elsif p_staff is not null then
    who := array[p_staff];
  else
    select array[staff_id] into who from private.groomers_for(p_service, pet.species) where role = 'lead' limit 1;
  end if;
  if who is null then return; end if;
  for t in select generate_series((p_day + time '09:00') at time zone 'America/Toronto',
                                  (p_day + time '19:45') at time zone 'America/Toronto', interval '15 minutes') loop
    ok := true;
    foreach x in array who loop
      begin
        perform private.check_slot(x, t, t + make_interval(mins => svc.planned_minutes), svc.category, pet.species = 'cat');
      exception when others then ok := false;
      end;
      exit when not ok;
    end loop;
    if ok then return next t; end if;
  end loop;
end;
$$;

create or replace function public.available_starts(p_pet uuid, p_service uuid, p_day date, p_staff uuid default null)
returns setof timestamptz language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then
    raise exception 'Only staff can see availability.' using errcode = '42501';
  end if;
  return query select * from private.starts_for(p_pet, p_service, p_day, p_staff);
end;
$$;

-- Days late against a 6-week plan, from the pet's last completed visit (0 if never seen).
create or replace function private.days_late_for(p_pet uuid, p_day date)
returns integer language sql stable security definer set search_path = '' as $$
  select greatest(0, coalesce(p_day - (max(private.local_date(a.starts_at)) + 42), 0))::integer
    from public.appointments a join public.appointment_items i on i.appointment_id = a.id
   where i.pet_id = p_pet and a.status = 'done'
$$;

create or replace function private.client_ready(c public.clients)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare n jsonb := public.site_needs(c.link_code);
begin
  return coalesce((n ->> 'ok')::boolean, false) and jsonb_array_length(n -> 'client_missing') = 0
     and jsonb_array_length(n -> 'pets') = 0 and not (n ->> 'policies_needed')::boolean;
end;
$$;

-- What this client can book: their pets, the services each can have, and the suggested one.
create or replace function public.site_booking_options(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  return jsonb_build_object('ok', true,
    'mode', coalesce((select value #>> '{}' from public.app_settings where key = 'client_booking'), 'approve'),
    'pets', coalesce((select jsonb_agg(jsonb_build_object(
        'id', p.id, 'name', p.name, 'species', p.species,
        'suggested', (select i.service_id from public.appointment_items i join public.appointments a on a.id = i.appointment_id
                       join public.services s on s.id = i.service_id
                      where i.pet_id = p.id and a.status in ('done', 'booked') and s.online_bookable and s.active and not s.needs_consult
                      order by a.starts_at desc limit 1),
        'services', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'price', s.base_price,
                                 'minutes', s.planned_minutes, 'category', s.category) order by s.sort_order)
                                from public.services s
                               where s.active and s.online_bookable and not s.needs_consult
                                 and (s.species = 'any' or s.species = p.species)
                                 and (p.weight_lbs is null or s.max_lbs is null or s.max_lbs >= p.weight_lbs)), '[]'::jsonb))
        order by p.name)
      from public.pets p where p.client_id = c.id and p.status = 'active' and p.merged_into is null), '[]'::jsonb));
end;
$$;

-- Open times for a pet and service, day by day (tomorrow to 60 days ahead).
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
  for d in select generate_series(greatest(coalesce(p_from, today + 1), today + 1),
                                  least(greatest(coalesce(p_from, today + 1), today + 1) + least(greatest(coalesce(p_days, 7), 1), 14) - 1, today + 60),
                                  interval '1 day')::date loop
    select coalesce(jsonb_agg(to_char(t at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI') order by t), '[]'::jsonb)
      into times from private.starts_for(p_pet, p_service, d) t;
    late := private.days_late_for(p_pet, d);
    result := result || jsonb_build_object('date', d, 'times', times,
      'estimate', public.quote_price(p_service, 0, late),
      'timing', case when late between 8 and 28 then 'Catch-up' when late > 28 then 'Reset' else '' end);
  end loop;
  return jsonb_build_object('ok', true, 'days', result, 'last_day', today + 60);
end;
$$;

-- Book (or request) one of those times.
create or replace function public.site_book(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  pet public.pets; svc public.services;
  starts timestamptz; d date; late integer; mode text; instant boolean;
  who uuid[]; appt uuid; price numeric; x uuid;
  today date := (now() at time zone 'America/Toronto')::date;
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
  if svc.species <> 'any' and svc.species <> pet.species then return jsonb_build_object('ok', false, 'error', 'service'); end if;
  d := private.local_date(starts);
  if d <= today or d > today + 60 then return jsonb_build_object('ok', false, 'error', 'date'); end if;
  perform set_config('crzy.skip_rules', '', true);
  if not exists (select 1 from private.starts_for(pet.id, svc.id, d) t where t = starts) then
    return jsonb_build_object('ok', false, 'error', 'taken');
  end if;
  if svc.groomers_needed = 2 then
    select array_agg(staff_id) into who from private.groomers_for(svc.id, pet.species);
  else
    select array[staff_id] into who from private.groomers_for(svc.id, pet.species) where role = 'lead' limit 1;
  end if;

  late := private.days_late_for(pet.id, d);
  price := public.quote_price(svc.id, 0, late);
  mode := coalesce((select value #>> '{}' from public.app_settings where key = 'client_booking'), 'approve');
  instant := mode = 'instant'
          or (mode = 'instant_on_plan' and exists (
                select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                 where i.pet_id = pet.id and a.status = 'done' and a.starts_at > starts - interval '56 days'));

  insert into public.appointments (client_id, starts_at, ends_at, status, source, notes)
  values (c.id, starts, starts + make_interval(mins => svc.planned_minutes),
          case when instant then 'booked' else 'requested' end, 'client',
          nullif(left(btrim(coalesce(p ->> 'notes', '')), 500), ''))
  returning id into appt;
  insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, planned_minutes, notes)
  values (appt, pet.id, svc.id, svc.name, price, svc.planned_minutes,
          case when late between 8 and 28 then 'Catch-up' when late > 28 then 'Reset' end);
  foreach x in array who loop
    insert into public.appointment_staff (appointment_id, staff_id) values (appt, x);
  end loop;

  insert into public.requests (kind, client_id, appointment_id, status, details)
  values ('appointment', c.id, appt, case when instant then 'approved' else 'pending' end, jsonb_build_object(
    'pet', pet.name, 'service', svc.name,
    'summary', to_char(starts at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM'),
    'estimate', price, 'online', true,
    'notes', nullif(left(btrim(coalesce(p ->> 'notes', '')), 500), ''),
    'booked', case when instant then 'Booked instantly online' else 'Waiting for approval' end));

  return jsonb_build_object('ok', true, 'status', case when instant then 'booked' else 'requested' end,
    'when', to_char(starts at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'estimate', price, 'service', svc.name, 'pet', pet.name);
end;
$$;

-- Staff: approve (re-checks the time) or decline a client's online booking.
create or replace function public.answer_client_booking(p_request uuid, p_approve boolean, p_message text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.requests; a public.appointments; x uuid; cat boolean; cat_cat text;
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  select * into r from public.requests where id = p_request;
  if r.id is null or r.appointment_id is null then raise exception 'That request has no booking attached.'; end if;
  select * into a from public.appointments where id = r.appointment_id;
  if p_approve then
    if a.status <> 'requested' then raise exception 'This booking was already answered.'; end if;
    select bool_or(pp.species = 'cat'), max(s.category) into cat, cat_cat
      from public.appointment_items i left join public.pets pp on pp.id = i.pet_id left join public.services s on s.id = i.service_id
     where i.appointment_id = a.id;
    for x in select staff_id from public.appointment_staff where appointment_id = a.id loop
      perform private.check_slot(x, a.starts_at, a.ends_at, coalesce(cat_cat, 'groom'), coalesce(cat, false), a.id);
    end loop;
    update public.appointments set status = 'booked' where id = a.id;
  else
    update public.appointments set status = 'cancelled', cancelled_at = now(), cancel_reason = 'Online request declined'
     where id = a.id and status = 'requested';
  end if;
  update public.requests set status = case when p_approve then 'approved' else 'denied' end,
         message_to_client = nullif(btrim(coalesce(p_message, '')), ''), done = true,
         handled_at = now(), handled_by = (select auth.uid())
   where id = r.id;
end;
$$;

revoke all on function private.starts_for(uuid, uuid, date, uuid), private.days_late_for(uuid, date), private.client_ready(public.clients) from public;
revoke all on function public.site_booking_options(text), public.site_available(text, uuid, uuid, date, integer), public.site_book(jsonb) from public;
grant execute on function public.site_booking_options(text), public.site_available(text, uuid, uuid, date, integer), public.site_book(jsonb) to anon, authenticated;
revoke all on function public.answer_client_booking(uuid, boolean, text) from public, anon;
grant execute on function public.answer_client_booking(uuid, boolean, text) to authenticated;
