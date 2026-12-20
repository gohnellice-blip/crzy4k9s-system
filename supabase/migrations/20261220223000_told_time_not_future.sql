-- Fable break-it test, round 3, finding L1 (Dec 20, Ellice's OK).
-- Staff cancel asks "When did the client tell you?". The screen caps it at now, but the database took any time, so a
-- time typed in the future (by mistake) cut the notice and could turn a 50% fee into 100%. Now the three staff doors
-- (cancellation_preview, cancel_appointment, staff_cancel_no_fee) treat a future time as now. Each is copied from the
-- live version with one line added at the top.
-- To undo: re-run the three functions without the first line.

CREATE OR REPLACE FUNCTION public.cancellation_preview(p_appointment uuid, p_told_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS TABLE(hours_notice numeric, fee_percent integer, fee_amount numeric, appointment_total numeric, told_at timestamp with time zone, policy_percent integer, full_fee numeric, pass_available boolean, reason text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.appointments; d jsonb;
begin
  p_told_at := least(p_told_at, now());   -- a time in the future counts as now (Dec 20)
  if not private.can_act_on(p_appointment) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  select * into a from public.appointments where id = p_appointment;
  if a.status <> 'booked' then
    raise exception 'not_cancellable' using hint = 'Only booked appointments can be cancelled.';
  end if;
  d := private.fee_decision(p_appointment, 'cancel', p_told_at);
  return query select (d ->> 'hours_notice')::numeric,
    case when (d ->> 'pass_available')::boolean or (d ->> 'courtesy')::boolean then 0 else (d ->> 'policy_percent')::integer end,
    case when (d ->> 'pass_available')::boolean or (d ->> 'courtesy')::boolean then 0::numeric else (d ->> 'full_fee')::numeric end,
    (d ->> 'total')::numeric, (d ->> 'told_at')::timestamptz,
    (d ->> 'policy_percent')::integer, (d ->> 'full_fee')::numeric, (d ->> 'pass_available')::boolean or (d ->> 'courtesy')::boolean, d ->> 'reason';
end;
$function$;

CREATE OR REPLACE FUNCTION public.cancel_appointment(p_appointment uuid, p_confirmed_fee numeric, p_reason text DEFAULT NULL::text, p_told_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_use_pass boolean DEFAULT true)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  p_told_at := least(p_told_at, now());   -- a time in the future counts as now (Dec 20)
  perform public.cancellation_preview(p_appointment, p_told_at);   -- who may cancel, and only booked visits
  return private.cancel_core(p_appointment, p_confirmed_fee, p_reason, p_told_at, p_use_pass);
end;
$function$;

CREATE OR REPLACE FUNCTION public.staff_cancel_no_fee(p_appointment uuid, p_why text, p_told_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.appointments; d jsonb; why text := nullif(btrim(coalesce(p_why, '')), ''); told timestamptz;
begin
  p_told_at := least(p_told_at, now());   -- a time in the future counts as now (Dec 20)
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if why is null then raise exception 'reason_needed' using hint = 'Add a short reason.'; end if;
  select * into a from public.appointments where id = p_appointment for update;
  if a.id is null or a.status <> 'booked' then
    raise exception 'not_cancellable' using hint = 'Only booked appointments can be cancelled.';
  end if;
  d := private.fee_decision(p_appointment, 'cancel', p_told_at);
  told := (d ->> 'told_at')::timestamptz;
  if (d ->> 'full_fee')::numeric > 0 then
    insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at, resolved_by)
    values (a.client_id, a.id, 'cancellation_fee', (d ->> 'full_fee')::numeric, 'waived',
            left('No fee this time: ' || why || ' · ' || (d ->> 'policy_percent') || '% would have applied ('
                 || (d ->> 'hours_notice') || ' hours notice)', 500),
            (select auth.uid()), now(), (select auth.uid()));
  end if;
  perform set_config('app.cancel_told_at', told::text, true);
  update public.appointments
     set status = 'cancelled', cancelled_at = now(), cancel_reason = left(why, 500)
   where id = p_appointment;
  perform set_config('app.cancel_told_at', '', true);
  insert into public.requests (kind, client_id, appointment_id, status, details, handled_at)
  values ('cancel', a.client_id, a.id, 'done',
          jsonb_build_object('hours_notice', (d ->> 'hours_notice')::numeric, 'fee_percent', 0, 'fee_amount', 0,
                             'by_staff', true, 'told_at', told, 'reason', d ->> 'reason', 'no_fee_this_time', why),
          now());
  update public.requests set status = 'approved', done = true, handled_at = now()
   where appointment_id = a.id and kind = 'cancel' and status = 'pending';
end;
$function$;
