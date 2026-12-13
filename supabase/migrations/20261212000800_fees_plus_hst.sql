-- Paste-in 101: fees are charged PLUS HST, like every service (Ellice, Dec 12: "we shouldn't make less").
--
-- Before (paste-in 100): a $100 groom cancelled late = $50.00 fee with the HST hidden inside (you kept $44.25).
-- Now: the same fee is $50.00 + 13% HST = $56.50 (you keep $50.00, remit $6.50).
-- How: every NEW fee is saved with its HST already added, so whatever the system shows as owing
-- (Owes badge, cash-out bill, client page, texts) is the exact amount to collect.
--   * Cancellations under 48 h (online or staff), no-shows, late arrival ($20 -> $22.60) and the
--     "too late to fit in" 50% fee all get + HST.
--   * The staff "why" line now reads e.g. "30 h notice: 24 to 48 h = 50% of $100.00 = $50.00 + HST = $56.50."
--   * The no-show text says "100% ($100.00 + HST)"; the cancel text says "(50% + HST)".
-- Bookkeeping: the HST in any fee collected = amount x 13/113 (CRA treats every fee as including its HST).
-- The 2 fees already open (made before today) are NOT changed: ask Ellice first.
-- Credits and e-Transfer "still owed" amounts are not fees and are not touched.

create or replace function private.fee_hst(p_amount numeric)
returns numeric language sql immutable set search_path = '' as $$
  select round(coalesce(p_amount, 0) * 1.13, 2);
$$;

-- One place decides every cancel / no-show fee (staff sheet, client cancel screen, the cancel itself).
create or replace function private.fee_decision(p_appointment uuid, p_kind text, p_told_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
declare a public.appointments; told timestamptz; hrs numeric; pct integer; total numeric; before_tax numeric; full_fee numeric;
        pass boolean; band text; why text;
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
  full_fee := private.fee_hst(before_tax);
  pass := full_fee > 0 and private.vip_pass_applies(p_appointment);
  why := case when p_kind = 'no_show' then 'No-show: 100% of ' || private.money_text(total) || ' + HST = ' || private.money_text(full_fee) || '.'
              when pct = 0 then hrs || ' h notice: ' || band || ' = no fee.'
              else hrs || ' h notice: ' || band || ' = ' || pct || '% of ' || private.money_text(total) || ' = '
                   || private.money_text(before_tax) || ' + HST = ' || private.money_text(full_fee) || '.' end
      || case when pass and p_kind = 'no_show' then ' VIP life happens pass is unused this year: it can cover this if they got back to us today.'
              when pass then ' VIP life happens pass (unused this year) covers it: $0.'
              when full_fee > 0 and (private.client_rewards(a.client_id) ->> 'member')::boolean then ' VIP pass already used this year.'
              else '' end;
  return jsonb_build_object('hours_notice', hrs, 'policy_percent', pct, 'total', total, 'full_fee', full_fee,
    'fee_before_hst', before_tax, 'pass_available', pass, 'told_at', told, 'reason', why);
end;
$function$;

-- The one cancel engine (from 99): only the reason line changes; the amount comes from fee_decision.
create or replace function private.cancel_core(p_appointment uuid, p_confirmed_fee numeric, p_reason text default null,
                                               p_told_at timestamptz default null, p_use_pass boolean default true)
returns numeric language plpgsql security definer set search_path = '' as $$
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
$$;

-- Client cancel screen: also send the before-HST amount so the screen can say "$50.00 + HST".
create or replace function public.site_cancel_preview(p jsonb)
 RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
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
    'fee', case when (d ->> 'pass_available')::boolean then 0 else (d ->> 'full_fee')::numeric end);
end;
$function$;

-- No-show: 100% of the visit + HST.
create or replace function public.mark_no_show(p_appointment uuid)
 RETURNS numeric LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare a public.appointments; fee numeric;
begin
  if not private.is_staff() then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  update public.appointments set status = 'no_show'
   where id = p_appointment and status = 'booked'
   returning * into a;
  if a.id is null then
    raise exception 'not_booked' using hint = 'Only booked appointments can be marked as a no-show.';
  end if;
  fee := private.fee_hst(private.appointment_total(p_appointment));
  if fee > 0 then
    insert into public.balances (client_id, appointment_id, kind, amount, reason, created_by)
    values (a.client_id, a.id, 'no_show_fee', fee, '100% fee + HST: no-show', (select auth.uid()));
  end if;
  return fee;
end;
$function$;

-- VIP pass on a no-show: the waived record shows the full amount it covered (+ HST).
create or replace function public.mark_no_show(p_appointment uuid, p_vip_pass boolean)
 RETURNS numeric LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare a public.appointments; total numeric;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if not coalesce(p_vip_pass, false) then return public.mark_no_show(p_appointment); end if;
  select * into a from public.appointments where id = p_appointment;
  if a.id is null or a.status <> 'booked' then
    raise exception 'not_booked' using hint = 'Only booked appointments can be marked as a no-show.';
  end if;
  if not private.vip_pass_applies(a.id) then
    raise exception 'The VIP life happens pass isn''t available for this client (not a VIP, or already used this year).';
  end if;
  total := private.fee_hst(private.appointment_total(a.id));
  insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at)
  values (a.client_id, a.id, 'no_show_fee', total, 'waived', 'VIP life happens pass: no-show, they got back to us the same day',
          (select auth.uid()), now());
  perform set_config('app.no_texts', 'on', true);   -- we're already talking with them: no cancel text
  update public.appointments
     set status = 'cancelled', cancelled_at = now(), cancel_reason = 'No-show; got back to us the same day (VIP life happens pass)'
   where id = a.id;
  perform set_config('app.no_texts', '', true);
  return 0;
end;
$function$;

-- Late arrival: $20 + HST = $22.60; too late to fit in = 50% + HST.
create or replace function public.staff_late_arrival(p_appointment uuid, p_fit boolean)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare a public.appointments; total numeric; fee numeric; late numeric := private.fee_hst(20); pass boolean := false;
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  select * into a from public.appointments where id = p_appointment;
  if a.id is null then raise exception 'That appointment no longer exists.'; end if;

  if p_fit then
    if exists (select 1 from public.balances where appointment_id = a.id and kind = 'late_fee') then
      return jsonb_build_object('ok', false, 'error', 'already');
    end if;
    insert into public.balances (client_id, appointment_id, kind, amount, reason, created_by)
    values (a.client_id, a.id, 'late_fee', late, 'Late arrival: more than 10 minutes late ($20 + HST)', (select auth.uid()));
    return jsonb_build_object('ok', true, 'fee', late);
  end if;

  if a.status <> 'booked' then raise exception 'Only booked appointments can be cancelled.'; end if;
  total := private.appointment_total(a.id);
  fee := private.fee_hst(round(total * 0.5, 2));
  if fee > 0 and private.vip_pass_applies(a.id) then
    pass := true;
    insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at)
    values (a.client_id, a.id, 'cancellation_fee', fee, 'waived', 'VIP life happens pass: too late to fit in', (select auth.uid()), now());
  end if;
  perform set_config('app.no_texts', 'on', true);   -- they're at the door: no cancel text
  update public.appointments
     set status = 'cancelled', cancelled_at = now(), cancel_reason = 'More than 20 minutes late; we couldn''t fit them in'
   where id = a.id;
  perform set_config('app.no_texts', '', true);
  if fee > 0 and not pass then
    insert into public.balances (client_id, appointment_id, kind, amount, reason, created_by)
    values (a.client_id, a.id, 'cancellation_fee', fee, '50% late cancellation + HST: more than 20 minutes late and we couldn''t fit them in', (select auth.uid()));
  end if;
  insert into public.requests (kind, client_id, appointment_id, status, details, handled_at)
  values ('cancel', a.client_id, a.id, 'done',
          jsonb_build_object('fee_percent', 50, 'fee_amount', case when pass then 0 else fee end, 'by_staff', true, 'late_arrival', true,
                             'vip_pass', case when pass then 'VIP life happens pass used: ' || private.money_text(fee) || ' fee waived' end),
          now());
  return jsonb_build_object('ok', true, 'fee', case when pass then 0 else fee end, 'vip_pass', pass);
end;
$function$;

-- No-show text: say the fee is plus HST.
update public.app_settings
   set value = jsonb_set(value, '{no_show}', to_jsonb(replace(value ->> 'no_show', '({fee})', '({fee} + HST)')))
 where key = 'text_templates' and value ->> 'no_show' like '%({fee})%';

-- "Running late" helper reply: say the fees are plus HST.
update public.app_settings
   set value = jsonb_set(value, '{late}', to_jsonb(replace(replace(value ->> 'late',
         '$20 if we can still fit you in', '$20 + HST if we can still fit you in'),
         '(50% of the visit)', '(50% of the visit + HST)')))
 where key = 'helper_templates' and value ->> 'late' like '%$20 if we can still fit you in%';

-- Policies now say "plus HST" (clients re-agree once; cheap before announcing).
update public.app_settings set value = to_jsonb('Policies v3.4 - 2026-12-12'::text) where key = 'policy_version';

-- The cancel text: fee line + HST (rest of text_fill unchanged from 100).
create or replace function private.text_fill(p_template text, p_appt uuid, p_client uuid, p_message text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s jsonb := private.texting(); body text; c public.clients; a public.appointments;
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
      body := replace(body, '{fee_line}', case when fee > 0 then
        'As agreed in our cancellation policy, a late-cancellation fee of ' || private.money_text(fee) ||
        ' (' || pct || '% + HST) applies and will be added to your next visit. ' else '' end);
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
  body := replace(body, '{site}', coalesce(s ->> 'site', 'https://crzy4k9s-system.pages.dev/'));
  body := replace(body, '{next_open}', private.next_open_words(now()));
  body := replace(body, '{link}', coalesce(s ->> 'site', '') || case when c.link_code is not null then '?c=' || c.link_code else '' end);
  body := replace(body, '{message}', case when nullif(btrim(coalesce(p_message, '')), '') is null then ''
                                          when p_template in ('earlier', 'closed') then btrim(p_message)
                                          else btrim(p_message) || ' ' end);
  return body;
end;
$function$;
