-- Full grooms after 3 PM only when short and straight after another visit (Ellice, Dec 19: "Yes, as written").
--
-- Plain English:
--   * After 3 PM, a full groom (full service, bath and tidy, specialist) can only be booked when it takes
--     90 minutes or less AND starts within 15 minutes of the end of another visit with the same groomer that day.
--     It still has to finish by 6 PM (unchanged). Bigger grooms, or a late groom on an empty afternoon, stop at 3.
--   * This applies everywhere times are offered: online booking and moves, the text helper, the annual schedule
--     builder, and staff booking. Staff can still override with "Book anyway" / "Show times outside the rules".
--   * Why: her top goal for the year is no gaps and never being held late; a small bath while a slow pickup is on
--     its way is fine. In the last 18 months, 61 of 79 late grooms sat after a gap or opened a day.
--   * Visits already booked are not changed. Nail trims and short visits are not affected.
--
-- Changes: app_settings.late_full_groom = {"after": "15:00", "maxMinutes": 90, "followWithin": 15};
--          private.check_slot (copied from 20261218047200_staff_override_any_rule.sql, one block added).
-- To undo: delete from public.app_settings where key = 'late_full_groom';  (the check then does nothing)

insert into public.app_settings (key, value)
values ('late_full_groom', '{"after": "15:00", "maxMinutes": 90, "followWithin": 15}'::jsonb)
on conflict (key) do nothing;

create or replace function private.check_slot(p_staff uuid, p_starts timestamp with time zone, p_ends timestamp with time zone, p_category text, p_is_cat boolean, p_exclude uuid DEFAULT NULL::uuid)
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
  -- Staff who chose "anyway" (Ellice, Dec 18: staff can always override).
  anyway boolean := coalesce(current_setting('crzy.skip_rules', true), '') = 'on' and coalesce(private.is_staff(), false);
  late record;
begin
  select (v ->> 'after')::time as after, coalesce((v ->> 'maxMinutes')::int, 90) as max_minutes,
         coalesce((v ->> 'followWithin')::int, 15) as follow_within
    into late
    from (select value v from public.app_settings where key = 'late_full_groom') x;
  -- 110: the visit being moved online never blocks itself.
  p_exclude := coalesce(p_exclude, nullif(current_setting('crzy.moving', true), '')::uuid);
  select * into s from public.staff where id = p_staff and active;
  if not found then
    raise exception 'That groomer is not available.';
  end if;

  if private.local_date(p_ends - interval '1 second') <> d then
    raise exception 'An appointment has to start and end on the same day.';
  end if;

  if not anyway and not exists (
    select 1 from public.staff_hours h
     where h.staff_id = p_staff and h.kind = 'work' and h.weekday = wd
       and h.effective_from <= d and (h.effective_to is null or h.effective_to >= d)
       and h.start_time <= private.local_time(p_starts)
       and (h.end_time >= private.local_time(p_ends) or private.local_time(p_ends) = '00:00')) then
    raise exception '% does not work at that time.', s.display_name;
  end if;

  if not anyway and (private.local_time(p_starts) < s.earliest_start or private.local_time(p_ends) > s.latest_end) then
    raise exception 'That is outside opening hours for %.', s.display_name;
  end if;

  if not anyway and p_category in ('groom', 'bath_tidy', 'specialist')
     and private.local_time(p_ends) > s.full_service_must_end_by then
    raise exception 'Full service has to finish by %.', to_char(s.full_service_must_end_by, 'FMHH12:MI AM');
  end if;
  if not anyway and p_category in ('groom', 'bath_tidy', 'specialist') and s.full_service_latest_start is not null
     and private.local_time(p_starts) > s.full_service_latest_start then
    raise exception 'Full service for % starts no later than %.', s.display_name, to_char(s.full_service_latest_start, 'FMHH12:MI AM');
  end if;
  -- After 3 PM a full groom has to be short and follow straight on from another visit (Ellice, Dec 19: no gaps,
  -- never held late; a small bath while she's there anyway is fine). Settings: app_settings.late_full_groom.
  if not anyway and p_category in ('groom', 'bath_tidy', 'specialist') and late.after is not null
     and private.local_time(p_starts) > late.after then
    if extract(epoch from (p_ends - p_starts)) / 60 > late.max_minutes or not exists (
         select 1 from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
          where ast.staff_id = p_staff and a.status in ('booked', 'done', 'requested')
            and (p_exclude is null or a.id <> p_exclude)
            and a.ends_at <= p_starts and a.ends_at >= p_starts - make_interval(mins => late.follow_within)) then
      raise exception 'After %, a full groom is booked only if it takes % minutes or less and starts right after another visit.',
        to_char(late.after, 'FMHH12:MI AM'), late.max_minutes;
    end if;
  end if;

  select coalesce(sum(extract(epoch from (a.ends_at - a.starts_at)) / 60), 0)::integer into booked_minutes
    from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
   where ast.staff_id = p_staff and a.status in ('booked', 'done', 'requested')
     and a.starts_at >= day_start and a.starts_at < day_end
     and (p_exclude is null or a.id <> p_exclude);
  if not anyway and s.max_daily_minutes is not null
     and booked_minutes + extract(epoch from (p_ends - p_starts)) / 60 > s.max_daily_minutes then
    raise exception 'That would go past % hours for % that day.', round(s.max_daily_minutes / 60.0, 1), s.display_name;
  end if;

  if not anyway and p_is_cat and s.max_cats_per_day is not null then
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
  if not anyway and s.max_days_per_week is not null and d >= coalesce(s.max_days_from, '-infinity'::date)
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

  if not anyway and exists (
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
$function$
;
