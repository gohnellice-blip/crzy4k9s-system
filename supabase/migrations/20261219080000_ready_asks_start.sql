-- =====================================================================
-- Ready asks when you started (Ellice, Dec 19: Option C)
--
-- Plain English:
--   * No more 🔔 Here tap at the door. The doorbell isn't when grooming
--     starts (two clients at once, finishing another pet, a cleanup break).
--   * 🐾 Ready now asks one question: roughly when did you start?
--     On time (booked time), 15 or 30 min late, or pick a time, plus an
--     optional reason. That saves the start and the ready time together.
--   * Rabies: the stop moves from Here to Ready. A pet that isn't verified
--     blocks Ready until it is verified or staff override it (with a reason).
--   * The start time stays easy to fix later in ⏱ Times, with a reason.
--   * Old 🔔 Here data and the 'here' step keep working; nothing is lost.
--   * Ready text, pickup time and the late pickup fee are unchanged: they
--     all hang off Ready.
-- =====================================================================

alter table public.appointments
  add column if not exists start_reason text check (start_reason is null or length(start_reason) <= 300);

-- Start cleared (Undo, or Times emptied) = its reason goes too.
create or replace function private.clear_start_reason()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.arrived_at is null then new.start_reason := null; end if;
  return new;
end;
$$;
revoke all on function private.clear_start_reason() from public;
drop trigger if exists appointments_clear_start_reason on public.appointments;
create trigger appointments_clear_start_reason before update of arrived_at on public.appointments
  for each row execute function private.clear_start_reason();

-- 🐾 Ready with the start time (null = the booked start) and an optional reason.
create or replace function public.staff_ready_start(p_appointment uuid, p_started timestamptz default null, p_reason text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.appointments; t timestamptz := now(); started timestamptz; stopped text;
        why text := left(nullif(btrim(coalesce(p_reason, '')), ''), 300);
begin
  if not private.is_staff() then raise exception 'Only staff can record visit times.' using errcode = '42501'; end if;
  select * into a from public.appointments where id = p_appointment;
  if a.id is null then raise exception 'That appointment no longer exists.'; end if;
  if a.status not in ('booked', 'done') then raise exception 'This visit was cancelled.'; end if;
  if not exists (select 1 from public.appointment_staff s where s.appointment_id = a.id and private.may_track(s.staff_id)) then
    raise exception 'You can only record times on your own visits.';
  end if;

  if a.arrived_at is null then
    -- Rabies first (same rule the 🔔 Here stop used): verified, or a staff override for this visit.
    select string_agg(distinct p.name, ', ') into stopped
      from public.appointment_items i join public.pets p on p.id = i.pet_id
     where i.appointment_id = a.id and p.species in ('dog', 'cat')
       and not private.rabies_can_groom(private.rabies_state(p.id, private.local_date(a.starts_at)))
       and not exists (select 1 from public.rabies_overrides o where o.appointment_id = a.id and o.pet_id = p.id and o.stage = 'here');
    if stopped is not null then
      raise exception 'RABIES: Verify rabies for % before grooming.', stopped using errcode = 'P0001';
    end if;

    started := coalesce(p_started, a.starts_at);
    if started >= t then raise exception 'The start time has to be before now. Pick when you started.'; end if;
    update public.appointments set arrived_at = started, start_reason = why where id = a.id;
    update public.appointment_staff s set actual_start = coalesce(s.actual_start, started)
     where s.appointment_id = a.id and private.may_track(s.staff_id) and s.actual_end is null;
  elsif why is not null then
    update public.appointments set start_reason = why where id = a.id;
  end if;

  update public.appointments set ready_at = coalesce(ready_at, t) where id = a.id;
  update public.appointment_staff s set actual_end = t
   where s.appointment_id = a.id and private.may_track(s.staff_id)
     and s.actual_start is not null and s.actual_end is null and s.actual_start < t;

  select * into a from public.appointments where id = p_appointment;
  return jsonb_build_object('arrived_at', a.arrived_at, 'ready_at', a.ready_at, 'start_reason', a.start_reason);
end;
$$;
revoke all on function public.staff_ready_start(uuid, timestamptz, text) from public, anon;
grant execute on function public.staff_ready_start(uuid, timestamptz, text) to authenticated;

-- ⏱ Times: same as before, plus the start reason (null = leave it; '' = clear it).
drop function if exists public.staff_fix_visit_times(uuid, timestamptz, timestamptz, timestamptz);
create or replace function public.staff_fix_visit_times(p_appointment uuid, p_arrived timestamptz, p_ready timestamptz, p_picked_up timestamptz, p_reason text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments;
begin
  if not private.is_staff() then raise exception 'Only staff can record visit times.' using errcode = '42501'; end if;
  select * into a from public.appointments where id = p_appointment;
  if a.id is null then raise exception 'That appointment no longer exists.'; end if;
  if not exists (select 1 from public.appointment_staff s where s.appointment_id = a.id and private.may_track(s.staff_id)) then
    raise exception 'You can only record times on your own visits.';
  end if;
  if p_arrived is not null and p_ready is not null and p_ready <= p_arrived then raise exception 'Ready has to be after the start.'; end if;
  if p_ready is not null and p_picked_up is not null and p_picked_up < p_ready then raise exception 'Picked up can''t be before Ready.'; end if;
  update public.appointments set arrived_at = p_arrived, ready_at = p_ready, picked_up_at = p_picked_up,
         start_reason = case when p_reason is null then start_reason else left(nullif(btrim(p_reason), ''), 300) end
   where id = a.id;
  update public.appointment_staff s set actual_start = p_arrived, actual_end = case when p_arrived is null then null else p_ready end
   where s.appointment_id = a.id and private.may_track(s.staff_id);
end;
$$;
revoke all on function public.staff_fix_visit_times(uuid, timestamptz, timestamptz, timestamptz, text) from public, anon;
grant execute on function public.staff_fix_visit_times(uuid, timestamptz, timestamptz, timestamptz, text) to authenticated;
