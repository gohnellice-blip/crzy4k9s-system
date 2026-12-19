-- Fees on one visit never total more than the visit's price (Ellice, Dec 18: "yes").
--
-- A short-notice move followed by a late cancel (or a no-show) used to add up to 150%. Now a fee that is
-- already on the visit counts toward the next one: the client pays the larger of the two, never the sum.
--   moved late (50%) then cancelled under 24 h (100%) = 50% more, 100% in all
--   moved late (50%) then cancelled 24 to 48 h (50%)  = nothing more, 50% in all
-- Waived fees (VIP pass, "No fee this time") are not counted. Percentages and amounts are unchanged.
-- This replaces the Dec 18 morning ruling that the two were separate charges.

CREATE OR REPLACE FUNCTION private.fee_decision(p_appointment uuid, p_kind text, p_told_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.appointments; told timestamptz; hrs numeric; pct integer; total numeric; before_tax numeric; full_fee numeric;
        pass boolean; band text; why text; earlier numeric; policy_fee numeric;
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
  pass := full_fee > 0 and private.vip_pass_applies(p_appointment);
  why := case when p_kind = 'no_show' then 'No-show: 100% of ' || private.money_text(total) || ' + HST = ' || private.money_text(full_fee) || '.'
              when pct = 0 then hrs || ' h notice: ' || band || ' = no fee.'
              else hrs || ' h notice: ' || band || ' = ' || pct || '% of ' || private.money_text(total) || ' = '
                   || private.money_text(round(total * pct / 100.0, 2)) || ' + HST = ' || private.money_text(policy_fee) || '.' end
      || case when earlier > 0 and policy_fee > 0 and full_fee > 0
                then ' ' || private.money_text(earlier) || ' in fees is already on this visit, so ' || private.money_text(full_fee) || ' more applies.'
              when earlier > 0 and policy_fee > 0
                then ' ' || private.money_text(earlier) || ' in fees is already on this visit and covers it: nothing more.'
              else '' end
      || case when pass and p_kind = 'no_show' then ' VIP life happens pass is unused this year: it can cover this if they got back to us today.'
              when pass then ' VIP life happens pass (unused this year) covers it: $0.'
              when full_fee > 0 and (private.client_rewards(a.client_id) ->> 'member')::boolean then ' VIP pass already used this year.'
              else '' end;
  return jsonb_build_object('hours_notice', hrs, 'policy_percent', pct, 'total', total, 'full_fee', full_fee,
    'fee_before_hst', before_tax, 'pass_available', pass, 'told_at', told, 'reason', why,
    'earlier_fees', earlier, 'policy_fee', policy_fee);
end;
$function$;

CREATE OR REPLACE FUNCTION private.cancel_core(p_appointment uuid, p_confirmed_fee numeric, p_reason text DEFAULT NULL::text, p_told_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_use_pass boolean DEFAULT true)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.appointments; d jsonb; pass boolean; fee numeric; full_fee numeric; pct integer; hrs numeric; told timestamptz;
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
  fee := case when pass then 0 else full_fee end;
  if fee <> p_confirmed_fee then
    raise exception 'fee_changed' using hint = 'The cancellation fee has changed. Show the new amount and ask again.';
  end if;
  if pass then
    insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at)
    values (a.client_id, a.id, 'cancellation_fee', full_fee, 'waived',
            'VIP life happens pass: ' || hrs || ' hours notice', (select auth.uid()), now());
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
          jsonb_build_object('hours_notice', hrs, 'fee_percent', case when pass then 0 else pct end,
                             'fee_amount', fee, 'by_staff', private.is_staff(), 'told_at', told, 'reason', d ->> 'reason',
                             'vip_pass', case when pass then 'VIP life happens pass used: ' || private.money_text(full_fee) || ' fee waived' end),
          now());
  -- Any cancel request they sent earlier for this visit is answered by this.
  update public.requests set status = 'approved', done = true, handled_at = now()
   where appointment_id = a.id and kind = 'cancel' and status = 'pending';
  return fee;
end;
$function$;

CREATE OR REPLACE FUNCTION public.mark_no_show(p_appointment uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.appointments; fee numeric;
begin
  if not private.is_staff() then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  fee := coalesce((private.fee_decision(p_appointment, 'no_show') ->> 'full_fee')::numeric, 0);   -- earlier fees on this visit count toward it
  update public.appointments set status = 'no_show'
   where id = p_appointment and status = 'booked'
   returning * into a;
  if a.id is null then
    raise exception 'not_booked' using hint = 'Only booked appointments can be marked as a no-show.';
  end if;
  if fee > 0 then
    insert into public.balances (client_id, appointment_id, kind, amount, reason, created_by)
    values (a.client_id, a.id, 'no_show_fee', fee, '100% fee + HST: no-show' || case when fee < private.fee_hst(private.appointment_total(p_appointment)) then ' · earlier fees on this visit counted toward it' else '' end, (select auth.uid()));
  end if;
  return fee;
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
    'fee', case when (d ->> 'pass_available')::boolean then 0 else (d ->> 'full_fee')::numeric end);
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
