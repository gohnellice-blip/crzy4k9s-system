-- =====================================================================
-- Days off are closed all day; personal appointments never open a day
-- (Ellice, Dec 10 texting test) + a warmer "declined" text
--
-- Plain English:
--   * Bug 1: DaySmart days off (and holidays / "Not Working") arrive as
--     personal time from 9 am to 7 pm, but our hours run to 8 pm, so 7-8 pm
--     stayed bookable (a client was offered Wed Dec 16 at 7 pm, Ellice's day
--     off). Now 8+ hours of personal time in a day = off ALL day, the same
--     line the staff screen uses to show CLOSED. Staff can still use
--     "Book outside the rules".
--   * Bug 2: Shauntra's personal appointment (9-9:30) made her day count as a
--     working day, so clients saw 9:30 and 9:45 beside it. Now only real
--     client bookings make a day "open"; personal time and personal
--     appointments still block their own time.
--   * Unchanged (Ellice to decide later): a completely empty working day
--     still offers its first time online.
--   * "declined" text: warmer, invites them to rebook or just text us.
-- =====================================================================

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

update public.app_settings
   set value = value || jsonb_build_object('declined',
     'Hi {first}! So sorry, we can''t fit {pets} in on {day} at {time}. {message}We''d love to see you another time! Pick a new time here: {link} or text us anytime and we''ll get back to you as soon as we can. - Crzy4k9s & Cats 2. Reply STOP to opt out.')
 where key = 'text_templates';
