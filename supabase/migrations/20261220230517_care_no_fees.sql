-- Fable break-it test, part 2 (Dec 20). Ellice: "confirming no penalizing or fees for care program clients they
-- just lose access to program." Care Within Reach visits got the usual short-notice cancel/move fee and the 100%
-- no-show fee on top of the missed visit. Now fee_decision gives $0 for any program visit, so the client cancel and
-- move screens, staff Cancel, staff No-show and the cancellation text all show no fee. The missed-visit count and
-- miss texts (care_on_change) are unchanged. text_fill drops the fee line from the "cancelled" text for these visits.
-- No late pickup fee on these visits either (late_pickup_decision), and no pickup
-- reminder, since it warns of that fee (ready_text_sent). Everything else is copied from the live definitions.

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
    hrs := round(private.notice_hours(a.starts_at, told), 1);   -- clock-change weekends: counted the kinder way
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
  -- Care Within Reach visits never carry a fee (Ellice, Dec 20: "no penalizing or fees for care program clients,
  -- they just lose access to the program"). A short-notice change or a no-show counts as a missed visit instead.
  if exists (select 1 from public.care_visits v where v.appointment_id = p_appointment) then
    pct := 0; before_tax := 0; policy_fee := 0; full_fee := 0; pass := false; courtesy := false; clean := false;
    why := 'Care Within Reach visit: no fee. '
        || case when p_kind = 'no_show' then 'It counts as a missed visit.'
                when hrs < 48 then 'Less than 48 hours'' notice counts as a missed visit.'
                else 'No fee and no missed visit.' end;
  end if;
  return jsonb_build_object('hours_notice', hrs, 'policy_percent', pct, 'total', total, 'full_fee', full_fee,
    'fee_before_hst', before_tax, 'pass_available', pass, 'told_at', told, 'reason', why,
    'earlier_fees', earlier, 'policy_fee', policy_fee,
    'courtesy', courtesy, 'clean_history', clean and full_fee > 0);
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
        body := replace(body, '{fee_line}', 'Your Life Happens Pass covers the late-cancellation fee this time. ');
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
      -- Care Within Reach visit: never a fee (Dec 20), so no fee line.
      if exists (select 1 from public.care_visits v where v.appointment_id = p_appt) then fee := 0; end if;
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
  -- Care Within Reach visit: never a fee (Dec 20).
  if exists (select 1 from public.care_visits v where v.appointment_id = p_appointment) then
    return jsonb_build_object('late', false, 'due_at', a.pickup_due_at, 'why', 'Care Within Reach visit: no late pickup fee.');
  end if;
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

CREATE OR REPLACE FUNCTION private.ready_text_sent()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  -- The reminder warns of the late pickup fee, which Care Within Reach visits never have (Dec 20): none for them.
  if exists (select 1 from public.care_visits v where v.appointment_id = a.id) then return null; end if;
  perform private.queue_text('pickup_reminder', a.id, a.client_id,
                             due - make_interval(mins => private.late_pickup_setting('reminder_before_minutes')::int));
  return null;
end;
$function$;
