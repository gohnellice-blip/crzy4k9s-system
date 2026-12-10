-- =====================================================================
-- Late end-of-day spots for short visits (Ellice, Dec 10)  -- paste-in 88
--
-- Plain English:
--   * Ellice's online times normally end by 6 pm. A SHORT, SIMPLE visit can
--     go later, at the end of a day she's already working, because she's
--     usually waiting for a pickup anyway. It saves opening a whole new day.
--   * Short = nail trims (single, 4-week, 8-week, NTE, Then Some), eyes/ears
--     and small add-ons, the VIP free nails/eyes/ears visit. First visits OK.
--   * Simple = no flagged answers, doesn't need both groomers, no estimate
--     pending. On schedule = not Catch-up/Reset (overdue).
--   * How late: it must END no more than 30 min after the day's last pickup
--     (the latest-ending longer appointment that day, either groomer).
--     Short visits don't push that line later, so they can't chain to 8 pm.
--   * Shauntra keeps her strict 4 pm (online_end_flex = false).
--   * The line is a setting: app_settings 'late_short_after_pickup_minutes' (30).
-- =====================================================================

insert into public.app_settings (key, value) values ('late_short_after_pickup_minutes', '30'::jsonb)
on conflict (key) do nothing;

create or replace function private.short_service(p_service uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.services s where s.id = p_service
                  and (s.category in ('nails', 'add_on') or s.id = private.vip_service()))
$$;

-- A late end-of-day spot: short, simple, on schedule, and ending within 30 min of the day's last pickup.
create or replace function private.late_short_ok(p_pet uuid, p_service uuid, p_start timestamptz, p_end timestamptz)
returns boolean language sql stable security definer set search_path = '' as $$
  select private.short_service(p_service)
     and coalesce(current_setting('crzy.flagged', true), '') <> 'yes'
     and exists (select 1 from public.pets p where p.id = p_pet and not p.needs_both_groomers and p.estimate_hold is null)
     and private.days_late_for(p_pet, private.local_date(p_start)) <= 7
     and p_end <= (
       select max(a.ends_at) from public.appointments a
        where a.status in ('booked', 'done')
          and a.starts_at >= private.local_date(p_start)::timestamp at time zone 'America/Toronto'
          and a.starts_at < (private.local_date(p_start) + 1)::timestamp at time zone 'America/Toronto'
          and a.client_id not in (select st.personal_client_id from public.staff st where st.personal_client_id is not null)
          and exists (select 1 from public.appointment_items i where i.appointment_id = a.id and not private.short_service(i.service_id))
     ) + make_interval(mins => coalesce((select (value #>> '{}')::integer from public.app_settings where key = 'late_short_after_pickup_minutes'), 30))
$$;

drop function if exists private.online_end_ok(uuid[], timestamptz, timestamptz);
create or replace function private.online_end_ok(p_who uuid[], p_start timestamptz, p_end timestamptz, p_pet uuid, p_service uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select not exists (
    select 1 from unnest(p_who) x join public.staff s on s.id = x
     where s.online_end_by is not null
       and private.local_time(p_end) > s.online_end_by
       and not (s.online_end_flex and (
             -- her day already runs at least this late
             exists (select 1 from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
                      where ast.staff_id = x and a.status in ('booked', 'done')
                        and a.starts_at >= private.local_date(p_start)::timestamp at time zone 'America/Toronto'
                        and a.starts_at < (private.local_date(p_start) + 1)::timestamp at time zone 'America/Toronto'
                        and a.client_id not in (select st.personal_client_id from public.staff st where st.personal_client_id is not null)
                        and a.ends_at >= p_end)
             -- or a nail block covers it
             or exists (select 1 from public.staff_hours h
                         where h.staff_id = x and h.kind = 'nail_block'
                           and h.weekday = extract(dow from private.local_date(p_start))
                           and h.effective_from <= private.local_date(p_start)
                           and (h.effective_to is null or h.effective_to >= private.local_date(p_start))
                           and h.start_time <= private.local_time(p_start) and h.end_time >= private.local_time(p_end))
             -- or a short, simple, on-schedule visit at the end of the day (Dec 10)
             or private.late_short_ok(p_pet, p_service, p_start, p_end))))
$$;

-- Same as 87, now passing the pet + service to the latest-finish check.
create or replace function private.client_starts_for(p_pet uuid, p_service uuid, p_day date, p_who uuid[], p_fill_only boolean)
returns setof timestamptz language plpgsql stable security definer set search_path = '' as $$
declare
  pet public.pets; svc public.services; t timestamptz;
  busy boolean; notice interval; earliest timestamptz;
  empty_start time; sw uuid[];
begin
  select * into pet from public.pets where id = p_pet;
  select * into svc from public.services where id = p_service;
  if pet.id is null or svc.id is null or p_who is null then return; end if;
  -- Minimum notice: short for nails, puppy/kitten and consults; longer for everything else.
  notice := make_interval(hours => coalesce((select (value ->> case when svc.category in ('nails', 'program', 'consult', 'add_on')
                                                                   then 'short' else 'standard' end)::integer
                                              from public.app_settings where key = 'min_notice_hours'), 24));
  earliest := now() + notice;
  -- Only a real client booking makes a day a working day (personal time never opens a day).
  busy := exists (select 1 from unnest(p_who) x where private.working_day(x, p_day));
  -- Filling only (Shauntra's easy dogs): never opens a new day for her.
  if p_fill_only and not busy then return; end if;
  if not exists (select 1 from public.booking_rules where key = 'no_gaps' and active) then
    return query select st from private.starts_for(p_pet, p_service, p_day, case when cardinality(p_who) = 1 then p_who[1] end) st
                  where st >= earliest and private.online_end_ok(p_who, st, st + make_interval(mins => svc.planned_minutes), p_pet, p_service);
    return;
  end if;
  sw := private.slot_who(p_pet, p_service, p_who);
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
      if private.slot_free(sw, t, svc.planned_minutes, svc.category, pet.species = 'cat')
         and private.online_end_ok(p_who, t, t + make_interval(mins => svc.planned_minutes), p_pet, p_service) then
        return next t; return;
      end if;
    end loop;
    return;
  end if;
  -- A working day: only times right beside a booking for everyone involved, then the full check on those few.
  for t in select g from generate_series((p_day + time '09:00') at time zone 'America/Toronto',
                                         (p_day + time '19:45') at time zone 'America/Toronto', interval '15 minutes') g
            where g >= earliest
              and not exists (select 1 from unnest(p_who) x where not private.beside_booking(x, g, svc.planned_minutes)) loop
    if private.online_end_ok(p_who, t, t + make_interval(mins => svc.planned_minutes), p_pet, p_service)
       and private.slot_free(sw, t, svc.planned_minutes, svc.category, pet.species = 'cat') then
      return next t;
    end if;
  end loop;
end;
$$;

create or replace function public.staff_why_not(p_pet uuid, p_service uuid, p_day date, p_time time, p_staff uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  pet public.pets; svc public.services; who uuid[]; sw uuid[]; x uuid;
  t timestamptz := (p_day + p_time) at time zone 'America/Toronto';
  staff_msg text; online_msg text; notice integer; empty_start time; first_t timestamptz;
  today date := (now() at time zone 'America/Toronto')::date;
begin
  if not private.is_staff() then raise exception 'Only staff can see this.' using errcode = '42501'; end if;
  select * into pet from public.pets where id = p_pet;
  select * into svc from public.services where id = p_service;
  if pet.id is null or svc.id is null then return jsonb_build_object('staff', 'Pick a pet and a service first.'); end if;
  if svc.groomers_needed = 2 then
    select array_agg(staff_id) into who from private.groomers_for(p_service, pet.species);
  elsif p_staff is not null then who := array[p_staff];
  else select array[staff_id] into who from private.groomers_for(p_service, pet.species) where role = 'lead' limit 1;
  end if;
  if who is null then return jsonb_build_object('staff', 'No groomer is set up for this service and pet.'); end if;
  foreach x in array who loop
    begin
      perform private.check_slot(x, t, t + make_interval(mins => svc.planned_minutes), svc.category, pet.species = 'cat');
    exception when others then staff_msg := sqlerrm; exit;
    end;
  end loop;
  -- Online (what clients see)
  notice := coalesce((select (value ->> case when svc.category in ('nails', 'program', 'consult', 'add_on') then 'short' else 'standard' end)::integer
                        from public.app_settings where key = 'min_notice_hours'), 24);
  if exists (select 1 from private.client_starts(p_pet, p_service, p_day) s where s = t) then
    online_msg := 'Clients can book this time online.';
  elsif not svc.online_bookable or svc.needs_consult then
    online_msg := 'This service can''t be booked online.';
  elsif staff_msg is not null then
    online_msg := 'Not online either (same reason).';
  elsif t < now() + make_interval(hours => notice) then
    online_msg := 'Too soon for online booking: clients need ' || notice || ' hours'' notice for this service.';
  elsif p_day > today + 60 then
    online_msg := 'More than 60 days ahead: clients can only book 60 days out.';
  elsif exists (select 1 from public.booking_rules where key = 'no_gaps' and active)
        and not exists (select 1 from unnest(who) w where private.working_day(w, p_day)) then
    empty_start := coalesce((select max(st.empty_day_start) from public.staff st where st.id = any (who)), '00:00'::time);
    if exists (select 1 from public.booking_rules where key = 'condense_days' and active)
       and private.nearby_day_fits(p_pet, p_service, p_day, who) then
      online_msg := 'Nobody is booked that day yet, and a day you''re already working within 2 weeks has room, so clients are sent there first.';
    elsif p_time < empty_start then
      online_msg := 'Nobody is booked that day yet: online times on an empty day start at ' || to_char(empty_start, 'FMHH12:MI AM') || '.';
    else
      select min(s) into first_t from private.client_starts(p_pet, p_service, p_day) s;
      online_msg := 'Nobody is booked that day yet: clients only see the first open time'
        || coalesce(' (' || to_char(first_t at time zone 'America/Toronto', 'FMHH12:MI AM') || ')', '') || ', so the day fills from the start.';
    end if;
  elsif exists (select 1 from public.booking_rules where key = 'no_gaps' and active)
        and exists (select 1 from unnest(who) w where not private.beside_booking(w, t, svc.planned_minutes)) then
    online_msg := 'Not right beside another booking, so it would leave a gap (no-gaps rule).';
  elsif not private.online_end_ok(who, t, t + make_interval(mins => svc.planned_minutes), p_pet, p_service) then
    online_msg := 'It would end after the latest online finish ('
      || (select string_agg(st.display_name || ' ' || to_char(st.online_end_by, 'FMHH12:MI AM'), ', ') from public.staff st where st.id = any (who) and st.online_end_by is not null)
      || '). Later is only for short, simple, on-schedule visits (nails, eyes/ears, add-ons), ending no more than 30 min after the day''s last pickup.';
  else
    online_msg := 'Not offered online.';
  end if;
  return jsonb_build_object('staff', coalesce('Not open: ' || staff_msg, 'Open: you can book this time.'), 'online', online_msg);
end;
$$;

-- The client page tells us about flagged answers, so a flagged pet never gets a late spot.
create or replace function public.site_available_flagged(p_code text, p_pet uuid, p_service uuid, p_from date, p_days integer default 7, p_flagged boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform set_config('crzy.flagged', case when p_flagged then 'yes' else '' end, true);
  return public.site_available(p_code, p_pet, p_service, p_from, p_days);
end;
$$;
revoke all on function public.site_available_flagged(text, uuid, uuid, date, integer, boolean) from public;
grant execute on function public.site_available_flagged(text, uuid, uuid, date, integer, boolean) to anon, authenticated;

create or replace function public.site_book_suggested(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform set_config('crzy.picked_suggested', case when (p ->> 'suggested') = 'true' then 'yes' else '' end, true);
  perform set_config('crzy.flagged', case when (p ->> 'flagged') = 'true' then 'yes' else '' end, true);
  return public.site_book(p);
end;
$$;

revoke all on function private.short_service(uuid), private.late_short_ok(uuid, uuid, timestamptz, timestamptz),
  private.online_end_ok(uuid[], timestamptz, timestamptz, uuid, uuid) from public;
revoke all on function public.staff_why_not(uuid, uuid, date, time, uuid) from public, anon;
grant execute on function public.staff_why_not(uuid, uuid, date, time, uuid) to authenticated;
