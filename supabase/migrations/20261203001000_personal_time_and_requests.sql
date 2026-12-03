-- =====================================================================
-- Personal time and answering client requests
--
-- Plain English:
--   * Personal time (dentist, eye doctor...) is saved for the person it
--     belongs to. Booking never offers those times.
--   * Personal time shows on the WORK page and the staff Timeline, with
--     the reason, for both Ellice and Shauntra.
--   * Requests get answered from the staff screens: Approve or Deny with a
--     message the client sees on their personal link (no new code here:
--     staff already have full access to requests).
-- =====================================================================

alter table public.time_off add column created_at timestamptz not null default now();

-- Booking checks: the same as before, plus personal time.
create or replace function private.check_slot(
  p_staff uuid, p_starts timestamptz, p_ends timestamptz,
  p_category text, p_is_cat boolean, p_exclude uuid default null)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  s public.staff;
  d date := private.local_date(p_starts);
  wd integer := extract(dow from private.local_date(p_starts));
  booked_minutes integer;
  cats integer;
  days_worked integer;
begin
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
   where ast.staff_id = p_staff and a.status in ('booked', 'done')
     and private.local_date(a.starts_at) = d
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
     where ast.staff_id = p_staff and a.status in ('booked', 'done') and p.species = 'cat'
       and private.local_date(a.starts_at) = d
       and (p_exclude is null or a.id <> p_exclude);
    if cats + 1 > s.max_cats_per_day then
      raise exception 'That would be more than % cats for % that day.', s.max_cats_per_day, s.display_name;
    end if;
  end if;

  if s.max_days_per_week is not null then
    select count(distinct private.local_date(a.starts_at)) into days_worked
      from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
     where ast.staff_id = p_staff and a.status in ('booked', 'done')
       and date_trunc('week', private.local_date(a.starts_at)) = date_trunc('week', d)
       and private.local_date(a.starts_at) <> d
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

  if exists (
    select 1 from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
     where ast.staff_id = p_staff and a.status in ('booked', 'done') and not a.allow_overlap
       and a.starts_at < p_ends and a.ends_at > p_starts
       and (p_exclude is null or a.id <> p_exclude)) then
    raise exception '% already has an appointment then.', s.display_name;
  end if;
end;
$$;


-- The WORK page: 60 days of this groomer's schedule (personal time included),
-- plus who else is working and their personal time.
create or replace function private.site_work(p_staff uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  today date := (now() at time zone 'America/Toronto')::date;
  last date := today + 60;
  days jsonb := '{}'::jsonb;
  d date;
begin
  for d in
    select x.d from (
      select (a.starts_at at time zone 'America/Toronto')::date as d from public.appointments a where a.status in ('booked', 'done')
      union
      select (t.starts_at at time zone 'America/Toronto')::date from public.time_off t) x
     where x.d between today and last
  loop
    days := days || jsonb_build_object(to_char(d, 'YYYY-MM-DD'), jsonb_build_object(
      'schedule', coalesce((
        select jsonb_agg(item.j order by item.starts_at) from (
          select a.starts_at, jsonb_build_object(
                   'date', to_char(d, 'YYYY-MM-DD'),
                   'time', private.clock(a.starts_at),
                   'service', coalesce((select string_agg(i.description, ' + ') from public.appointment_items i where i.appointment_id = a.id), ''),
                   'pet', coalesce((select string_agg(distinct p.name, ' & ') from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = a.id), ''),
                   'personal', a.client_id = (select s.personal_client_id from public.staff s where s.id = p_staff)) as j
            from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
           where ast.staff_id = p_staff and a.status in ('booked', 'done')
             and (a.starts_at at time zone 'America/Toronto')::date = d
          union all
          select t.starts_at, jsonb_build_object(
                   'date', to_char(d, 'YYYY-MM-DD'),
                   'time', private.clock(t.starts_at) || ' – ' || private.clock(t.ends_at),
                   'service', coalesce(t.reason, ''),
                   'pet', '',
                   'personal', true)
            from public.time_off t
           where t.staff_id = p_staff and (t.starts_at at time zone 'America/Toronto')::date = d) item), '[]'::jsonb),
      'snapshot', coalesce((
        select jsonb_agg(jsonb_build_object('who', o.display_name,
                 'from', case when o.first_start is null then null else private.clock(o.first_start) end,
                 'to', case when o.last_end is null then null else private.clock(o.last_end) end,
                 'personal', coalesce((select jsonb_agg(jsonb_build_object(
                                 'time', private.clock(t.starts_at) || ' – ' || private.clock(t.ends_at),
                                 'pet', coalesce(t.reason, '')) order by t.starts_at)
                               from public.time_off t
                              where t.staff_id = o.id and (t.starts_at at time zone 'America/Toronto')::date = d), '[]'::jsonb))
               order by o.display_name)
          from (select s.id, s.display_name,
                       (select min(a.starts_at) from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
                         where ast.staff_id = s.id and a.status in ('booked', 'done')
                           and (a.starts_at at time zone 'America/Toronto')::date = d) as first_start,
                       (select max(a.ends_at) from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
                         where ast.staff_id = s.id and a.status in ('booked', 'done')
                           and (a.starts_at at time zone 'America/Toronto')::date = d) as last_end
                  from public.staff s
                 where s.id <> p_staff and s.active) o
         where o.first_start is not null
            or exists (select 1 from public.time_off t where t.staff_id = o.id
                        and (t.starts_at at time zone 'America/Toronto')::date = d)), '[]'::jsonb)));
  end loop;
  return jsonb_build_object('date', to_char(today, 'YYYY-MM-DD'), 'last', to_char(last, 'YYYY-MM-DD'), 'days', days);
end;
$$;
revoke all on function private.site_work(uuid) from public;
