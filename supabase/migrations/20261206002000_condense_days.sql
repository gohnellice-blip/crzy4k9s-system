-- =====================================================================
-- Condense the days + time away for personal appointments (Ellice, Dec 10)
--
-- Plain English:
--   * A brand-new (empty) day is only offered online when no day we're
--     already working, within 2 weeks either side, has a time that fits.
--     Days with bookings always come first; this fills days instead of
--     spreading out. Staff can still book any day.
--   * When an empty day IS offered, Ellice's first time is 11:00 am
--     (staff.empty_day_start); Shauntra keeps mornings.
--   * Personal appointments block travel time too: 30 minutes before and
--     after by default (app_settings 'personal_travel_minutes'), changeable
--     per appointment on the staff screen ("Time away from the salon").
-- =====================================================================

alter table public.staff add column if not exists empty_day_start time;
update public.staff set empty_day_start = '11:00' where display_name = 'Ellice';

alter table public.appointments add column if not exists away_before_min integer check (away_before_min between 0 and 240);
alter table public.appointments add column if not exists away_after_min integer check (away_after_min between 0 and 240);

-- Switchable like 'no_gaps' (Settings → booking rules).
insert into public.booking_rules (key, description, active) values
  ('condense_days', 'Clients only see a brand-new day when no working day within 2 weeks has room', true)
on conflict (key) do nothing;

insert into public.app_settings (key, value) values ('personal_travel_minutes', '30'::jsonb)
on conflict (key) do nothing;

create or replace function private.travel_minutes()
returns integer language sql stable security definer set search_path = '' as $$
  select coalesce((select (value #>> '{}')::integer from public.app_settings where key = 'personal_travel_minutes'), 30)
$$;

-- Is there a day we're already working (a real client booking), within 2 weeks of p_day and
-- inside the 60-day booking window, where this pet + service fits? Nearest days checked first.
create or replace function private.nearby_day_fits(p_pet uuid, p_service uuid, p_day date, p_who uuid[])
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare
  today date := (now() at time zone 'America/Toronto')::date;
  d2 date;
begin
  for d2 in
    select distinct private.local_date(a.starts_at) as d
      from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
     where s.staff_id = any (p_who) and a.status in ('booked', 'done')
       and a.client_id not in (select st.personal_client_id from public.staff st where st.personal_client_id is not null)
       and a.starts_at >= (greatest(today, p_day - 14))::timestamp at time zone 'America/Toronto'
       and a.starts_at < (least(today + 60, p_day + 14) + 1)::timestamp at time zone 'America/Toronto'
     order by 1
  loop
    continue when d2 = p_day;
    if exists (select 1 from private.client_starts(p_pet, p_service, d2)) then return true; end if;
  end loop;
  return false;
end;
$$;
revoke all on function private.nearby_day_fits(uuid, uuid, date, uuid[]), private.travel_minutes() from public;

create or replace function private.check_house_rules(
  p_staff uuid, p_starts timestamptz, p_ends timestamptz, p_category text, p_exclude uuid default null)
returns void language plpgsql stable security definer set search_path = '' as $$
declare
  d date := private.local_date(p_starts);
  wd integer := extract(dow from private.local_date(p_starts));
  day_start timestamptz := d::timestamp at time zone 'America/Toronto';
  day_end timestamptz := (d + 1)::timestamp at time zone 'America/Toronto';
begin
  -- A whole day off: 8+ hours of personal time that day (how DaySmart days off, holidays and
  -- "Not Working" arrive, 9 am-7 pm) means that person is off ALL day, 7-8 pm included.
  -- Same 8-hour line the staff screen uses to show CLOSED. Staff can still "Book outside the rules".
  if exists (select 1 from public.time_off t
              where t.staff_id = p_staff and t.starts_at < day_end and t.ends_at > day_start
                and (t.ends_at - t.starts_at >= interval '8 hours'
                     or (t.starts_at <= day_start and t.ends_at >= day_end))) then
    raise exception 'Booking rule: % is off that day.', (select display_name from public.staff where id = p_staff);
  end if;
  -- Time away for personal appointments: the appointment itself plus travel before and after
  -- (default app_settings 'personal_travel_minutes', 30; staff can change it per appointment).
  if exists (select 1 from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
              where ast.staff_id = p_staff and a.status = 'booked'
                and (p_exclude is null or a.id <> p_exclude)
                and a.client_id in (select st.personal_client_id from public.staff st where st.personal_client_id is not null)
                and a.starts_at - make_interval(mins => coalesce(a.away_before_min, private.travel_minutes())) < p_ends
                and a.ends_at + make_interval(mins => coalesce(a.away_after_min, private.travel_minutes())) > p_starts) then
    raise exception 'Booking rule: % is away from the salon then.', (select display_name from public.staff where id = p_staff);
  end if;
  -- Saturdays: only on the set days (app_settings.open_saturdays), inside the set times, and no full service.
  if wd = 6 and exists (select 1 from public.booking_rules where key = 'saturdays_limited' and active) then
    if p_category not in ('nails', 'program', 'consult') then
      raise exception 'Booking rule: Saturdays are for nails, puppy/kitten visits and consultations only.';
    end if;
    if not exists (
      select 1 from jsonb_array_elements(coalesce((select value from public.app_settings where key = 'open_saturdays'), '[]'::jsonb)) o
       where (o ->> 'date')::date = d
         and private.local_time(p_starts) >= (o ->> 'from')::time
         and private.local_time(p_ends) <= (o ->> 'to')::time)
       -- A Saturday nail day: nail trims already booked that day set it (inside the usual Saturday hours).
       and not (
         exists (select 1 from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
                  where ast.staff_id = p_staff and a.status in ('booked', 'done')
                    and a.starts_at >= d::timestamp at time zone 'America/Toronto'
                    and a.starts_at < (d + 1)::timestamp at time zone 'America/Toronto'
                    and (p_exclude is null or a.id <> p_exclude)
                    and private.is_nails_only(a.id))
         and private.local_time(p_starts) >= coalesce((select (value ->> 'from')::time from public.app_settings where key = 'saturday_hours'), '10:00')
         and private.local_time(p_ends) <= coalesce((select (value ->> 'to')::time from public.app_settings where key = 'saturday_hours'), '16:00')) then
      raise exception 'Booking rule: Saturdays are only open on set days, at set times.';
    end if;
  end if;
  if p_category = 'nails' and exists (select 1 from public.booking_rules where key = 'nails_grouped' and active) then
    if not (
      -- (a) inside a nail block
      exists (select 1 from public.staff_hours h
               where h.staff_id = p_staff and h.kind = 'nail_block' and h.weekday = wd
                 and h.effective_from <= d and (h.effective_to is null or h.effective_to >= d)
                 and h.start_time <= private.local_time(p_starts) and h.end_time >= private.local_time(p_ends))
      -- (b) right next to (or alongside) another nail trim
      or exists (select 1 from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
                  where ast.staff_id = p_staff and a.status in ('booked', 'done')
                    and a.starts_at >= day_start and a.starts_at < day_end
                    and (p_exclude is null or a.id <> p_exclude)
                    and a.ends_at >= p_starts - interval '15 minutes' and a.starts_at <= p_ends + interval '15 minutes'
                    and private.is_nails_only(a.id))
      -- (c) end of the day: no full groom starts after it
      or not exists (select 1 from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
                      where ast.staff_id = p_staff and a.status in ('booked', 'done')
                        and a.starts_at >= day_start and a.starts_at < day_end
                        and (p_exclude is null or a.id <> p_exclude)
                        and a.starts_at >= p_ends
                        and not private.is_nails_only(a.id))
    ) then
      raise exception 'Booking rule: nail trims go next to other nail trims or at the end of the day, not between full grooms.';
    end if;
  end if;
end;
$$;

create or replace function private.client_starts(p_pet uuid, p_service uuid, p_day date)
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
    return query select t from private.starts_for(p_pet, p_service, p_day) t where t >= now() + notice;
    return;
  end if;
  if svc.groomers_needed = 2 then
    select array_agg(staff_id) into who from private.groomers_for(p_service, pet.species);
  else
    select array[staff_id] into who from private.groomers_for(p_service, pet.species) where role = 'lead' limit 1;
  end if;
  if who is null then return; end if;
  -- Only a real client booking makes a day a working day. Personal time and personal appointments
  -- (a staff member's own "personal client") block their own time but never open a day (Ellice, Dec 10).
  busy := exists (select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
                   where s.staff_id = any (who) and a.status in ('booked', 'done') and a.starts_at >= day_start and a.starts_at < day_end
                     and a.client_id not in (select st.personal_client_id from public.staff st where st.personal_client_id is not null));
  if not busy then
    -- Condensing (Ellice, Dec 10): a brand-new day is only offered when no day we're already
    -- working within 2 weeks either side has a time that fits.
    if exists (select 1 from public.booking_rules where key = 'condense_days' and active)
       and private.nearby_day_fits(p_pet, p_service, p_day, who) then return; end if;
    -- ...and never before that groomer's empty-day start (Ellice: 11 am; Shauntra keeps mornings).
    empty_start := coalesce((select max(st.empty_day_start) from public.staff st where st.id = any (who)), '00:00'::time);
  end if;
  for t in select st from private.starts_for(p_pet, p_service, p_day) st where st >= now() + notice loop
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
