-- Fable break-it test, part 2 (Dec 20): a late pickup time later than now was accepted, so a slip when typing
-- the pickup time (6:30 instead of 5:30) charged for time that hadn't happened yet. Same idea as the told-time fix
-- (20261220223000): saving a pickup time in the future is refused with a plain hint, and the preview counts no
-- later than now. Everything else is unchanged (copied from 20261219030000_late_pickup_fee.sql).

CREATE OR REPLACE FUNCTION private.late_pickup_decision(p_appointment uuid, p_picked_up timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  mins := floor(extract(epoch from (least(coalesce(p_picked_up, now()), now()) - a.pickup_due_at)) / 60.0)::int;   -- never a time still to come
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
$function$;

CREATE OR REPLACE FUNCTION public.staff_late_pickup_fee(p_appointment uuid, p_picked_up timestamp with time zone, p_no_fee_reason text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.appointments; d jsonb; why text := nullif(btrim(coalesce(p_no_fee_reason, '')), ''); fid uuid; st text;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into a from public.appointments where id = p_appointment for update;
  if a.id is null then raise exception 'not_found'; end if;
  if a.ready_at is null then raise exception 'not_ready' using hint = 'Tap Ready first.'; end if;
  if p_picked_up is null or p_picked_up < a.ready_at then
    raise exception 'pickup_before_ready' using hint = 'Picked up can''t be before Ready.';
  end if;
  if p_picked_up > now() + interval '2 minutes' then
    raise exception 'pickup_in_future' using hint = 'Picked up can''t be later than now. Check the time.';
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
$function$;
