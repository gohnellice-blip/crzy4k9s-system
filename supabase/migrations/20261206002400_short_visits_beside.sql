-- =====================================================================
-- Short visits sit beside the day (Ellice, Dec 10)  -- paste-in 89
--
-- Plain English:
--   * A short visit (nail trims, add-ons, or anything 45 min or less)
--     must sit within 30 min of another client booking for that groomer
--     that day. So a $25 nail trim can't open a whole day by itself, and
--     can't sit alone hours after the day is done.
--   * Exceptions: the FIRST short visit on a nail day (Ellice: Mondays,
--     staff.nail_weekdays) or on an open Saturday can open that day.
--   * Applies to staff booking AND moving (Ellice books and reschedules by
--     hand). Staff can still tick "Book/Move outside the rules".
--   * Moving or cancelling an appointment: the staff screen now warns
--     which short visits were booked beside it and are left on their own
--     (public.staff_left_alone). Nobody is texted; staff decide.
--   * Rule on/off: booking_rules 'short_visits_beside'. Distance:
--     app_settings 'short_visit_beside_minutes' (30).
-- =====================================================================

insert into public.booking_rules (key, description, active) values
  ('short_visits_beside', 'Short visits (nails, add-ons, 45 min or less) go within 30 min of another booking that day, so they never open a day or sit alone. First short visit on a nail day or open Saturday is OK.', true)
on conflict (key) do nothing;
insert into public.app_settings (key, value) values ('short_visit_beside_minutes', '30'::jsonb)
on conflict (key) do nothing;

alter table public.staff add column if not exists nail_weekdays integer[] not null default '{}';
update public.staff set nail_weekdays = '{1}' where display_name ilike 'Ellice%' and nail_weekdays = '{}';

-- A short visit: nails/add-on category, or 45 minutes or less.
create or replace function private.is_short_visit(p_category text, p_starts timestamptz, p_ends timestamptz)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(p_category, '') in ('nails', 'add_on') or p_ends - p_starts <= interval '45 minutes'
$$;

create or replace function private.beside_minutes()
returns integer language sql stable security definer set search_path = '' as $$
  select coalesce((select (value #>> '{}')::integer from public.app_settings where key = 'short_visit_beside_minutes'), 30)
$$;

-- Another real client booking for this groomer within N minutes of [start, end] that day?
create or replace function private.near_other_booking(p_staff uuid, p_starts timestamptz, p_ends timestamptz,
                                                     p_exclude uuid default null, p_exclude2 uuid default null)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
     where s.staff_id = p_staff and a.status in ('booked', 'done')
       and (p_exclude is null or a.id <> p_exclude) and (p_exclude2 is null or a.id <> p_exclude2)
       and a.client_id not in (select st.personal_client_id from public.staff st where st.personal_client_id is not null)
       and private.local_date(a.starts_at) = private.local_date(p_starts)
       and a.ends_at >= p_starts - make_interval(mins => private.beside_minutes())
       and a.starts_at <= p_ends + make_interval(mins => private.beside_minutes()))
$$;

-- Is this groomer already working that day (a real client booking), not counting p_exclude?
create or replace function private.working_day_except(p_staff uuid, p_day date, p_exclude uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
                  where s.staff_id = p_staff and a.status in ('booked', 'done')
                    and (p_exclude is null or a.id <> p_exclude)
                    and a.starts_at >= p_day::timestamp at time zone 'America/Toronto'
                    and a.starts_at < (p_day + 1)::timestamp at time zone 'America/Toronto'
                    and a.client_id not in (select st.personal_client_id from public.staff st where st.personal_client_id is not null))
$$;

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
  -- Short visits sit beside the day (89): within 30 min of another booking, or the first one on a nail day / open Saturday.
  if exists (select 1 from public.booking_rules where key = 'short_visits_beside' and active)
     and private.is_short_visit(p_category, p_starts, p_ends)
     and not private.near_other_booking(p_staff, p_starts, p_ends, p_exclude)
     and not (
       not private.working_day_except(p_staff, d, p_exclude)
       and (wd = any ((select st.nail_weekdays from public.staff st where st.id = p_staff)::integer[])
            or (wd = 6 and exists (select 1 from jsonb_array_elements(coalesce((select value from public.app_settings where key = 'open_saturdays'), '[]'::jsonb)) o
                                    where (o ->> 'date')::date = d)))) then
    raise exception 'Booking rule: short visits go within % min of another booking that day, so they don''t open a day or sit on their own. (The first one on a nail day or open Saturday is fine.)', private.beside_minutes();
  end if;
end;
$$;

-- Staff only: move ignoring house rules (hours, limits and double booking still apply).
create or replace function public.move_appointment_anyway(p_appointment uuid, p_new_start timestamptz)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  perform set_config('crzy.skip_rules', 'on', true);
  perform public.move_appointment(p_appointment, p_new_start);
  update public.appointments set notes = concat_ws(' · ', nullif(btrim(coalesce(notes, '')), ''), 'Moved ignoring booking rules')
   where id = p_appointment;
end;
$$;

-- Before moving or cancelling: which short visits were booked beside this one and would be left on their own?
create or replace function public.staff_left_alone(p_appointment uuid)
returns table (appointment_id uuid, starts_at timestamptz, staff_name text, pets text)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'Only staff can see this.' using errcode = '42501'; end if;
  return query
  select b.id, b.starts_at, st.display_name,
         (select string_agg(distinct p.name, ' + ') from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = b.id)
    from public.appointments x
    join public.appointment_staff xs on xs.appointment_id = x.id
    join public.staff st on st.id = xs.staff_id
    join public.appointment_staff bs on bs.staff_id = xs.staff_id
    join public.appointments b on b.id = bs.appointment_id
   where x.id = p_appointment and b.id <> x.id and b.status = 'booked'
     and b.client_id not in (select s2.personal_client_id from public.staff s2 where s2.personal_client_id is not null)
     and private.local_date(b.starts_at) = private.local_date(x.starts_at)
     and (private.is_nails_only(b.id) or b.ends_at - b.starts_at <= interval '45 minutes')
     and b.ends_at >= x.starts_at - make_interval(mins => private.beside_minutes())
     and b.starts_at <= x.ends_at + make_interval(mins => private.beside_minutes())
     and not private.near_other_booking(xs.staff_id, b.starts_at, b.ends_at, x.id, b.id)
   order by b.starts_at;
end;
$$;

revoke all on function private.is_short_visit(text, timestamptz, timestamptz), private.near_other_booking(uuid, timestamptz, timestamptz, uuid, uuid),
  private.beside_minutes(), private.working_day_except(uuid, date, uuid) from public, anon, authenticated;
revoke all on function public.move_appointment_anyway(uuid, timestamptz), public.staff_left_alone(uuid) from public, anon;
grant execute on function public.move_appointment_anyway(uuid, timestamptz), public.staff_left_alone(uuid) to authenticated;
