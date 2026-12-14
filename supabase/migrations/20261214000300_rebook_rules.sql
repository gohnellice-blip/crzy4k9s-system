-- Paste-in 113: rebooking rules (Ellice, Dec 14, 2026).
--  * Full service is pre-booked at 6 weeks or less only. Monthly and nails: 4 weeks (31 days of room).
--    The "up to 8-week" nail plan is retired. Kept client prices are NOT changed here.
--  * Only grooms and baths restart the 6-week clock (nail trims used to).
--  * "Puppies & Kittens 2" is the program's name.
--  * Shauntra can do everything Ellice can.
--  * An accidental "helped" tap can be undone, and helper time removed.
--  * Late two visits in a row: a card for staff. Nothing is blocked or changed by itself.

-- ---------- 1. Program name ----------
update public.services set name = replace(name, 'Puppy or Kitten Program', 'Puppies & Kittens 2')
 where name like 'Puppy or Kitten Program%';

-- ---------- 2. Monthly = 4 weeks ----------
update public.services set active = false, online_bookable = false where name = 'Nail Trim, up to 8-week plan';

create or replace function private.program_pick(p_pet uuid, p_service uuid, p_day date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  s public.services; pick public.services; pl public.schedule_plans;
  last date; gap integer; rule text;
  grace jsonb := (select value from public.app_settings where key = 'program_grace');
  four public.services; single public.services; kept numeric;
begin
  select * into s from public.services where id = p_service;
  if s.id is null or s.program_family is null then return null; end if;
  if s.program_family = 'nails' then
    select * into four from public.services where program_family = 'nails' and name = 'Nail Trim, 4-week plan';
    select * into single from public.services where program_family = 'nails' and name = 'Nail Trim, single';
  end if;
  -- 108: a pet's own kept price (Ellice: "keep existing client prices") wins. It only changes with the client's OK.
  select k.price into kept from public.pet_kept_prices k where k.pet_id = p_pet and k.kind = s.program_family;
  if kept is not null then
    pick := case when s.program_family = 'nails' then four else s end;
    return jsonb_build_object('service', pick.id, 'name', pick.name, 'price', kept, 'rule', 'kept',
      'programPrice', kept, 'regularPrice', coalesce(s.alacarte_price, single.base_price, s.base_price),
      'minutes', pick.planned_minutes);
  end if;
  -- A year plan for this pet and this kind of service, still running.
  select pl0.* into pl from public.schedule_plans pl0 join public.services ps on ps.id = pl0.service_id
   where pl0.pet_id = p_pet and pl0.status in ('approved', 'booked') and ps.program_family = s.program_family
     and exists (select 1 from public.schedule_plan_items it where it.plan_id = pl0.id
                  and private.local_date(it.starts_at) >= p_day - 63)
   order by pl0.created_at desc limit 1;
  if pl.id is not null then
    last := private.last_visit_before(p_pet, p_day);
    gap := p_day - last;
    -- 113: monthly means 4 weeks. Up to 31 days, to leave room for holidays and closures.
    rule := case when gap is not null and gap <= 31 then 'program' else 'regular' end;
  elsif grace is not null and (grace ->> 'until' is null or p_day < (grace ->> 'until')::date)
        and exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                     where i.pet_id = p_pet and a.status = 'done'
                       and private.visit_family(i.service_id, i.description) = s.program_family
                       and private.local_date(a.starts_at) < (grace ->> 'visitsBefore')::date) then
    -- Already a monthly client before 107: today's rule (nails by how long since the last visit; others the program price).
    last := private.last_visit_before(p_pet, p_day, true);
    gap := p_day - last;
    rule := case when gap is not null and gap <= 31 then 'grace' else 'regular' end;
  else
    rule := 'regular';
  end if;

  if s.program_family = 'nails' then
    pick := case when rule = 'regular' then single else four end;
    return jsonb_build_object('service', pick.id, 'name', pick.name, 'price', pick.base_price,
      'rule', rule,
      'programPrice', four.base_price, 'regularPrice', single.base_price, 'minutes', pick.planned_minutes,
      'onScheduleBy', case when pl.id is not null and last is not null then last + 31 end);
  end if;
  return jsonb_build_object('service', s.id, 'name', s.name,
    'price', case when rule = 'regular' then coalesce(s.alacarte_price, s.base_price) else s.base_price end,
    'rule', rule, 'programPrice', s.base_price, 'regularPrice', coalesce(s.alacarte_price, s.base_price),
    'minutes', s.planned_minutes,
    'onScheduleBy', case when pl.id is not null and last is not null then last + 31 end);
end;
$$;

-- Year plans: full service / bath 6 weeks at most; monthly and nail programs 4.
create or replace function private.check_plan_interval()
returns trigger language plpgsql security definer set search_path = '' as $$
declare s public.services;
begin
  select * into s from public.services where id = new.service_id;
  if (s.program_family is not null or s.category = 'nails') and new.interval_weeks > 4 then
    raise exception 'Monthly and nail programs are every 4 weeks.';
  end if;
  if s.category in ('groom', 'bath_tidy') and new.interval_weeks > 6 then
    raise exception 'Full service is pre-booked every 6 weeks or less.';
  end if;
  return new;
end;
$$;
drop trigger if exists schedule_plans_interval on public.schedule_plans;
create trigger schedule_plans_interval before insert or update of interval_weeks, service_id on public.schedule_plans
  for each row execute function private.check_plan_interval();

-- ---------- 3. What restarts the 6-week clock: grooms and baths only ----------
create or replace function private.is_groom_line(p_service uuid, p_description text)
returns boolean language sql stable security definer set search_path = '' as $$
  select case when p_service is not null
              then coalesce((select category in ('groom', 'bath_tidy', 'program', 'specialist') from public.services where id = p_service), false)
              -- DaySmart copies have no menu link: go by the name.
              else coalesce(p_description, '') ~* '(full service|bath|strip|puppy|sedated groom|shedding)' end
$$;

create or replace function private.days_late_for(p_pet uuid, p_day date)
returns integer language sql stable security definer set search_path = '' as $$
  select greatest(0, coalesce(p_day - (max(private.local_date(a.starts_at)) + 42), 0))::integer
    from public.appointments a join public.appointment_items i on i.appointment_id = a.id
   where i.pet_id = p_pet and (a.status = 'done' or (a.status = 'booked' and a.ends_at < now()))
     and private.local_date(a.starts_at) <= p_day
     and private.is_groom_line(i.service_id, i.description)
$$;

-- "Not overdue" for a short late visit still looks at any visit, nail trims included (as before).
create or replace function private.days_late_any(p_pet uuid, p_day date)
returns integer language sql stable security definer set search_path = '' as $$
  select greatest(0, coalesce(p_day - (max(private.local_date(a.starts_at)) + 42), 0))::integer
    from public.appointments a join public.appointment_items i on i.appointment_id = a.id
   where i.pet_id = p_pet and (a.status = 'done' or (a.status = 'booked' and a.ends_at < now()))
     and private.local_date(a.starts_at) <= p_day
$$;
CREATE OR REPLACE FUNCTION private.late_short_ok(p_pet uuid, p_service uuid, p_start timestamp with time zone, p_end timestamp with time zone)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select private.short_service(p_service)
     and coalesce(current_setting('crzy.flagged', true), '') <> 'yes'
     and exists (select 1 from public.pets p where p.id = p_pet and not p.needs_both_groomers and p.estimate_hold is null)
     and private.days_late_any(p_pet, private.local_date(p_start)) <= 7
     and p_end <= (
       select max(a.ends_at) from public.appointments a
        where a.status in ('booked', 'done')
          and a.starts_at >= private.local_date(p_start)::timestamp at time zone 'America/Toronto'
          and a.starts_at < (private.local_date(p_start) + 1)::timestamp at time zone 'America/Toronto'
          and a.client_id not in (select st.personal_client_id from public.staff st where st.personal_client_id is not null)
          and exists (select 1 from public.appointment_items i where i.appointment_id = a.id and not private.short_service(i.service_id))
     ) + make_interval(mins => coalesce((select (value #>> '{}')::integer from public.app_settings where key = 'late_short_after_pickup_minutes'), 30))
$function$;

-- For staff booking ahead: visits already on the calendar count too (rebooking from today's visit).
create or replace function private.staff_days_late(p_pet uuid, p_day date)
returns integer language sql stable security definer set search_path = '' as $$
  select greatest(0, coalesce(p_day - (max(private.local_date(a.starts_at)) + 42), 0))::integer
    from public.appointments a join public.appointment_items i on i.appointment_id = a.id
   where i.pet_id = p_pet and a.status in ('done', 'booked')
     and private.local_date(a.starts_at) < p_day
     and private.is_groom_line(i.service_id, i.description)
$$;

-- What the booking form shows: the price the database would save, how late the day is, and last time.
create or replace function public.staff_estimate(p_pet uuid, p_service uuid, p_day date,
                                                 p_level integer default 0, p_late integer default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.services; auto integer; late integer; pick jsonb; price numeric; l record;
begin
  if not private.is_staff() then raise exception 'Only staff.' using errcode = '42501'; end if;
  select * into s from public.services where id = p_service;
  if s.id is null then return null; end if;
  auto := private.staff_days_late(p_pet, p_day);
  late := coalesce(p_late, auto);
  pick := private.program_pick(p_pet, p_service, p_day);
  if pick is not null then
    price := (pick ->> 'price')::numeric;
  elsif s.category in ('groom', 'bath_tidy')
        and exists (select 1 from public.pet_kept_prices k where k.pet_id = p_pet and k.kind = s.category) then
    price := private.price_for(p_pet, p_service, late);
  else
    price := public.quote_price(p_service, coalesce(p_level, 0), late);
  end if;
  select coalesce(i.final_price, i.quoted_price) price, private.local_date(a.starts_at) as day, i.notes
    into l from public.appointments a join public.appointment_items i on i.appointment_id = a.id
   where i.pet_id = p_pet and a.status in ('done', 'booked') and private.local_date(a.starts_at) < p_day
     and (i.service_id = p_service or (i.service_id is null and lower(btrim(i.description)) = lower(btrim(s.name))))
     and coalesce(i.final_price, i.quoted_price) > 0
   order by a.starts_at desc limit 1;
  return jsonb_build_object('price', price, 'daysLate', auto, 'rule', pick ->> 'rule',
    'lastPrice', l.price, 'lastDay', l.day, 'lastWasLate', coalesce(l.notes ~* '(catch-up|reset)', false));
end;
$$;
revoke all on function public.staff_estimate(uuid, uuid, date, integer, integer) from public, anon;
grant execute on function public.staff_estimate(uuid, uuid, date, integer, integer) to authenticated;

-- Staff booking with the price shown on the screen (so "last price" and a waived surcharge are what gets saved).
create or replace function public.staff_book(p_pet uuid, p_service uuid, p_starts timestamptz, p_level integer,
  p_late integer, p_staff uuid, p_notes text, p_price numeric, p_anyway boolean default false)
returns uuid language plpgsql security definer set search_path = '' as $$
declare appt uuid;
begin
  if not private.is_staff() then raise exception 'Only staff can book appointments.' using errcode = '42501'; end if;
  if p_price < 0 or p_price > 5000 then raise exception 'Check the price.'; end if;
  if p_anyway then
    appt := public.book_appointment_anyway(p_pet, p_service, p_starts, p_level, p_late, p_staff, p_notes);
  else
    appt := public.book_appointment(p_pet, p_service, p_starts, p_level, p_late, p_staff, p_notes);
  end if;
  if p_price is not null then
    perform set_config('crzy.price_reason', 'Price set when booking', true);
    update public.appointment_items set quoted_price = p_price
     where appointment_id = appt and quoted_price is distinct from p_price;
    perform set_config('crzy.price_reason', '', true);
  end if;
  return appt;
end;
$$;
revoke all on function public.staff_book(uuid, uuid, timestamptz, integer, integer, uuid, text, numeric, boolean) from public, anon;
grant execute on function public.staff_book(uuid, uuid, timestamptz, integer, integer, uuid, text, numeric, boolean) to authenticated;

-- ---------- 4. Late two visits in a row: a card, nothing else ----------
create or replace function private.late_twice_card()
returns trigger language plpgsql security definer set search_path = '' as $$
declare r record; d date[]; lim integer; day date := private.local_date(new.starts_at);
begin
  if new.status <> 'done' or old.status = 'done' or new.starts_at < now() - interval '7 days' then return null; end if;
  for r in select i.pet_id, p.name, p.client_id, bool_or(private.is_groom_line(i.service_id, i.description)) groom
             from public.appointment_items i join public.pets p on p.id = i.pet_id
             left join public.services s on s.id = i.service_id
            where i.appointment_id = new.id
              and (private.is_groom_line(i.service_id, i.description) or s.program_family is not null or s.category = 'nails'
                   or private.visit_family(i.service_id, i.description) is not null)
            group by 1, 2, 3 loop
    lim := case when r.groom then 49 else 31 end;
    select array_agg(x.d order by x.d desc) into d from (
      select distinct private.local_date(a.starts_at) d
        from public.appointments a join public.appointment_items i on i.appointment_id = a.id
        left join public.services s on s.id = i.service_id
       where i.pet_id = r.pet_id and a.status = 'done' and private.local_date(a.starts_at) <= day
         and case when r.groom then private.is_groom_line(i.service_id, i.description)
                  else coalesce(s.program_family is not null or s.category = 'nails', false)
                       or private.visit_family(i.service_id, i.description) is not null end
       order by 1 desc limit 3) x;
    if cardinality(d) = 3 and d[1] - d[2] > lim and d[2] - d[3] > lim
       and not exists (select 1 from public.requests where kind = 'other' and not done and details ->> 'lateTwice' = r.pet_id::text) then
      insert into public.requests (kind, client_id, status, details)
      values ('other', r.client_id, 'pending', jsonb_build_object('lateTwice', r.pet_id, 'pet', r.name,
        'summary', 'Late 2 visits in a row: ' || (d[2] - d[3]) || ' days, then ' || (d[1] - d[2]) || ' days',
        'notes', case when r.groom then 'Talk before the next full service and agree on a new plan.'
                      else 'Talk about the monthly program: longer gaps are the regular price.' end));
    end if;
  end loop;
  return null;
end;
$$;
drop trigger if exists appointments_late_twice on public.appointments;
create trigger appointments_late_twice after update of status on public.appointments
  for each row execute function private.late_twice_card();

-- ---------- 5. Shauntra can do everything ----------
-- Request reminders go by staff.receives_requests (Ellice); that limits nothing.
update public.staff set can_track_others = true where active;

-- ---------- 6. "Helped": undo and remove ----------
create or replace function public.staff_help(p_appointment uuid, p_on boolean, p_staff uuid default null)
returns void language plpgsql security definer set search_path = '' as $$
declare who uuid := coalesce(p_staff, (select auth.uid()));
begin
  if not private.may_track(who) then raise exception 'You can only record your own help.' using errcode = '42501'; end if;
  if not exists (select 1 from public.appointments where id = p_appointment and status in ('booked', 'done')) then
    raise exception 'That visit isn''t on the calendar.';
  end if;
  if exists (select 1 from public.appointment_staff where appointment_id = p_appointment and staff_id = who) then
    raise exception 'This is already your visit: use Here and Ready.';
  end if;
  if p_on then
    insert into public.visit_help (appointment_id, staff_id, recorded_by) values (p_appointment, who, (select auth.uid()))
    on conflict (appointment_id, staff_id) where ended_at is null do nothing;
  else
    -- Stopped within a minute = a tap by mistake: nothing is saved.
    delete from public.visit_help where appointment_id = p_appointment and staff_id = who and ended_at is null
       and started_at > now() - interval '1 minute';
    update public.visit_help set ended_at = greatest(now(), started_at + interval '1 minute')
     where appointment_id = p_appointment and staff_id = who and ended_at is null;
  end if;
end;
$$;

create or replace function public.staff_help_remove(p_appointment uuid, p_staff uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'Only staff.' using errcode = '42501'; end if;
  delete from public.visit_help where appointment_id = p_appointment and staff_id = p_staff;
end;
$$;
revoke all on function public.staff_help_remove(uuid, uuid) from public, anon;
grant execute on function public.staff_help_remove(uuid, uuid) to authenticated;
