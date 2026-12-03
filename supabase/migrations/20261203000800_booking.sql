-- =====================================================================
-- Booking: add, move and check appointments
--
-- Plain English: one place that books an appointment the same way every
-- time, so the rules can't be skipped:
-- - the right groomer is booked automatically (dogs: Ellice, cats:
--   Shauntra; matting removal books both, Shauntra working, Ellice holding)
-- - the estimate is worked out by the price calculator
-- - it must fit a working day: not before 9 AM, not after 8 PM, full
--   service finished by 6 PM, within each groomer's daily limit
--   (Ellice 8 hours, Shauntra 6 hours and 8 cats), and no double booking
-- - "available_starts" lists the times that would work on a given day
-- Moving an appointment re-checks all of the above.
-- =====================================================================

-- Toronto local date and time helpers.
create or replace function private.local_date(t timestamptz)
returns date language sql immutable set search_path = '' as
$$ select (t at time zone 'America/Toronto')::date $$;
create or replace function private.local_time(t timestamptz)
returns time language sql immutable set search_path = '' as
$$ select (t at time zone 'America/Toronto')::time $$;

-- Checks one groomer for one time slot. Raises a plain-English error if it doesn't fit.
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
    select 1 from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
     where ast.staff_id = p_staff and a.status in ('booked', 'done') and not a.allow_overlap
       and a.starts_at < p_ends and a.ends_at > p_starts
       and (p_exclude is null or a.id <> p_exclude)) then
    raise exception '% already has an appointment then.', s.display_name;
  end if;
end;
$$;

-- Which groomers a service needs for this pet (lead first).
create or replace function private.groomers_for(p_service uuid, p_species text)
returns table (staff_id uuid, role text)
language sql
stable
security definer
set search_path = ''
as $$
  select ss.staff_id, ss.role
    from public.service_staff ss
   where ss.service_id = p_service and ss.pet_species in (p_species, 'any')
   order by (ss.role = 'lead') desc;
$$;

-- Book. Returns the new appointment's id.
-- p_needs_level 0-3; p_days_late: days past the pet's planned date (0 if on time).
-- p_staff: for services either groomer may do (cat nails), pick one; otherwise leave empty.
create or replace function public.book_appointment(
  p_pet uuid, p_service uuid, p_starts timestamptz,
  p_needs_level integer default 0, p_days_late integer default 0,
  p_staff uuid default null, p_notes text default null)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  pet public.pets;
  svc public.services;
  ends timestamptz;
  appt uuid;
  x uuid;
  chosen uuid[];
  lead_count integer;
begin
  if not private.is_staff() then
    raise exception 'Only staff can book appointments.' using errcode = '42501';
  end if;
  select * into pet from public.pets where id = p_pet and status = 'active';
  if not found then raise exception 'Choose an active pet.'; end if;
  select * into svc from public.services where id = p_service and active;
  if not found then raise exception 'Choose an active service.'; end if;
  if svc.species <> 'any' and svc.species <> pet.species then
    raise exception '% is a % service, and % is a %.', svc.name, svc.species, pet.name, pet.species;
  end if;

  ends := p_starts + make_interval(mins => svc.planned_minutes);

  -- Who: assistants always come; among leads, the chosen one (or the only one).
  select count(*) into lead_count from private.groomers_for(p_service, pet.species) where role = 'lead';
  if lead_count = 0 then raise exception 'Nobody is set up to do % for a %.', svc.name, pet.species; end if;
  if svc.groomers_needed = 2 then
    select array_agg(staff_id) into chosen from private.groomers_for(p_service, pet.species);
  elsif p_staff is not null then
    if not exists (select 1 from private.groomers_for(p_service, pet.species) where staff_id = p_staff) then
      raise exception 'That groomer does not do % for a %.', svc.name, pet.species;
    end if;
    chosen := array[p_staff];
  else
    select array[staff_id] into chosen from private.groomers_for(p_service, pet.species) where role = 'lead' limit 1;
  end if;

  foreach x in array chosen loop
    perform private.check_slot(x, p_starts, ends, svc.category, pet.species = 'cat');
  end loop;

  insert into public.appointments (client_id, starts_at, ends_at, status, source, notes, created_by)
  values (pet.client_id, p_starts, ends, 'booked', 'staff', left(p_notes, 1000), (select auth.uid()))
  returning id into appt;

  insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, planned_minutes, notes)
  values (appt, pet.id, svc.id, svc.name,
          public.quote_price(svc.id, coalesce(p_needs_level, 0), coalesce(p_days_late, 0)), svc.planned_minutes,
          case when coalesce(p_needs_level, 0) > 0 or coalesce(p_days_late, 0) > 7
               then concat_ws('; ',
                 case when p_needs_level > 0 then 'Handling level ' || p_needs_level end,
                 case when p_days_late between 8 and 28 then 'Catch-up' when p_days_late > 28 then 'Reset' end)
          end);

  insert into public.appointment_staff (appointment_id, staff_id)
  select appt, c from unnest(chosen) as c;

  return appt;
end;
$$;

-- Move to a new start time (same length, same groomers). Re-checks every rule.
create or replace function public.move_appointment(p_appointment uuid, p_new_start timestamptz)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  a public.appointments;
  len interval;
  cat boolean;
  cat_cat text;
  st uuid;
begin
  if not private.is_staff() then
    raise exception 'Only staff can move appointments.' using errcode = '42501';
  end if;
  select * into a from public.appointments where id = p_appointment and status = 'booked';
  if not found then raise exception 'Only booked appointments can be moved.'; end if;
  len := a.ends_at - a.starts_at;
  select bool_or(p.species = 'cat'), max(s.category) into cat, cat_cat
    from public.appointment_items i
    left join public.pets p on p.id = i.pet_id
    left join public.services s on s.id = i.service_id
   where i.appointment_id = p_appointment;
  for st in select staff_id from public.appointment_staff where appointment_id = p_appointment loop
    perform private.check_slot(st, p_new_start, p_new_start + len, coalesce(cat_cat, 'groom'), coalesce(cat, false), p_appointment);
  end loop;
  update public.appointments set starts_at = p_new_start, ends_at = p_new_start + len where id = p_appointment;
end;
$$;

-- Start times (every 15 minutes) that would work on a day for this pet and service.
create or replace function public.available_starts(p_pet uuid, p_service uuid, p_day date, p_staff uuid default null)
returns setof timestamptz
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  pet public.pets;
  svc public.services;
  t timestamptz;
  who uuid[];
  ok boolean;
  x uuid;
begin
  if not private.is_staff() then
    raise exception 'Only staff can see availability.' using errcode = '42501';
  end if;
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
                                  (p_day + time '19:45') at time zone 'America/Toronto',
                                  interval '15 minutes') loop
    ok := true;
    foreach x in array who loop
      begin
        perform private.check_slot(x, t, t + make_interval(mins => svc.planned_minutes), svc.category, pet.species = 'cat');
      exception when others then
        ok := false;
      end;
      exit when not ok;
    end loop;
    if ok then return next t; end if;
  end loop;
end;
$$;

revoke all on function private.check_slot(uuid, timestamptz, timestamptz, text, boolean, uuid) from public;
revoke all on function private.groomers_for(uuid, text) from public;
revoke all on function public.book_appointment(uuid, uuid, timestamptz, integer, integer, uuid, text) from public, anon;
revoke all on function public.move_appointment(uuid, timestamptz) from public, anon;
revoke all on function public.available_starts(uuid, uuid, date, uuid) from public, anon;
grant execute on function public.book_appointment(uuid, uuid, timestamptz, integer, integer, uuid, text) to authenticated;
grant execute on function public.move_appointment(uuid, timestamptz) to authenticated;
grant execute on function public.available_starts(uuid, uuid, date, uuid) to authenticated;
