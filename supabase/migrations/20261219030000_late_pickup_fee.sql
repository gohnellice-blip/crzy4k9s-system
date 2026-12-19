-- Late pickup fee (Ellice, Dec 18 evening: "yes" to the plan, the fee and the exact wording below).
--
-- 1. Pickup time: when the client's "ready" text is sent, the visit gets a pickup time = one grace period after
--    the later of the send time and the booked end (finishing early never shortens it). No ready text sent = no
--    pickup time = never a fee by itself.
-- 2. A reminder text is queued for 15 minutes before the pickup time. Picking up, undoing Ready, cashing out or
--    cancelling the visit cancels it.
-- 3. At Cash out, staff confirm the pickup time. Past the pickup time, the late pickup fee is worked out here:
--    a fee per block (or part of one), capped per visit, plus HST. It goes on that day's bill, or staff choose
--    "No fee this time" with a reason (kept as a waived fee). Never a hard stop.
-- 4. Its own fee type (late_pickup_fee). It is not part of the per-visit cap on move/cancel/no-show fees
--    (fee_decision only counts cancellation_fee, late_fee and no_show_fee).
-- 5. New wording: the client's ready text, the pickup person's ready text, the reminder, and the
--    "Picking up" policy (policy version v3.6, so clients agree to the updated policies at their next sign-in;
--    the site sends "Picking up" with the others).
-- Amounts live in app_settings 'late_pickup' so they can change without code.

-- ---------- Settings ----------
insert into public.app_settings (key, value)
values ('late_pickup', '{"grace_minutes": 60, "block_minutes": 30, "block_fee": 20, "cap": 60, "reminder_before_minutes": 15}'::jsonb)
on conflict (key) do nothing;

create or replace function private.late_pickup_setting(p_name text) returns numeric
language sql stable security definer set search_path = '' as $$
  select coalesce((select (value ->> p_name)::numeric from public.app_settings where key = 'late_pickup'),
                  case p_name when 'grace_minutes' then 60 when 'block_minutes' then 30 when 'block_fee' then 20
                              when 'cap' then 60 when 'reminder_before_minutes' then 15 end)
$$;
revoke all on function private.late_pickup_setting(text) from public;

-- ---------- Fee type and pickup time ----------
alter table public.balances drop constraint if exists balances_kind_check;
alter table public.balances add constraint balances_kind_check
  check (kind in ('cancellation_fee', 'late_fee', 'no_show_fee', 'late_pickup_fee', 'credit', 'other'));

alter table public.appointments add column if not exists pickup_due_at timestamptz;
comment on column public.appointments.pickup_due_at is 'Late pickup: when the pet is due to be picked up (set when the ready text is sent).';

-- ---------- Wording (Ellice OK'd Dec 18 evening) ----------
update public.app_settings set value = value || jsonb_build_object(
  'ready', 'Hi {first}! {pets} is all done and ready to go home. Please pick up by {pickup_by} at 45 Grist Mill Rd, Unit 11, and ring the bell when you arrive. Total: {total} (incl. HST). e-Transfer to {pay_email}, or cash, credit or debit here (no Amex or Discover). - Crzy4k9s & Cats 2. Reply STOP to opt out.',
  'ready_pickup', 'Hi {name}! {pets} is all done and ready to go home. Please pick up by {pickup_by} at 45 Grist Mill Rd, Unit 11, and ring the bell when you arrive. - Crzy4k9s & Cats 2. Reply STOP to opt out.',
  'pickup_reminder', 'Hi {first}, a friendly reminder that {pets} is ready and waiting for you. Pickup is by {pickup_by}. After that, a late pickup fee of $20 + HST applies for each half hour or part of one. See you soon! - Crzy4k9s & Cats 2')
 where key = 'text_templates';

update public.app_settings set value = to_jsonb('Policies v3.6 - 2026-12-19'::text) where key = 'policy_version';

-- ---------- {pickup_by} in texts (text_fill as of 20261219011000, plus one line) ----------
CREATE OR REPLACE FUNCTION private.text_fill(p_template text, p_appt uuid, p_client uuid, p_message text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare earlier numeric := 0; s jsonb := private.texting(); body text; c public.clients; a public.appointments;
        pets text; groomer text; loc timestamp; hrs numeric; pct int; fee numeric; owing numeric; last_visit timestamptz;
        plan_end timestamptz; plan_count int;
begin
  body := (select value ->> p_template from public.app_settings where key = 'text_templates');
  if body is null then return null; end if;
  select * into c from public.clients where id = p_client;
  if p_appt is not null then
    select * into a from public.appointments where id = p_appt;
    select string_agg(distinct p.name, ' & ') into pets
      from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = p_appt;
    select string_agg(distinct st.display_name, ' & ') into groomer
      from public.appointment_staff x join public.staff st on st.id = x.staff_id where x.appointment_id = p_appt;
    loc := a.starts_at at time zone 'America/Toronto';
    body := replace(body, '{day}', trim(to_char(loc, 'FMDay, FMMonth FMDD')));
    body := replace(body, '{time}', lower(trim(to_char(loc, 'FMHH12:MI AM'))));
    -- Late pickup (Dec 19): the time the pet is due to be picked up. Before the ready text has gone out, the same
    -- rule worked out from now: one grace period after the later of now and the booked end.
    body := replace(body, '{pickup_by}', lower(trim(to_char(coalesce(a.pickup_due_at,
              greatest(now(), a.ends_at) + make_interval(mins => private.late_pickup_setting('grace_minutes')::int))
              at time zone 'America/Toronto', 'FMHH12:MI AM'))));
    body := replace(body, '{cutoff}', trim(to_char(loc - interval '48 hours', 'FMDay')) || ' at ' ||
                                      lower(trim(to_char(loc - interval '48 hours', 'FMHH12:MI AM'))));
    -- Late-cancellation fee line (follows the policy: 24-48 hrs 50%, under 24 hrs 100%; none when we closed)
    if p_template = 'cancelled' then
      hrs := private.notice_hours(a.starts_at, coalesce(nullif(current_setting('app.cancel_told_at', true), '')::timestamptz, private.cancel_told_at(p_appt)));
      pct := case when coalesce(a.cancel_reason, '') like 'Salon closed%' or coalesce(a.cancel_reason, '') = 'Online request declined' then 0
                  when hrs >= 48 then 0 when hrs >= 24 then 50 else 100 end;
      fee := private.fee_hst(round(private.visit_subtotal(p_appt) * pct / 100.0, 2));   -- + HST (101)
      -- VIP "life happens" pass used on this cancellation: no fee, and we say so.
      if exists (select 1 from public.balances b where b.appointment_id = p_appt and b.status = 'waived'
                  and b.reason like 'VIP life happens pass%') then
        fee := 0;
        body := replace(body, '{fee_line}', 'Your VIP "life happens" pass covers the late-cancellation fee this time. ');
      end if;
      -- Fees on one visit never total more than the visit: an earlier fee on it counts toward this one.
      select coalesce(sum(b.amount), 0) into earlier from public.balances b
       where b.appointment_id = p_appt and b.status <> 'waived' and b.kind in ('cancellation_fee', 'late_fee', 'no_show_fee');
      fee := greatest(0, fee - earlier);
      -- One-time courtesy on this cancellation: no fee, and we say so.
      if exists (select 1 from public.balances b where b.appointment_id = p_appt and b.status = 'waived'
                  and b.reason like 'One-time courtesy%') then
        fee := 0;
        body := replace(body, '{fee_line}', 'As a one-time courtesy, the late-cancellation fee is waived this time. ');
      end if;
      -- Staff chose "No fee this time" (Ellice, Dec 18): no fee, so no fee line.
      if exists (select 1 from public.balances b where b.appointment_id = p_appt and b.status = 'waived'
                  and b.reason like 'No fee this time%') then
        fee := 0;
      end if;
      body := replace(body, '{fee_line}', case when fee > 0 then
        'As agreed in our cancellation policy, a late-cancellation fee of ' || private.money_text(fee) ||
        case when earlier > 0 then '' else ' (' || pct || '% + HST)' end || ' applies and will be added to your next visit. ' else '' end);
    end if;
    body := replace(body, '{fee}', private.money_text(private.visit_subtotal(p_appt)));
    select coalesce(sum(amount), 0) into owing from public.balances where client_id = p_client and status = 'open'
       and appointment_id is distinct from p_appt;
    body := replace(body, '{total}', private.money_text(round(private.visit_subtotal(p_appt) * 1.13, 2) + owing));  -- fees already include their HST (101)
  end if;
  -- Weeks since the last finished visit
  select max(ap.starts_at) into last_visit from public.appointments ap where ap.client_id = p_client and ap.status = 'done';
  body := replace(body, '{weeks}', coalesce(floor(extract(epoch from now() - last_visit) / 604800)::int::text, 'a few'));
  if pets is null then
    select string_agg(p.name, ' & ' order by p.name) into pets from public.pets p
     where p.client_id = p_client and p.status = 'active' and p.merged_into is null;
  end if;
  -- Year plan: last booked visit and count
  if p_template = 'plan_saved' then
    select max(ap.starts_at), count(*) into plan_end, plan_count from public.appointments ap
     where ap.client_id = p_client and ap.status = 'booked' and ap.starts_at > now();
    body := replace(body, '{plan_end}', coalesce(trim(to_char(plan_end at time zone 'America/Toronto', 'FMMonth FMDD, YYYY')), 'next year'));
    body := replace(body, '{plan_count}', coalesce(plan_count, 0)::text);
  end if;
  body := replace(body, '{first}', coalesce(nullif(regexp_replace(coalesce(c.first_name, ''), '^TEST\s+', ''), ''), 'there'));
  body := replace(body, '{pets}', coalesce(pets, 'your pet'));
  body := replace(body, '{groomer}', coalesce(groomer, 'us'));
  body := replace(body, '{calls}', coalesce(s ->> 'calls', '(905) 960-2142'));
  body := replace(body, '{pay_email}', coalesce(s ->> 'pay_email', 'crzy4k9s@gmail.com'));
  body := replace(body, '{site}', coalesce(s ->> 'site', 'https://app.crzy4k9s.ca/'));
  body := replace(body, '{next_open}', private.next_open_words(now()));
  body := replace(body, '{link}', coalesce(s ->> 'site', '') || case when c.link_code is not null then '?c=' || c.link_code else '' end);
  body := replace(body, '{message}', case when nullif(btrim(coalesce(p_message, '')), '') is null then ''
                                          when p_template in ('earlier', 'closed') then btrim(p_message)
                                          else btrim(p_message) || ' ' end);
  return body;
end;
$function$;


-- ---------- The ready text sets the pickup time and queues the reminder ----------
create or replace function private.ready_text_sent() returns trigger
language plpgsql security definer set search_path = '' as $$
declare a public.appointments; due timestamptz;
begin
  if new.template is distinct from 'ready' or new.copy_of is not null or new.appointment_id is null
     or new.direction <> 'outgoing' or new.status not in ('sent', 'delivered')
     or old.status in ('sent', 'delivered') then return null; end if;
  select * into a from public.appointments where id = new.appointment_id for update;
  if a.id is null or a.pickup_due_at is not null or a.ready_at is null or a.picked_up_at is not null or a.status <> 'booked' then
    return null;
  end if;
  due := greatest(coalesce(new.sent_at, now()), a.ends_at) + make_interval(mins => private.late_pickup_setting('grace_minutes')::int);
  update public.appointments set pickup_due_at = due where id = a.id;
  perform private.queue_text('pickup_reminder', a.id, a.client_id,
                             due - make_interval(mins => private.late_pickup_setting('reminder_before_minutes')::int));
  return null;
end;
$$;
revoke all on function private.ready_text_sent() from public;
drop trigger if exists messages_ready_text_sent on public.messages;
create trigger messages_ready_text_sent after update of status on public.messages
  for each row execute function private.ready_text_sent();

-- Picked up, Ready undone, or the visit closed or cancelled: the pickup time clears (Ready undone) and the reminder stops.
create or replace function private.pickup_reminder_stop() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.ready_at is null then new.pickup_due_at := null; end if;
  if new.pickup_due_at is null or new.picked_up_at is not null or new.status <> 'booked' then
    update public.messages set status = 'cancelled', error = 'Not needed: picked up or visit closed'
     where appointment_id = new.id and template = 'pickup_reminder' and status = 'queued';
  end if;
  return new;
end;
$$;
revoke all on function private.pickup_reminder_stop() from public;
drop trigger if exists appointments_pickup_reminder_stop on public.appointments;
create trigger appointments_pickup_reminder_stop before update of ready_at, picked_up_at, status, pickup_due_at on public.appointments
  for each row execute function private.pickup_reminder_stop();

-- ---------- The fee ----------
-- How late, and the fee, for a pickup at p_picked_up. Whole minutes past the pickup time; each block or part of one.
create or replace function private.late_pickup_decision(p_appointment uuid, p_picked_up timestamptz default now())
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare a public.appointments; mins int; blk numeric := private.late_pickup_setting('block_minutes');
        per numeric := private.late_pickup_setting('block_fee'); cap numeric := private.late_pickup_setting('cap');
        blocks int; before_tax numeric; fee numeric; due_words text;
begin
  select * into a from public.appointments where id = p_appointment;
  if a.id is null then return null; end if;
  if a.pickup_due_at is null then
    return jsonb_build_object('late', false, 'due_at', null, 'why', 'No ready text was sent, so there is no pickup time.');
  end if;
  due_words := lower(trim(to_char(a.pickup_due_at at time zone 'America/Toronto', 'FMHH12:MI AM')));
  mins := floor(extract(epoch from (coalesce(p_picked_up, now()) - a.pickup_due_at)) / 60.0)::int;
  if mins < 1 then
    return jsonb_build_object('late', false, 'due_at', a.pickup_due_at, 'why', 'Picked up by ' || due_words || ': no fee.');
  end if;
  blocks := ceil(mins / blk)::int;
  before_tax := least(blocks * per, cap);
  fee := private.fee_hst(before_tax);
  return jsonb_build_object('late', true, 'due_at', a.pickup_due_at, 'minutes_late', mins, 'blocks', blocks,
    'before_tax', before_tax, 'fee', fee, 'capped', blocks * per > cap,
    'why', 'Picked up ' || mins || ' min after the ' || due_words || ' pickup time: '
           || blocks || ' × ' || private.money_text(per)
           || case when blocks * per > cap then ', capped at ' || private.money_text(cap) else '' end
           || ' + HST = ' || private.money_text(fee) || '.');
end;
$$;
revoke all on function private.late_pickup_decision(uuid, timestamptz) from public;

-- Staff: what Cash out shows. 'recorded' = a late pickup fee is already on this visit (any status).
create or replace function public.staff_late_pickup_check(p_appointment uuid, p_picked_up timestamptz default now())
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return private.late_pickup_decision(p_appointment, p_picked_up)
         || jsonb_build_object('recorded', exists (select 1 from public.balances b
                                                    where b.appointment_id = p_appointment and b.kind = 'late_pickup_fee'));
end;
$$;
revoke all on function public.staff_late_pickup_check(uuid, timestamptz) from public, anon;
grant execute on function public.staff_late_pickup_check(uuid, timestamptz) to authenticated;

-- Staff, at Cash out: save the pickup time and record the fee. With a reason, it is saved as waived
-- ("No fee this time"). Returns the open fee's id to put on the bill, or null (no fee, or waived).
-- Running it twice never adds a second fee.
create or replace function public.staff_late_pickup_fee(p_appointment uuid, p_picked_up timestamptz, p_no_fee_reason text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare a public.appointments; d jsonb; why text := nullif(btrim(coalesce(p_no_fee_reason, '')), ''); fid uuid; st text;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into a from public.appointments where id = p_appointment for update;
  if a.id is null then raise exception 'not_found'; end if;
  if a.ready_at is null then raise exception 'not_ready' using hint = 'Tap Ready first.'; end if;
  if p_picked_up is null or p_picked_up < a.ready_at then
    raise exception 'pickup_before_ready' using hint = 'Picked up can''t be before Ready.';
  end if;
  select id, status into fid, st from public.balances
   where appointment_id = a.id and kind = 'late_pickup_fee' order by created_at limit 1;
  if fid is not null then return case when st = 'open' then fid end; end if;
  update public.appointments set picked_up_at = p_picked_up where id = a.id;
  d := private.late_pickup_decision(a.id, p_picked_up);
  if not coalesce((d ->> 'late')::boolean, false) then return null; end if;
  if why is not null then
    insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at, resolved_by)
    values (a.client_id, a.id, 'late_pickup_fee', (d ->> 'fee')::numeric, 'waived',
            left('No fee this time: ' || why || ' · Late pickup: ' || (d ->> 'why'), 500),
            (select auth.uid()), now(), (select auth.uid()));
    return null;
  end if;
  insert into public.balances (client_id, appointment_id, kind, amount, reason, created_by)
  values (a.client_id, a.id, 'late_pickup_fee', (d ->> 'fee')::numeric, left('Late pickup: ' || (d ->> 'why'), 500), (select auth.uid()))
  returning id into fid;
  return fid;
end;
$$;
revoke all on function public.staff_late_pickup_fee(uuid, timestamptz, text) from public, anon;
grant execute on function public.staff_late_pickup_fee(uuid, timestamptz, text) to authenticated;

-- Reports: late pickup fees on their own line (charged = recorded in the range and not waived).
create or replace function public.staff_late_pickup_summary(p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not (private.is_staff() or private.is_accountant()) then raise exception 'not_allowed' using errcode = '42501'; end if;
  return (select jsonb_build_object(
      'charged', coalesce(sum(amount) filter (where status <> 'waived'), 0),
      'count', count(*) filter (where status <> 'waived'),
      'waived', coalesce(sum(amount) filter (where status = 'waived'), 0),
      'waived_count', count(*) filter (where status = 'waived'))
    from public.balances
   where kind = 'late_pickup_fee' and (created_at at time zone 'America/Toronto')::date between p_from and p_to);
end;
$$;
revoke all on function public.staff_late_pickup_summary(date, date) from public, anon;
grant execute on function public.staff_late_pickup_summary(date, date) to authenticated;

-- What clients see owing (open_fees as of 20261212001000, plus the late pickup name).
create or replace function private.open_fees(p_client uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', b.id, 'kind', b.kind, 'amount', b.amount,
           'what', case b.kind when 'cancellation_fee' then 'Late-cancellation fee' when 'late_fee' then 'Late-arrival fee'
                               when 'late_pickup_fee' then 'Late pickup fee' else 'Amount owing' end,
           'date', to_char(coalesce(a.starts_at, b.created_at) at time zone 'America/Toronto', 'Mon FMDD'))
         order by b.created_at), '[]'::jsonb)
    from public.balances b left join public.appointments a on a.id = b.appointment_id
   where b.client_id = p_client and b.status = 'open' and b.kind not in ('no_show_fee', 'credit')
$$;
revoke all on function private.open_fees(uuid) from public;
