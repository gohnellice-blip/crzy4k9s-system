-- =====================================================================
-- Real visit times from steps you already take (Ellice, Dec 10)  -- paste-in 90
--
-- Plain English:
--   * 🔔 Here: tap when the client walks in (doorbell). Records the arrival
--     time (so lateness is a number) and starts the visit clock. Chatting at
--     the door counts: for booking, door-to-ready is what matters.
--   * 🐾 Ready: tap when the pet is ready (it offers to text the owner).
--     Records the ready time = the end of the groomer's work.
--   * Picked up: recorded by itself when a visit is cashed out on the day
--     (cash, card, or "E-transfer" for clients who pay from home).
--   * 🤝 Helped: either of you can tap it on the OTHER groomer's visit (e.g.
--     Ellice doing nails for Shauntra's dog, or Shauntra helping Ellice).
--     Tap again to stop. Helping never blocks anyone's booking times.
--   * Forgot a tap? "⏱ Check times" on the visit (or the day) shows the
--     booked times filled in: fix or confirm in one go.
--   * Same rule as before: each groomer records their own visits; Ellice can
--     also record Shauntra's (staff.can_track_others).
-- =====================================================================

alter table public.appointments
  add column if not exists arrived_at   timestamptz,
  add column if not exists ready_at     timestamptz,
  add column if not exists picked_up_at timestamptz;

-- Helping on someone else's visit. Separate from appointment_staff on purpose,
-- so a helper never counts as the visit's groomer or blocks booking times.
create table if not exists public.visit_help (
  id             uuid primary key default gen_random_uuid(),
  appointment_id uuid not null references public.appointments (id) on delete cascade,
  staff_id       uuid not null references public.staff (id) on delete restrict,
  started_at     timestamptz not null default now(),
  ended_at       timestamptz,
  recorded_by    uuid references public.staff (id) on delete set null,
  created_at     timestamptz not null default now(),
  check (ended_at is null or ended_at > started_at)
);
create index if not exists visit_help_appointment_idx on public.visit_help (appointment_id);
create unique index if not exists visit_help_one_open on public.visit_help (appointment_id, staff_id) where ended_at is null;
alter table public.visit_help enable row level security;
drop policy if exists "staff: full access" on public.visit_help;
create policy "staff: full access" on public.visit_help for all to authenticated
  using ((select private.is_staff())) with check ((select private.is_staff()));
revoke all on public.visit_help from anon;
grant select, insert, update, delete on public.visit_help to authenticated;

-- May the signed-in staff member record times for this staff member?
create or replace function private.may_track(p_staff uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select private.is_staff()
     and (p_staff = (select auth.uid())
          or exists (select 1 from public.staff s where s.id = (select auth.uid()) and s.active and s.can_track_others))
$$;
revoke all on function private.may_track(uuid) from public;

-- One step on a visit: here, ready, picked_up, or undo_here / undo_ready / undo_picked_up.
create or replace function public.staff_visit_step(p_appointment uuid, p_step text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.appointments; t timestamptz := now();
begin
  if not private.is_staff() then raise exception 'Only staff can record visit times.' using errcode = '42501'; end if;
  select * into a from public.appointments where id = p_appointment;
  if a.id is null then raise exception 'That appointment no longer exists.'; end if;
  if a.status not in ('booked', 'done') then raise exception 'This visit was cancelled.'; end if;
  if not exists (select 1 from public.appointment_staff s where s.appointment_id = a.id and private.may_track(s.staff_id)) then
    raise exception 'You can only record times on your own visits.';
  end if;

  if p_step = 'here' then
    update public.appointments set arrived_at = coalesce(arrived_at, t) where id = a.id;
    update public.appointment_staff s set actual_start = coalesce(s.actual_start, t)
     where s.appointment_id = a.id and private.may_track(s.staff_id) and s.actual_end is null;
  elsif p_step = 'ready' then
    update public.appointments set ready_at = coalesce(ready_at, t) where id = a.id;
    update public.appointment_staff s set actual_end = t
     where s.appointment_id = a.id and private.may_track(s.staff_id)
       and s.actual_start is not null and s.actual_end is null and s.actual_start < t;
  elsif p_step = 'picked_up' then
    update public.appointments set picked_up_at = coalesce(picked_up_at, t) where id = a.id;
  elsif p_step = 'undo_here' then
    update public.appointments set arrived_at = null, ready_at = null, picked_up_at = null where id = a.id;
    update public.appointment_staff s set actual_start = null, actual_end = null
     where s.appointment_id = a.id and private.may_track(s.staff_id);
  elsif p_step = 'undo_ready' then
    update public.appointments set ready_at = null, picked_up_at = null where id = a.id;
    update public.appointment_staff s set actual_end = null
     where s.appointment_id = a.id and private.may_track(s.staff_id);
  elsif p_step = 'undo_picked_up' then
    update public.appointments set picked_up_at = null where id = a.id;
  else
    raise exception 'Unknown step: %', p_step;
  end if;

  select * into a from public.appointments where id = p_appointment;
  return jsonb_build_object('arrived_at', a.arrived_at, 'ready_at', a.ready_at, 'picked_up_at', a.picked_up_at);
end;
$$;
revoke all on function public.staff_visit_step(uuid, text) from public;
grant execute on function public.staff_visit_step(uuid, text) to authenticated;

-- Fix or confirm the times afterwards (forgot to tap). Nulls leave a time empty.
create or replace function public.staff_fix_visit_times(p_appointment uuid, p_arrived timestamptz, p_ready timestamptz, p_picked_up timestamptz)
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments;
begin
  if not private.is_staff() then raise exception 'Only staff can record visit times.' using errcode = '42501'; end if;
  select * into a from public.appointments where id = p_appointment;
  if a.id is null then raise exception 'That appointment no longer exists.'; end if;
  if not exists (select 1 from public.appointment_staff s where s.appointment_id = a.id and private.may_track(s.staff_id)) then
    raise exception 'You can only record times on your own visits.';
  end if;
  if p_arrived is not null and p_ready is not null and p_ready <= p_arrived then raise exception 'Ready has to be after Here.'; end if;
  if p_ready is not null and p_picked_up is not null and p_picked_up < p_ready then raise exception 'Picked up can''t be before Ready.'; end if;
  update public.appointments set arrived_at = p_arrived, ready_at = p_ready, picked_up_at = p_picked_up where id = a.id;
  update public.appointment_staff s set actual_start = p_arrived, actual_end = case when p_arrived is null then null else p_ready end
   where s.appointment_id = a.id and private.may_track(s.staff_id);
end;
$$;
revoke all on function public.staff_fix_visit_times(uuid, timestamptz, timestamptz, timestamptz) from public;
grant execute on function public.staff_fix_visit_times(uuid, timestamptz, timestamptz, timestamptz) to authenticated;

-- 🤝 Helped: start (p_on = true) or stop (false) a helper clock on someone else's visit.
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
    update public.visit_help set ended_at = greatest(now(), started_at + interval '1 minute')
     where appointment_id = p_appointment and staff_id = who and ended_at is null;
  end if;
end;
$$;
revoke all on function public.staff_help(uuid, boolean, uuid) from public;
grant execute on function public.staff_help(uuid, boolean, uuid) to authenticated;

-- Picked up: recorded when staff cash out a visit on the visit's own day, after Ready.
-- (Interac emails arriving later are not staff taps, so they never set it.)
create or replace function private.picked_up_on_cash_out()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.appointment_id is not null and (select auth.uid()) is not null then
    update public.appointments a set picked_up_at = greatest(new.taken_at, a.ready_at)
     where a.id = new.appointment_id and a.picked_up_at is null and a.ready_at is not null
       and (a.ready_at at time zone 'America/Toronto')::date = (new.taken_at at time zone 'America/Toronto')::date;
  end if;
  return new;
end;
$$;
revoke all on function private.picked_up_on_cash_out() from public;
drop trigger if exists payments_picked_up on public.payments;
create trigger payments_picked_up after insert on public.payments
  for each row execute function private.picked_up_on_cash_out();
