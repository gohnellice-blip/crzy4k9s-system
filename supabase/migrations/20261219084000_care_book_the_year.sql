-- Care Within Reach: "Book the year" for Monthly pets (Ellice, Dec 19: "if they commit to monthly it should be
-- pre booked like everyone else"; she picked "Build it" on the card).
--
-- Plain English:
--   * On a Monthly Care Within Reach pet, staff pick the groomer, the visit (nails, eyes and ears) and the first
--     day and time. The system proposes a visit every 4 weeks to the end of the business year (end of February,
--     the same year end as the annual schedule builder). If the groomer is off or already booked then, the visit
--     moves to the closest free time (30 or 60 minutes either side, then up to 3 days either side).
--   * Staff see the list first, then book it. Each visit is marked as a monthly program visit, so Cash out puts
--     in the $10. The visit keeps the service's full price, as every goodwill visit does.
--   * No booking texts go out for these (staff bookings never text). The usual 3-day reminder still goes.
--   * It does NOT use the annual schedule builder: a schedule there would make the pet look like a paid-schedule
--     client and change VIP and program prices.
--   * When a place ends (two misses, or staff end or decline it), the pet's later monthly visits are cancelled
--     quietly (no text, never counted as a miss) and a to-do asks staff to phone the family.
-- Nothing here changes a price, a fee, a text or a setting. Safe to run twice.

-- One visit's time: the wanted time if that groomer is free, otherwise the closest free time (30 or 60 minutes
-- either side, then the same times up to 3 days either side). Staff picked the day and time, so the day-shape rules
-- for short visits are theirs to pass, as with "Book anyway" (same as a booked offer). Time off, Sundays, the
-- groomer's own hours and two visits at once are still respected.
create or replace function private.care_year_slot(p_staff uuid, p_want timestamptz, p_minutes int)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare st public.staff; base timestamp := p_want at time zone 'America/Toronto'; dd int; sh int; lt timestamp; t timestamptz;
        e timestamptz; today date := (now() at time zone 'America/Toronto')::date;
begin
  select * into st from public.staff where id = p_staff;
  foreach dd in array array[0, 1, -1, 2, -2, 3, -3] loop
    foreach sh in array array[0, 30, -30, 60, -60] loop
      lt := base + make_interval(days => dd, mins => sh);
      continue when lt::date <= today or extract(dow from lt) = 0;
      continue when lt::time < coalesce(st.earliest_start, time '09:00')
                 or (lt + make_interval(mins => p_minutes))::time > coalesce(st.latest_end, time '20:00');
      t := lt at time zone 'America/Toronto';
      e := t + make_interval(mins => p_minutes);
      continue when exists (select 1 from public.time_off o where o.staff_id = p_staff and o.starts_at < e and o.ends_at > t);
      continue when exists (select 1 from public.appointments b join public.appointment_staff x on x.appointment_id = b.id
                             where x.staff_id = p_staff and b.status = 'booked' and b.starts_at < e and b.ends_at > t);
      return jsonb_build_object('start', t, 'how', case when dd = 0 and sh = 0 then 'same' when dd = 0 then 'time' else 'near' end);
    end loop;
  end loop;
  return jsonb_build_object('start', null, 'how', 'none');
end;
$$;
revoke all on function private.care_year_slot(uuid, timestamptz, int) from public, anon, authenticated;

-- The visits the year would hold. Returns [{want, start, how}] (start null = no free time near it: book by hand).
create or replace function private.care_year_plan(p_member uuid, p_staff uuid, p_service uuid, p_first timestamptz)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.care_members; last_day date; want timestamptz; slot jsonb; res jsonb := '[]'::jsonb; n int := 0; mins int;
begin
  select * into m from public.care_members where id = p_member;
  select planned_minutes into mins from public.services where id = p_service;
  if m.id is null or mins is null then return res; end if;
  last_day := private.plan_year_end(private.local_date(p_first));
  want := p_first;
  while private.local_date(want) <= last_day and n < 20 loop
    slot := private.care_year_slot(p_staff, want, mins);
    res := res || jsonb_build_array(jsonb_build_object('want', want, 'start', slot -> 'start', 'how', slot ->> 'how'));
    -- Every 4 weeks on the Toronto clock, so 10:00 AM stays 10:00 AM across clock changes.
    want := ((want at time zone 'America/Toronto') + interval '28 days') at time zone 'America/Toronto';
    n := n + 1;
  end loop;
  return res;
end;
$$;
revoke all on function private.care_year_plan(uuid, uuid, uuid, timestamptz) from public, anon, authenticated;

-- The checks both the preview and the booking make. Limits are warnings staff can pass (p_override).
create or replace function private.care_year_check(p_member uuid, p_staff uuid, p_service uuid, p_first timestamptz, p_override boolean)
returns public.care_members language plpgsql stable security definer set search_path = '' as $$
declare m public.care_members; svc public.services; pet public.pets; n int;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into m from public.care_members where id = p_member;
  if m.id is null then raise exception 'care_member' using hint = 'That pet isn''t in the program.'; end if;
  if m.status <> 'ongoing' then raise exception 'care_not_monthly' using hint = 'Move the pet to Monthly Care Within Reach first.'; end if;
  select * into pet from public.pets where id = m.pet_id and status = 'active';
  if pet.id is null then raise exception 'care_pet' using hint = 'This pet is no longer active.'; end if;
  select * into svc from public.services where id = p_service and active;
  if svc.id is null or (svc.species <> 'any' and svc.species <> pet.species) then
    raise exception 'care_service' using hint = 'Pick the visit to book for this pet.';
  end if;
  if p_staff is null or not exists (select 1 from public.staff where id = p_staff and active) then
    raise exception 'care_staff' using hint = 'Pick the groomer.';
  end if;
  if p_first is null or p_first <= now() then raise exception 'care_first' using hint = 'Pick the first visit''s day and time, after today.'; end if;
  if not p_override then
    if not private.care_groomer_takes(p_staff, m.pet_id) then
      raise exception 'care_cat_groomer' using hint = 'This groomer doesn''t do full grooms for this kind of pet (cats in the program are Shauntra''s).';
    end if;
    select count(*) into n from public.care_visits v join public.appointments a on a.id = v.appointment_id
     where v.member_id = m.id and a.status = 'booked' and a.starts_at > now();
    if n > 0 then
      raise exception 'care_year_booked' using hint = 'This pet already has ' || n || ' program visit' || case when n = 1 then '' else 's' end || ' booked ahead.';
    end if;
  end if;
  return m;
end;
$$;
revoke all on function private.care_year_check(uuid, uuid, uuid, timestamptz, boolean) from public, anon, authenticated;

create or replace function public.staff_care_year_preview(p_member uuid, p_staff uuid, p_service uuid, p_first timestamptz, p_override boolean default false)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.care_members;
begin
  m := private.care_year_check(p_member, p_staff, p_service, p_first, p_override);
  return jsonb_build_object('visits', private.care_year_plan(m.id, p_staff, p_service, p_first),
                            'year_end', private.plan_year_end(private.local_date(p_first)));
end;
$$;
revoke all on function public.staff_care_year_preview(uuid, uuid, uuid, timestamptz, boolean) from public, anon;
grant execute on function public.staff_care_year_preview(uuid, uuid, uuid, timestamptz, boolean) to authenticated;

create or replace function public.staff_care_year_book(p_member uuid, p_staff uuid, p_service uuid, p_first timestamptz, p_override boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare m public.care_members; svc public.services; v jsonb; t timestamptz; appt uuid; booked int := 0;
        skipped jsonb := '[]'::jsonb; price numeric;
begin
  m := private.care_year_check(p_member, p_staff, p_service, p_first, p_override);
  select * into svc from public.services where id = p_service;
  price := public.quote_price(svc.id, 0, 0);
  for v in select x from jsonb_array_elements(private.care_year_plan(m.id, p_staff, p_service, p_first)) x loop
    t := nullif(v ->> 'start', '')::timestamptz;
    if t is null then skipped := skipped || jsonb_build_array(v -> 'want'); continue; end if;
    insert into public.appointments (client_id, starts_at, ends_at, status, source, notes)
    values (m.client_id, t, t + make_interval(mins => svc.planned_minutes), 'booked', 'staff', 'Monthly Care Within Reach (booked for the year)')
    returning id into appt;
    insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, planned_minutes)
    values (appt, m.pet_id, svc.id, svc.name, price, svc.planned_minutes);
    insert into public.appointment_staff (appointment_id, staff_id) values (appt, p_staff);
    insert into public.care_visits (appointment_id, member_id, kind, staff_id, created_by)
    values (appt, m.id, 'maintenance', p_staff, (select auth.uid()));
    booked := booked + 1;
  end loop;
  if m.staff_id is distinct from p_staff then
    update public.care_members set staff_id = p_staff, updated_at = now() where id = m.id;
  end if;
  return jsonb_build_object('booked', booked, 'skipped', skipped);
end;
$$;
revoke all on function public.staff_care_year_book(uuid, uuid, uuid, timestamptz, boolean) from public, anon;
grant execute on function public.staff_care_year_book(uuid, uuid, uuid, timestamptz, boolean) to authenticated;

-- A place that ends: later monthly (nails, eyes and ears) visits are cancelled quietly, never counted as a miss, and staff get a to-do.
create or replace function private.care_on_end()
returns trigger language plpgsql security definer set search_path = '' as $$
declare old_nt text := coalesce(current_setting('app.no_texts', true), ''); n int := 0; r record; pet_name text; who text;
begin
  if new.status not in ('ended', 'declined') or old.status in ('ended', 'declined') then return new; end if;
  perform set_config('app.no_texts', 'on', true);
  for r in select a.id from public.care_visits v join public.appointments a on a.id = v.appointment_id
            where v.member_id = new.id and v.kind = 'maintenance' and a.status = 'booked' and a.starts_at > now()
            for update of a loop
    update public.care_visits set miss_counted = true where appointment_id = r.id;
    update public.appointments set status = 'cancelled', cancelled_at = now(),
           cancel_reason = 'Care Within Reach place ended' where id = r.id;
    update public.messages set status = 'cancelled', error = 'Care Within Reach place ended'
     where appointment_id = r.id and status = 'queued';
    n := n + 1;
  end loop;
  perform set_config('app.no_texts', old_nt, true);
  if n > 0 then
    select p.name, btrim(c.first_name || ' ' || coalesce(c.last_name, '')) into pet_name, who
      from public.pets p join public.clients c on c.id = p.client_id where p.id = new.pet_id;
    insert into public.tasks (title, every_days, priority, notes, active)
    values (left('Phone ' || who || ' about ' || pet_name || '''s Care Within Reach place ending', 200), null, 'high',
            left(n || ' booked program visit' || case when n = 1 then ' was' else 's were' end
                 || ' cancelled without a text. Reason: ' || coalesce(new.ended_reason, 'ended'), 500), true);
  end if;
  return new;
end;
$$;
revoke all on function private.care_on_end() from public, anon, authenticated;
drop trigger if exists care_members_on_end on public.care_members;
create trigger care_members_on_end after update of status on public.care_members
  for each row execute function private.care_on_end();
