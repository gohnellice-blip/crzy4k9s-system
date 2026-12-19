-- One-time courtesy (Ellice, Dec 18: "yes"): the first short-notice move or cancel in 12 months is waived
-- for a client with a clean history, and the client is told it is a one-time courtesy.
--
-- Clean history = at least one finished visit with us, and in the last 12 months no no-show and no move or
-- cancel under 48 hours. The salon's own cancels and old DaySmart records never count against a client.
-- The courtesy itself is a short-notice change, so the next one inside 12 months carries the full fee.
-- A silent no-show never gets it. A no-show who got back to us the same day can, if staff choose it.
-- The courtesy is used before a VIP "life happens" pass, so a VIP keeps the pass. Like the pass, it does not
-- reset the VIP streak or count toward "end of day times only".
-- Staff can still charge the fee instead ("Charge the fee instead"), or choose "No fee this time" any time.

create or replace function private.clean_history(p_client uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.appointments a where a.client_id = p_client
                    and (a.status = 'done' or (a.status = 'booked' and a.ends_at < now())))
     and not exists (
       select 1 from public.visit_changes c
        where c.client_id = p_client and c.at > now() - interval '12 months'
          and not c.salon_asked and c.source <> 'daysmart'
          and (c.kind = 'no_show' or (c.kind in ('cancelled', 'moved') and c.notice_hours < 48)))
$$;
revoke all on function private.clean_history(uuid) from public, anon, authenticated;

-- A no-show who got back to us the same day, clean history: the one-time courtesy. No text is sent.
create or replace function public.staff_no_show_courtesy(p_appointment uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments; d jsonb;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into a from public.appointments where id = p_appointment for update;
  if a.id is null or a.status <> 'booked' then
    raise exception 'not_booked' using hint = 'Only booked appointments can be marked as a no-show.';
  end if;
  d := private.fee_decision(a.id, 'no_show');
  if not coalesce((d ->> 'clean_history')::boolean, false) then
    raise exception 'The one-time courtesy isn''t available for this client (a short-notice change or no-show in the last 12 months, or no finished visit yet).';
  end if;
  insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at)
  values (a.client_id, a.id, 'no_show_fee', (d ->> 'full_fee')::numeric, 'waived',
          'One-time courtesy: no-show, they got back to us the same day', (select auth.uid()), now());
  perform set_config('app.no_texts', 'on', true);   -- we're already talking with them: no cancel text
  update public.appointments
     set status = 'cancelled', cancelled_at = now(), cancel_reason = 'No-show; got back to us the same day (one-time courtesy)'
   where id = a.id;
  perform set_config('app.no_texts', '', true);
end;
$$;
revoke all on function public.staff_no_show_courtesy(uuid) from public, anon;
grant execute on function public.staff_no_show_courtesy(uuid) to authenticated;

CREATE OR REPLACE FUNCTION private.fee_decision(p_appointment uuid, p_kind text, p_told_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.appointments; told timestamptz; hrs numeric; pct integer; total numeric; before_tax numeric; full_fee numeric;
        pass boolean; band text; why text; earlier numeric; policy_fee numeric; clean boolean; courtesy boolean;
begin
  select * into a from public.appointments where id = p_appointment;
  if a.id is null then return null; end if;
  total := private.appointment_total(p_appointment);
  if p_kind = 'no_show' then
    told := now(); hrs := 0; pct := 100; band := 'no-show';
  else
    told := private.cancel_told_at(p_appointment, p_told_at);
    hrs := round(extract(epoch from (a.starts_at - told)) / 3600.0, 1);
    pct := case when hrs >= 48 then 0 when hrs >= 24 then 50 else 100 end;
    band := case when hrs >= 48 then '48 h or more' when hrs >= 24 then '24 to 48 h' else 'under 24 h' end;
  end if;
  before_tax := round(total * pct / 100.0, 2);
  policy_fee := private.fee_hst(before_tax);
  -- Fees on one visit never total more than the visit's price (Ellice, Dec 18). A fee already charged on
  -- this visit (a short-notice move, a late arrival) counts toward this one, not on top of it.
  select coalesce(sum(b.amount), 0) into earlier from public.balances b
   where b.appointment_id = p_appointment and b.status <> 'waived'
     and b.kind in ('cancellation_fee', 'late_fee', 'no_show_fee');
  full_fee := greatest(0, least(policy_fee, private.fee_hst(total)) - earlier);
  if earlier > 0 and policy_fee > 0 then before_tax := round(full_fee / 1.13, 2); end if;
  -- One-time courtesy (Ellice, Dec 18): the first short-notice move or cancel in 12 months is waived for a
  -- client with a clean history. Clean = at least one finished visit with us, and in the last 12 months no
  -- no-show and no move or cancel under 48 hours (the salon's own cancels and old DaySmart records don't count).
  clean := private.clean_history(a.client_id);
  courtesy := p_kind = 'cancel' and full_fee > 0 and clean;
  pass := full_fee > 0 and not courtesy and private.vip_pass_applies(p_appointment);
  why := case when p_kind = 'no_show' then 'No-show: 100% of ' || private.money_text(total) || ' + HST = ' || private.money_text(full_fee) || '.'
              when pct = 0 then hrs || ' h notice: ' || band || ' = no fee.'
              else hrs || ' h notice: ' || band || ' = ' || pct || '% of ' || private.money_text(total) || ' = '
                   || private.money_text(round(total * pct / 100.0, 2)) || ' + HST = ' || private.money_text(policy_fee) || '.' end
      || case when earlier > 0 and policy_fee > 0 and full_fee > 0
                then ' ' || private.money_text(earlier) || ' in fees is already on this visit, so ' || private.money_text(full_fee) || ' more applies.'
              when earlier > 0 and policy_fee > 0
                then ' ' || private.money_text(earlier) || ' in fees is already on this visit and covers it: nothing more.'
              else '' end
      || case when courtesy then ' First short-notice change in 12 months: one-time courtesy, $0.'
              when p_kind = 'no_show' and clean and full_fee > 0 then ' Clean history: the one-time courtesy can cover this if they got back to us today.'
              else '' end
      || case when pass and p_kind = 'no_show' then ' VIP life happens pass is unused this year: it can cover this if they got back to us today.'
              when pass then ' VIP life happens pass (unused this year) covers it: $0.'
              when full_fee > 0 and (private.client_rewards(a.client_id) ->> 'member')::boolean then ' VIP pass already used this year.'
              else '' end;
  return jsonb_build_object('hours_notice', hrs, 'policy_percent', pct, 'total', total, 'full_fee', full_fee,
    'fee_before_hst', before_tax, 'pass_available', pass, 'told_at', told, 'reason', why,
    'earlier_fees', earlier, 'policy_fee', policy_fee,
    'courtesy', courtesy, 'clean_history', clean and full_fee > 0);
end;
$function$;

CREATE OR REPLACE FUNCTION private.cancel_core(p_appointment uuid, p_confirmed_fee numeric, p_reason text DEFAULT NULL::text, p_told_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_use_pass boolean DEFAULT true)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.appointments; d jsonb; pass boolean; court boolean; fee numeric; full_fee numeric; pct integer; hrs numeric; told timestamptz;
begin
  select * into a from public.appointments where id = p_appointment for update;
  if a.id is null or a.status <> 'booked' then
    raise exception 'not_cancellable' using hint = 'Only booked appointments can be cancelled.';
  end if;
  if not coalesce(p_use_pass, true) and not private.is_staff() then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  d := private.fee_decision(p_appointment, 'cancel', p_told_at);
  full_fee := (d ->> 'full_fee')::numeric; pct := (d ->> 'policy_percent')::integer;
  hrs := (d ->> 'hours_notice')::numeric; told := (d ->> 'told_at')::timestamptz;
  pass := (d ->> 'pass_available')::boolean and coalesce(p_use_pass, true);
  -- Not for "Cancel all": leaving altogether is not a one-off change, and those fees are never chased.
  court := coalesce((d ->> 'courtesy')::boolean, false) and coalesce(p_use_pass, true)
           and coalesce(p_reason, '') not like 'Cancel all:%';
  fee := case when pass or court then 0 else full_fee end;
  if fee <> p_confirmed_fee then
    raise exception 'fee_changed' using hint = 'The cancellation fee has changed. Show the new amount and ask again.';
  end if;
  if pass then
    insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at)
    values (a.client_id, a.id, 'cancellation_fee', full_fee, 'waived',
            'VIP life happens pass: ' || hrs || ' hours notice', (select auth.uid()), now());
  end if;

  if court then
    insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at)
    values (a.client_id, a.id, 'cancellation_fee', full_fee, 'waived',
            'One-time courtesy: first short-notice change in 12 months · cancelled with ' || hrs || ' hours notice', (select auth.uid()), now());
  end if;

  perform set_config('app.cancel_told_at', told::text, true);   -- the cancel text and the history use the same time
  update public.appointments
     set status = 'cancelled', cancelled_at = now(), cancel_reason = left(p_reason, 500)
   where id = p_appointment
   returning * into a;
  perform set_config('app.cancel_told_at', '', true);

  if fee > 0 then
    insert into public.balances (client_id, appointment_id, kind, amount, reason, created_by)
    values (a.client_id, a.id, 'cancellation_fee', fee,
            pct || '% fee + HST: cancelled with ' || hrs || ' hours notice (told us '
              || to_char(told at time zone 'America/Toronto', 'Dy Mon FMDD at FMHH12:MI AM') || ')'
              || case when (d ->> 'earlier_fees')::numeric > 0 then ' · ' || private.money_text((d ->> 'earlier_fees')::numeric) || ' in earlier fees on this visit counted toward it' else '' end
              || case when (d ->> 'pass_available')::boolean then ' · VIP pass not used (staff chose to charge the fee)' else '' end,
            (select auth.uid()));
  end if;

  insert into public.requests (kind, client_id, appointment_id, status, details, handled_at)
  values ('cancel', a.client_id, a.id, 'done',
          jsonb_build_object('hours_notice', hrs, 'fee_percent', case when pass or court then 0 else pct end, 'courtesy', court,
                             'fee_amount', fee, 'by_staff', private.is_staff(), 'told_at', told, 'reason', d ->> 'reason',
                             'vip_pass', case when pass then 'VIP life happens pass used: ' || private.money_text(full_fee) || ' fee waived' end),
          now());
  -- Any cancel request they sent earlier for this visit is answered by this.
  update public.requests set status = 'approved', done = true, handled_at = now()
   where appointment_id = a.id and kind = 'cancel' and status = 'pending';
  return fee;
end;
$function$;

CREATE OR REPLACE FUNCTION public.cancellation_preview(p_appointment uuid, p_told_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS TABLE(hours_notice numeric, fee_percent integer, fee_amount numeric, appointment_total numeric, told_at timestamp with time zone, policy_percent integer, full_fee numeric, pass_available boolean, reason text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.appointments; d jsonb;
begin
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

CREATE OR REPLACE FUNCTION public.site_cancel_preview(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.clients := private.client_by_code(p ->> 'code'); a public.appointments; d jsonb;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  begin
    select * into a from public.appointments where id = (p ->> 'ticket')::uuid and client_id = c.id;
  exception when others then return jsonb_build_object('ok', false, 'error', 'noappointment');
  end;
  if a.id is null or a.status <> 'booked' or a.starts_at < now() then
    return jsonb_build_object('ok', false, 'error', 'noappointment');
  end if;
  d := private.fee_decision(a.id, 'cancel', null);
  return jsonb_build_object('ok', true,
    'hours', (d ->> 'hours_notice')::numeric,
    'percent', (d ->> 'policy_percent')::integer,
    'full_fee', (d ->> 'full_fee')::numeric,
    'before_hst', (d ->> 'fee_before_hst')::numeric,
    'pass', (d ->> 'pass_available')::boolean,
    'earlier', (d ->> 'earlier_fees')::numeric,
    'courtesy', (d ->> 'courtesy')::boolean,
    'fee', case when (d ->> 'pass_available')::boolean or (d ->> 'courtesy')::boolean then 0 else (d ->> 'full_fee')::numeric end);
end;
$function$;

CREATE OR REPLACE FUNCTION public.site_move(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  o jsonb; a public.appointments; starts timestamptz; d date; hrs numeric; mins integer;
  today date := (now() at time zone 'America/Toronto')::date;
  old_when text; new_when text; fd jsonb; fee numeric := 0; pass boolean := false; court boolean := false; pct integer := 0;
  mp jsonb; newp numeric; oldp numeric; told timestamptz;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  begin
    o := public.site_move_options(p ->> 'code', (p ->> 'ticket')::uuid);
    starts := ((p ->> 'start')::timestamp) at time zone 'America/Toronto';
  exception when others then return jsonb_build_object('ok', false, 'error', 'bad');
  end;
  if not (o ->> 'ok')::boolean then return o; end if;
  select * into a from public.appointments where id = (o ->> 'ticket')::uuid;
  hrs := extract(epoch from (a.starts_at - now())) / 3600;
  d := private.local_date(starts);
  if d < today or d > today + 60 then return jsonb_build_object('ok', false, 'error', 'date'); end if;

  -- Short notice: the same fee rule as a cancel (110). The client sees the exact amount and ticks it.
  if a.status = 'booked' then
    fd := private.fee_decision(a.id, 'cancel');
    pct := coalesce((fd ->> 'policy_percent')::integer, 0);
    pass := coalesce((fd ->> 'pass_available')::boolean, false);
    court := coalesce((fd ->> 'courtesy')::boolean, false);
    fee := case when pass or court then 0 else coalesce((fd ->> 'full_fee')::numeric, 0) end;
    told := (fd ->> 'told_at')::timestamptz;
    if pct > 0 and ((p ->> 'acknowledged') is distinct from 'true' or coalesce((p ->> 'fee')::numeric, -1) <> fee) then
      return jsonb_build_object('ok', false, 'error', 'fee', 'fee', fee, 'feeFull', (fd ->> 'full_fee')::numeric, 'pass', pass, 'courtesy', court, 'feePercent', pct);
    end if;
  end if;

  -- A higher estimate for the new day needs the client's OK (Ellice, Dec 13: prices only change with acknowledgement).
  mp := private.move_price(a.id, d);
  newp := (mp ->> 'price')::numeric; oldp := (mp ->> 'current')::numeric;
  if newp > oldp and coalesce((p ->> 'price')::numeric, -1) <> newp then
    return jsonb_build_object('ok', false, 'error', 'price', 'price', newp, 'was', oldp, 'why', mp ->> 'why');
  end if;

  perform set_config('crzy.skip_rules', '', true);  -- clients never skip rules
  perform set_config('crzy.moving', a.id::text, true);   -- the visit being moved never blocks itself (110)
  -- Same groomer (Ellice, Dec 3): only times for the groomer(s) already on this appointment.
  if not exists (select 1 from private.client_starts_for((o -> 'pet' ->> 'id')::uuid, (o -> 'service' ->> 'id')::uuid, d,
                   (select array_agg(s.staff_id) from public.appointment_staff s where s.appointment_id = a.id),
                   not exists (select 1 from public.appointment_staff s
                                 join private.groomers_for((o -> 'service' ->> 'id')::uuid, (select species from public.pets where id = (o -> 'pet' ->> 'id')::uuid)) g
                                   on g.staff_id = s.staff_id and g.role = 'lead'
                                where s.appointment_id = a.id)) t where t = starts) then
    perform set_config('crzy.moving', '', true);
    return jsonb_build_object('ok', false, 'error', 'taken');
  end if;
  mins := extract(epoch from (a.ends_at - a.starts_at)) / 60;
  old_when := to_char(a.starts_at at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM');
  new_when := to_char(starts at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM');
  begin
    update public.appointments
       set starts_at = starts, ends_at = starts + make_interval(mins => mins),
           notes = concat_ws(E'\n', nullif(notes, ''), 'Moved online from ' || old_when)
     where id = a.id;
  exception when others then
    perform set_config('crzy.moving', '', true);
    return jsonb_build_object('ok', false, 'error', 'taken');
  end;
  perform set_config('crzy.moving', '', true);

  -- The new estimate (the client OK'd a higher one; a lower one applies by itself). Any Price check for it is closed.
  if newp is distinct from oldp then
    perform set_config('crzy.program_reprice', '1', true);
    perform set_config('crzy.price_reason', case when newp > oldp then 'Moved online: client OK''d the new estimate' else 'Moved online: lower estimate' end, true);
    update public.appointment_items
       set quoted_price = newp, price_pending = null,
           service_id = coalesce((mp ->> 'service')::uuid, service_id),
           description = case when description = (select x.name from public.services x where x.id = service_id) then coalesce(mp ->> 'name', description) else description end,
           price_rule = case when price_rule in ('program', 'regular') then coalesce(mp ->> 'rule', price_rule) else price_rule end,
           notes = case when coalesce(notes, '') in ('', 'Catch-up', 'Reset') then mp ->> 'timing' else notes end
     where id = (mp ->> 'item')::uuid;
    perform set_config('crzy.program_reprice', '', true);
    perform set_config('crzy.price_reason', '', true);
  end if;
  update public.appointment_items set price_pending = null where id = (mp ->> 'item')::uuid and price_pending is not null;
  update public.requests set done = true, status = 'approved', handled_at = now(),
         details = details || jsonb_build_object('resolved', 'Moved online: the client saw and OK''d the estimate')
   where kind = 'other' and not done and details ->> 'priceCheck' = mp ->> 'item';

  -- Short-notice fee or VIP pass, recorded like a cancel.
  if pct > 0 and pass then
    insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at)
    values (a.client_id, a.id, 'cancellation_fee', (fd ->> 'full_fee')::numeric, 'waived',
            'VIP life happens pass: moved with ' || (fd ->> 'hours_notice') || ' hours notice', null, now());
  elsif pct > 0 and court then
    insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at)
    values (a.client_id, a.id, 'cancellation_fee', (fd ->> 'full_fee')::numeric, 'waived',
            'One-time courtesy: first short-notice change in 12 months · moved with ' || (fd ->> 'hours_notice') || ' hours notice', null, now());
  elsif fee > 0 then
    insert into public.balances (client_id, appointment_id, kind, amount, reason, created_by)
    values (a.client_id, a.id, 'cancellation_fee', fee,
            pct || '% fee + HST: moved with ' || (fd ->> 'hours_notice') || ' hours notice (told us '
              || to_char(told at time zone 'America/Toronto', 'Dy Mon FMDD at FMHH12:MI AM') || ')', null);
  end if;

  insert into public.requests (kind, client_id, appointment_id, status, details)
  values ('appointment', c.id, a.id, 'approved', jsonb_build_object(
    'pet', o -> 'pet' ->> 'name', 'service', o -> 'service' ->> 'name',
    'summary', 'Moved from ' || old_when || ' to ' || new_when, 'online', true,
    'notice', case when pct = 0 then '48+ hrs notice'
                   when pass then 'Short notice: VIP life happens pass used'
                   else 'Short notice: ' || private.money_text(fee) || ' fee added to their account (they agreed online)' end,
    'estimate', newp,
    'booked', 'Moved online' || case when newp is distinct from oldp then ' (estimate now ' || private.money_text(newp) || ')' else '' end));
  return jsonb_build_object('ok', true, 'when', to_char(starts at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'pet', o -> 'pet' ->> 'name', 'service', o -> 'service' ->> 'name', 'shortNotice', pct > 0,
    'fee', fee, 'pass', pct > 0 and pass, 'courtesy', pct > 0 and court, 'estimate', newp);
end;
$function$;

CREATE OR REPLACE FUNCTION public.site_move_options(p_code text, p_appt uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c public.clients := private.client_by_code(p_code);
  a public.appointments; i public.appointment_items; s public.services; pet public.pets;
  hrs numeric; d jsonb;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  select * into a from public.appointments where id = p_appt and client_id = c.id and status in ('booked', 'requested') and starts_at > now();
  if a.id is null then return jsonb_build_object('ok', false, 'error', 'noappointment'); end if;
  if (select count(*) from public.appointment_items where appointment_id = a.id) <> 1 then
    return jsonb_build_object('ok', false, 'error', 'call');
  end if;
  select * into i from public.appointment_items where appointment_id = a.id;
  select * into s from public.services where id = i.service_id and active;
  select * into pet from public.pets where id = i.pet_id and status = 'active';
  if s.id is null or pet.id is null or not s.online_bookable or s.needs_consult then
    return jsonb_build_object('ok', false, 'error', 'call');
  end if;
  hrs := extract(epoch from (a.starts_at - now())) / 3600;
  d := case when a.status = 'booked' then private.fee_decision(a.id, 'cancel') end;   -- the same rule as a cancel
  return jsonb_build_object('ok', true, 'ticket', a.id,
    'pet', jsonb_build_object('id', pet.id, 'name', pet.name, 'species', pet.species),
    'service', jsonb_build_object('id', s.id, 'name', coalesce(i.description, s.name)),
    'when', to_char(a.starts_at at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'notice', case when hrs < 24 then 'under24' when hrs < 48 then 'under48' else 'ok' end,
    'price', i.quoted_price,
    'feePercent', coalesce((d ->> 'policy_percent')::integer, 0),
    'feeFull', coalesce((d ->> 'full_fee')::numeric, 0),
    'pass', coalesce((d ->> 'pass_available')::boolean, false),
    'courtesy', coalesce((d ->> 'courtesy')::boolean, false),
    'fee', case when coalesce((d ->> 'pass_available')::boolean, false) or coalesce((d ->> 'courtesy')::boolean, false) then 0 else coalesce((d ->> 'full_fee')::numeric, 0) end);
end;
$function$;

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
    body := replace(body, '{cutoff}', trim(to_char(loc - interval '48 hours', 'FMDay')) || ' at ' ||
                                      lower(trim(to_char(loc - interval '48 hours', 'FMHH12:MI AM'))));
    -- Late-cancellation fee line (follows the policy: 24-48 hrs 50%, under 24 hrs 100%; none when we closed)
    if p_template = 'cancelled' then
      hrs := extract(epoch from (a.starts_at - coalesce(nullif(current_setting('app.cancel_told_at', true), '')::timestamptz, private.cancel_told_at(p_appt)))) / 3600.0;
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

CREATE OR REPLACE FUNCTION private.last_late_change(p_client uuid)
 RETURNS timestamp with time zone
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select max(c.at) from public.visit_changes c
   where c.client_id = p_client and c.kind in ('cancelled', 'moved') and c.notice_hours < 48
     and not c.salon_asked and c.source <> 'daysmart'
     and not exists (select 1 from public.balances b where b.appointment_id = c.appointment_id and b.status = 'waived'
                      and (b.reason like 'VIP life happens pass%' or b.reason like 'One-time courtesy%'))
$function$;

CREATE OR REPLACE FUNCTION private.missed_visits(p_client uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with ev as (
    select c.kind from public.visit_changes c
     where c.client_id = p_client and c.at > now() - interval '12 months'
       and not c.salon_asked and c.source <> 'daysmart'
       and (c.kind = 'no_show' or (c.kind in ('cancelled', 'moved') and c.notice_hours < 48))
       and not exists (select 1 from public.balances b where b.appointment_id = c.appointment_id and b.status = 'waived'
                        and (b.reason like 'VIP life happens pass%' or b.reason like 'One-time courtesy%')))
  select jsonb_build_object('no_shows', count(*) filter (where kind = 'no_show'),
                            'late', count(*) filter (where kind <> 'no_show'),
                            'total', count(*))
    from ev
$function$;
