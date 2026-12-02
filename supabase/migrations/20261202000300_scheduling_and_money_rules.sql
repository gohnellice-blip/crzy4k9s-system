-- =====================================================================
-- RULES · scheduling, cancellations and checkout
--
-- Plain English:
-- 1. NO DOUBLE BOOKINGS. A groomer can't have two booked appointments
--    at the same time. Nail-day double-booking is still possible: an
--    appointment marked "allow overlap" doesn't block the time.
--    Cancelled appointments and unconfirmed requests free the time.
-- 2. BOOKING YEAR. Every date belongs to a March-to-February booking
--    year (March 2026 to February 2027 is "2026-27").
-- 3. DAY LIMITS are stored on each staff member (maximum minutes a day,
--    maximum cats a day) for the booking screens to respect.
-- 4. CANCELLING follows the policy: 48+ hours' notice is free, 24 to 48
--    hours is 50%, under 24 hours is 100%. The client sees the amount
--    first and must confirm it. The appointment is cancelled right away,
--    the time is freed, and any fee is RECORDED as a balance, never
--    charged. Staff can waive it later.
-- 5. NO-SHOWS record a 100% fee the same way.
-- 6. CHECKOUT marks the appointment done and records each payment
--    (cash, debit, credit, e-transfer). The TD terminal still takes
--    the money.
-- 7. A staff list of finished appointments that haven't been closed.
-- =====================================================================

create extension if not exists btree_gist with schema extensions;


-- ---------------------------------------------------------------------
-- 1. No double bookings
-- ---------------------------------------------------------------------
alter table public.appointments
  add column allow_overlap boolean not null default false;

comment on column public.appointments.allow_overlap is
  'Nail-day double-booking: when true, this appointment does not block the groomer''s time.';

alter table public.appointment_staff
  add column slot tstzrange,
  add column blocks_time boolean not null default true;

-- Copies the appointment's time and status onto each groomer line.
create or replace function private.sync_staff_slot()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  a record;
begin
  select starts_at, ends_at, status, allow_overlap
    into a
    from public.appointments
   where id = new.appointment_id;
  new.slot := tstzrange(a.starts_at, a.ends_at, '[)');
  new.blocks_time := a.status in ('booked', 'done') and not a.allow_overlap;
  return new;
end;
$$;

create trigger appointment_staff_sync_slot
  before insert or update on public.appointment_staff
  for each row execute function private.sync_staff_slot();

-- When an appointment moves, changes length, or is cancelled, refresh its groomer lines.
create or replace function private.refresh_staff_slots()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.appointment_staff
     set staff_id = staff_id          -- no real change: just re-runs sync_staff_slot
   where appointment_id = new.id;
  return null;
end;
$$;

create trigger appointments_refresh_staff_slots
  after update of starts_at, ends_at, status, allow_overlap on public.appointments
  for each row execute function private.refresh_staff_slots();

alter table public.appointment_staff
  add constraint no_double_booking
  exclude using gist (staff_id with =, slot with &&) where (blocks_time);


-- ---------------------------------------------------------------------
-- 2. Booking year (March to February, Toronto time)
-- ---------------------------------------------------------------------
create or replace function public.booking_year(at_time timestamptz)
returns integer
language sql
stable
set search_path = ''
as $$
  select case
    when extract(month from at_time at time zone 'America/Toronto') >= 3
      then extract(year from at_time at time zone 'America/Toronto')::integer
    else extract(year from at_time at time zone 'America/Toronto')::integer - 1
  end;
$$;

create or replace function public.booking_year_label(at_time timestamptz)
returns text
language sql
stable
set search_path = ''
as $$
  select public.booking_year(at_time)::text || '-' ||
         lpad(((public.booking_year(at_time) + 1) % 100)::text, 2, '0');
$$;


-- ---------------------------------------------------------------------
-- 3. Day limits
-- ---------------------------------------------------------------------
alter table public.staff
  add column max_daily_minutes integer check (max_daily_minutes is null or max_daily_minutes > 0),
  add column max_cats_per_day integer check (max_cats_per_day is null or max_cats_per_day > 0);

comment on column public.staff.max_daily_minutes is 'Longest working day the calendar will book, e.g. 480 for 8 hours.';
comment on column public.staff.max_cats_per_day is 'Most cats the calendar will book in one day, e.g. 5.';


-- ---------------------------------------------------------------------
-- 4 and 5. Cancellation fees
-- ---------------------------------------------------------------------

-- Total of an appointment: final prices where set, otherwise quoted prices.
create or replace function private.appointment_total(p_appointment uuid)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(coalesce(i.final_price, i.quoted_price, 0)), 0)::numeric(8, 2)
    from public.appointment_items i
   where i.appointment_id = p_appointment;
$$;

-- May the person logged in act on this appointment? (staff, or the client it belongs to)
create or replace function private.can_act_on(p_appointment uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.is_staff()
      or exists (
        select 1 from public.appointments a
         where a.id = p_appointment
           and a.client_id = private.my_client_id());
$$;

-- What cancelling would cost right now. Shown to the client before they confirm.
create or replace function public.cancellation_preview(p_appointment uuid)
returns table (hours_notice numeric, fee_percent integer, fee_amount numeric, appointment_total numeric)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  a public.appointments;
  hrs numeric;
  pct integer;
  total numeric;
begin
  if not private.can_act_on(p_appointment) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  select * into a from public.appointments where id = p_appointment;
  if a.status <> 'booked' then
    raise exception 'not_cancellable' using hint = 'Only booked appointments can be cancelled.';
  end if;
  hrs := round(extract(epoch from (a.starts_at - now())) / 3600.0, 1);
  pct := case when hrs >= 48 then 0 when hrs >= 24 then 50 else 100 end;
  total := private.appointment_total(p_appointment);
  return query select hrs, pct, round(total * pct / 100.0, 2), total;
end;
$$;

-- Cancel. p_confirmed_fee must equal the fee the client was shown, so nobody
-- is ever charged an amount they didn't see (if time has passed and the fee
-- went up, they're asked again).
create or replace function public.cancel_appointment(
  p_appointment uuid,
  p_confirmed_fee numeric,
  p_reason text default null
)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  a public.appointments;
  p record;
begin
  select * into p from public.cancellation_preview(p_appointment);
  if p.fee_amount <> p_confirmed_fee then
    raise exception 'fee_changed' using hint = 'The cancellation fee has changed. Show the new amount and ask again.';
  end if;

  update public.appointments
     set status = 'cancelled',
         cancelled_at = now(),
         cancel_reason = left(p_reason, 500)
   where id = p_appointment
   returning * into a;

  if p.fee_amount > 0 then
    insert into public.balances (client_id, appointment_id, kind, amount, reason, created_by)
    values (a.client_id, a.id, 'cancellation_fee', p.fee_amount,
            p.fee_percent || '% fee: cancelled with ' || p.hours_notice || ' hours notice',
            (select auth.uid()));
  end if;

  -- A record for Ellice's request list, already done.
  insert into public.requests (kind, client_id, appointment_id, status, details, handled_at)
  values ('cancel', a.client_id, a.id, 'done',
          jsonb_build_object('hours_notice', p.hours_notice, 'fee_percent', p.fee_percent,
                             'fee_amount', p.fee_amount, 'by_staff', private.is_staff()),
          now());

  return p.fee_amount;
end;
$$;

-- No-show: staff only. Records a 100% fee.
create or replace function public.mark_no_show(p_appointment uuid)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  a public.appointments;
  total numeric;
begin
  if not private.is_staff() then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  update public.appointments
     set status = 'no_show'
   where id = p_appointment and status = 'booked'
   returning * into a;
  if a.id is null then
    raise exception 'not_booked' using hint = 'Only booked appointments can be marked as a no-show.';
  end if;
  total := private.appointment_total(p_appointment);
  if total > 0 then
    insert into public.balances (client_id, appointment_id, kind, amount, reason, created_by)
    values (a.client_id, a.id, 'no_show_fee', total, '100% fee: no-show', (select auth.uid()));
  end if;
  return total;
end;
$$;


-- ---------------------------------------------------------------------
-- 6. Checkout
-- p_payments: a list like [{"amount": 109.99, "method": "debit"}, {"amount": 20, "method": "cash"}]
-- ---------------------------------------------------------------------
create or replace function public.close_appointment(p_appointment uuid, p_payments jsonb)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  a public.appointments;
  pay jsonb;
  paid numeric := 0;
begin
  if not private.is_staff() then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if jsonb_typeof(p_payments) <> 'array' then
    raise exception 'payments_must_be_a_list';
  end if;

  update public.appointments
     set status = 'done'
   where id = p_appointment and status in ('booked', 'done')
   returning * into a;
  if a.id is null then
    raise exception 'not_closable' using hint = 'Only booked appointments can be closed.';
  end if;

  for pay in select * from jsonb_array_elements(p_payments) loop
    insert into public.payments (appointment_id, client_id, amount, method, taken_by, note)
    values (a.id, a.client_id, (pay ->> 'amount')::numeric, pay ->> 'method',
            (select auth.uid()), pay ->> 'note');
    paid := paid + (pay ->> 'amount')::numeric;
  end loop;
  return paid;
end;
$$;


-- ---------------------------------------------------------------------
-- 7. Finished but not closed (for the morning list)
-- ---------------------------------------------------------------------
create view public.unclosed_appointments
with (security_invoker = true)
as
  select a.id, a.client_id, a.starts_at, a.ends_at
    from public.appointments a
   where a.status = 'booked'
     and a.ends_at < now();


-- ---------------------------------------------------------------------
-- Who may run these
-- ---------------------------------------------------------------------
revoke all on function public.cancellation_preview(uuid) from public, anon;
revoke all on function public.cancel_appointment(uuid, numeric, text) from public, anon;
revoke all on function public.mark_no_show(uuid) from public, anon;
revoke all on function public.close_appointment(uuid, jsonb) from public, anon;
grant execute on function public.cancellation_preview(uuid) to authenticated;
grant execute on function public.cancel_appointment(uuid, numeric, text) to authenticated;
grant execute on function public.mark_no_show(uuid) to authenticated;
grant execute on function public.close_appointment(uuid, jsonb) to authenticated;

revoke all on function private.appointment_total(uuid) from public;
revoke all on function private.can_act_on(uuid) from public;
revoke all on function private.sync_staff_slot() from public;
revoke all on function private.refresh_staff_slots() from public;
grant execute on function private.appointment_total(uuid) to authenticated;
grant execute on function private.can_act_on(uuid) to authenticated;

revoke all on public.unclosed_appointments from anon;
