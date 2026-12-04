-- =====================================================================
-- Saturday nail days come from the nail trims already booked (Ellice, Dec 3)
--
-- Plain English: a Saturday is open when Ellice already has nail trims booked
-- that day (her pre-booked nail days set the dates), and only inside the
-- usual Saturday hours, 10:00 to 4:00 (app_settings 'saturday_hours').
-- Days can still be added by hand under Requests → Open Saturdays.
-- Saturdays stay nails, monthlys, puppy/kitten and consults only.
-- =====================================================================

insert into public.app_settings (key, value) values ('saturday_hours', '{"from": "10:00", "to": "16:00"}'::jsonb)
on conflict (key) do nothing;

create or replace function private.check_house_rules(
  p_staff uuid, p_starts timestamptz, p_ends timestamptz, p_category text, p_exclude uuid default null)
returns void language plpgsql stable security definer set search_path = '' as $$
declare
  d date := private.local_date(p_starts);
  wd integer := extract(dow from private.local_date(p_starts));
  day_start timestamptz := d::timestamp at time zone 'America/Toronto';
  day_end timestamptz := (d + 1)::timestamp at time zone 'America/Toronto';
begin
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
