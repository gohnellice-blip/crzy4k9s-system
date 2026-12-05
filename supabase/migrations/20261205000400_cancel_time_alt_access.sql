-- =====================================================================
-- Fairer cancellation timing, second-number access choice, December wording
-- (Ellice, Dec 5)
--
-- 1. CANCELLATION NOTICE IS COUNTED FROM WHEN THE CLIENT TOLD US, not from
--    when Shauntra or Ellice got to it. The earliest of:
--      * a cancel request sent from their page,
--      * a text that says X / CANCEL / CHANGE / MOVE (for their next visit),
--      * the time staff enter for a phone call or in-person ("When did they
--        tell you?" on the staff cancel screen).
--    Waiting on us never adds a fee.
-- 2. SECOND NUMBER: the client chooses "texts only" (gets reminders and
--    ready texts; their replies come to us) or "full access" (can confirm,
--    cancel and accept fees on the client's behalf).
-- 3. VIP perk: "First priority for December holiday spots" (was "guaranteed").
-- =====================================================================

alter table public.clients add column if not exists text_alt_access text not null default 'full'
  check (text_alt_access in ('texts_only', 'full'));
comment on column public.clients.text_alt_access is 'texts_only = second number only receives texts; full = can confirm, cancel and accept fees for the client.';

update public.app_settings
   set value = jsonb_set(value, '{perks}', (
     select jsonb_agg(case when x #>> '{}' like 'A guaranteed spot over the December holidays%'
                           then to_jsonb('First priority for December holiday spots'::text) else x end)
       from jsonb_array_elements(value -> 'perks') x))
 where key = 'rewards';

-- When did the client first tell us they couldn't make it?
create or replace function private.cancel_told_at(p_appointment uuid, p_told_at timestamptz default null) returns timestamptz
language plpgsql stable security definer set search_path = '' as $$
declare a public.appointments; c public.clients; t timestamptz := coalesce(p_told_at, now());
        req timestamptz; txt timestamptz; since timestamptz;
begin
  select * into a from public.appointments where id = p_appointment;
  if a.id is null then return now(); end if;
  select * into c from public.clients where id = a.client_id;
  -- only notice given for THIS booking time counts (after it was booked or last moved)
  since := a.created_at;
  select min(r.created_at) into req from public.requests r
   where r.appointment_id = a.id and r.kind = 'cancel' and r.status in ('pending', 'approved', 'done');
  -- A cancel/change text counts for the client's next booked visit at the time they sent it.
  select min(m.created_at) into txt from public.messages m
   where m.client_id = a.client_id and m.direction = 'incoming' and m.created_at > since and m.created_at < a.starts_at
     and upper(btrim(m.body)) ~ '^(X|CANCEL|CHANGE|MOVE|RESCHEDULE)( (PLEASE|PLS|IT|MY APPOINTMENT|APPOINTMENT))?[.!]*$'
     and (private.e164(m.phone) = private.e164(c.phone)
          or (c.text_alt_access = 'full' and c.text_alt_on and private.e164(m.phone) = private.e164(c.text_alt_phone)))
     and not exists (select 1 from public.appointments o where o.client_id = a.client_id and o.id <> a.id
                       and o.status in ('booked', 'done', 'cancelled', 'no_show') and o.starts_at > m.created_at and o.starts_at < a.starts_at);
  t := least(t, coalesce(req, t), coalesce(txt, t));
  return greatest(t, a.created_at);    -- never before the booking existed
end;
$$;
revoke all on function private.cancel_told_at(uuid, timestamptz) from public;

drop function if exists public.cancellation_preview(uuid);
create or replace function public.cancellation_preview(p_appointment uuid, p_told_at timestamptz default null)
returns table (hours_notice numeric, fee_percent integer, fee_amount numeric, appointment_total numeric, told_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare a public.appointments; hrs numeric; pct integer; total numeric; told timestamptz;
begin
  if not private.can_act_on(p_appointment) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  select * into a from public.appointments where id = p_appointment;
  if a.status <> 'booked' then
    raise exception 'not_cancellable' using hint = 'Only booked appointments can be cancelled.';
  end if;
  told := private.cancel_told_at(p_appointment, p_told_at);
  hrs := round(extract(epoch from (a.starts_at - told)) / 3600.0, 1);
  pct := case when hrs >= 48 then 0 when hrs >= 24 then 50 else 100 end;
  total := private.appointment_total(p_appointment);
  if pct > 0 and total > 0 and private.vip_pass_applies(p_appointment) then pct := 0; end if;  -- VIP pass
  return query select hrs, pct, round(total * pct / 100.0, 2), total, told;
end;
$$;

drop function if exists public.cancel_appointment(uuid, numeric, text);
create or replace function public.cancel_appointment(p_appointment uuid, p_confirmed_fee numeric, p_reason text default null,
                                                     p_told_at timestamptz default null)
returns numeric language plpgsql security definer set search_path = '' as $$
declare a public.appointments; p record; full_fee numeric; pass boolean := false;
begin
  select * into p from public.cancellation_preview(p_appointment, p_told_at);
  if p.fee_amount <> p_confirmed_fee then
    raise exception 'fee_changed' using hint = 'The cancellation fee has changed. Show the new amount and ask again.';
  end if;
  select * into a from public.appointments where id = p_appointment;
  full_fee := round(p.appointment_total * (case when p.hours_notice >= 48 then 0 when p.hours_notice >= 24 then 50 else 100 end) / 100.0, 2);
  if p.fee_amount = 0 and full_fee > 0 and private.vip_pass_applies(p_appointment) then
    pass := true;
    insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at)
    values (a.client_id, a.id, 'cancellation_fee', full_fee, 'waived',
            'VIP life happens pass: ' || p.hours_notice || ' hours notice', (select auth.uid()), now());
  end if;

  perform set_config('app.cancel_told_at', p.told_at::text, true);   -- the cancel text uses the same time
  update public.appointments
     set status = 'cancelled', cancelled_at = now(), cancel_reason = left(p_reason, 500)
   where id = p_appointment
   returning * into a;
  perform set_config('app.cancel_told_at', '', true);

  if p.fee_amount > 0 then
    insert into public.balances (client_id, appointment_id, kind, amount, reason, created_by)
    values (a.client_id, a.id, 'cancellation_fee', p.fee_amount,
            p.fee_percent || '% fee: cancelled with ' || p.hours_notice || ' hours notice (told us '
              || to_char(p.told_at at time zone 'America/Toronto', 'Dy Mon FMDD at FMHH12:MI AM') || ')',
            (select auth.uid()));
  end if;

  insert into public.requests (kind, client_id, appointment_id, status, details, handled_at)
  values ('cancel', a.client_id, a.id, 'done',
          jsonb_build_object('hours_notice', p.hours_notice, 'fee_percent', p.fee_percent,
                             'fee_amount', p.fee_amount, 'by_staff', private.is_staff(), 'told_at', p.told_at,
                             'vip_pass', case when pass then 'VIP life happens pass used: ' || private.money_text(full_fee) || ' fee waived' end),
          now());
  return p.fee_amount;
end;
$$;
revoke all on function public.cancellation_preview(uuid, timestamptz) from public, anon;
revoke all on function public.cancel_appointment(uuid, numeric, text, timestamptz) from public, anon;
grant execute on function public.cancellation_preview(uuid, timestamptz) to authenticated;
grant execute on function public.cancel_appointment(uuid, numeric, text, timestamptz) to authenticated;

-- The cancel text's fee line uses the same "when they told us" time.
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
      fee := round(private.visit_subtotal(p_appt) * pct / 100.0, 2);
      -- VIP "life happens" pass used on this cancellation: no fee, and we say so.
      if exists (select 1 from public.balances b where b.appointment_id = p_appt and b.status = 'waived'
                  and b.reason like 'VIP life happens pass%') then
        fee := 0;
        body := replace(body, '{fee_line}', 'Your VIP "life happens" pass covers the late-cancellation fee this time. ');
      end if;
      body := replace(body, '{fee_line}', case when fee > 0 then
        'As agreed in our cancellation policy, a late-cancellation fee of ' || private.money_text(fee) ||
        ' (' || pct || '%) applies and will be added to your next visit. ' else '' end);
    end if;
    body := replace(body, '{fee}', private.money_text(private.visit_subtotal(p_appt)));
    select coalesce(sum(amount), 0) into owing from public.balances where client_id = p_client and status = 'open'
       and appointment_id is distinct from p_appt;
    body := replace(body, '{total}', private.money_text(round((private.visit_subtotal(p_appt) + owing) * 1.13, 2)));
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


-- ---------- second number: texts only, or full access ----------
create or replace function public.site_texts(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  return jsonb_build_object('ok', true, 'on', c.text_consent and c.text_stopped_at is null,
    'stopped', c.text_stopped_at is not null, 'phone', coalesce(c.phone, ''),
    'alt', case when c.text_alt_phone is not null then jsonb_build_object('name', c.text_alt_name, 'phone', c.text_alt_phone,
                                                                         'on', c.text_alt_on, 'access', c.text_alt_access) end);
end;
$$;

create or replace function public.site_set_alt(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p ->> 'code');
        nm text := nullif(left(btrim(coalesce(p ->> 'name', '')), 60), '');
        ph text := nullif(btrim(coalesce(p ->> 'phone', '')), '');
        acc text := coalesce(p ->> 'access', '');
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if coalesce((p ->> 'remove')::boolean, false) then
    update public.messages set status = 'cancelled', error = 'Second number removed by the client'
     where client_id = c.id and status = 'queued' and copy_of is not null and private.e164(phone) = private.e164(c.text_alt_phone);
    update public.clients set text_alt_name = null, text_alt_phone = null, text_alt_on = false, text_alt_added_at = null,
                              text_alt_access = 'full' where id = c.id;
    insert into public.requests (kind, client_id, status, details)
    values ('other', c.id, 'pending', jsonb_build_object('notes', 'Removed their second texting number online.'));
    return public.site_texts(p ->> 'code');
  end if;
  if nm is null then return jsonb_build_object('ok', false, 'error', 'name'); end if;
  if private.e164(ph) is null then return jsonb_build_object('ok', false, 'error', 'phone'); end if;
  if private.e164(ph) = private.e164(c.phone) then return jsonb_build_object('ok', false, 'error', 'same'); end if;
  if acc not in ('texts_only', 'full') then return jsonb_build_object('ok', false, 'error', 'access'); end if;
  if not coalesce((p ->> 'agree')::boolean, false) then return jsonb_build_object('ok', false, 'error', 'agree'); end if;
  update public.clients set text_alt_name = nm, text_alt_phone = ph, text_alt_on = true, text_alt_added_at = now(),
                            text_alt_access = acc where id = c.id;
  insert into public.requests (kind, client_id, status, details)
  values ('other', c.id, 'pending', jsonb_build_object('notes', 'Added a second texting number online: ' || nm || ', ' || ph || '. '
    || case acc when 'full' then 'FULL ACCESS: they agreed this person can confirm, cancel and accept fees by text on their behalf.'
                else 'TEXTS ONLY: this person gets reminders and ready texts; their replies come to us.' end));
  return public.site_texts(p ->> 'code');
end;
$$;
revoke all on function public.site_set_alt(jsonb) from public;
grant execute on function public.site_set_alt(jsonb) to anon, authenticated;

-- Replies from a texts-only second number come to us.
create or replace function public.texts_incoming(p_from text, p_body text, p_quo_id text, p_at timestamp with time zone DEFAULT now())
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cid uuid; v_phone text := private.e164(p_from); new_id uuid; word text := upper(btrim(coalesce(p_body, '')));
        c public.clients; nxt uuid; handled boolean := false; human boolean; via_alt boolean := false; pickup boolean := false;
begin
  if p_quo_id is not null and exists (select 1 from public.messages where quo_message_id = p_quo_id) then return null; end if;
  select * into c from public.clients
   where v_phone is not null
     and (private.e164(clients.phone) = v_phone or (clients.text_alt_on and private.e164(clients.text_alt_phone) = v_phone))
   order by (private.e164(clients.phone) = v_phone) desc, (status = 'active') desc, updated_at desc limit 1;
  via_alt := c.id is not null and private.e164(c.phone) is distinct from v_phone;
  -- Someone picking up for a client today: their reply goes to Shauntra and Ellice, nothing automatic.
  if c.id is null and v_phone is not null then
    select cl.* into c from public.messages m join public.clients cl on cl.id = m.client_id
     where m.phone = v_phone and m.template = 'ready_pickup' and m.created_at > now() - interval '3 days'
     order by m.created_at desc limit 1;
    pickup := c.id is not null;
  end if;
  cid := c.id;
  insert into public.messages (client_id, direction, phone, body, status, quo_message_id, created_at)
  values (cid, 'incoming', coalesce(v_phone, p_from), coalesce(p_body, ''), 'received', p_quo_id, coalesce(p_at, now()))
  returning id into new_id;
  if pickup then return new_id; end if;
  -- STOP from the second number only stops texts to that number.
  if via_alt and word in ('STOP', 'STOPALL', 'UNSUBSCRIBE', 'CANCEL TEXTS', 'END', 'QUIT') then
    update public.clients set text_alt_on = false where id = cid;
    update public.messages set status = 'cancelled', error = 'Second number replied STOP' where phone = v_phone and status = 'queued';
    return new_id;
  end if;
  -- A "texts only" second number: their replies come to Shauntra and Ellice, nothing automatic.
  if via_alt and coalesce(c.text_alt_access, 'full') = 'texts_only' then return new_id; end if;

  if cid is not null and word in ('STOP', 'STOPALL', 'UNSUBSCRIBE', 'CANCEL TEXTS', 'END', 'QUIT') then
    update public.clients set text_consent = false, text_stopped_at = now() where id = cid;
    update public.messages set status = 'cancelled', error = 'Client replied STOP' where client_id = cid and status = 'queued';
    return new_id;
  elsif cid is not null and word in ('START', 'UNSTOP') then
    update public.clients set text_consent = true, text_stopped_at = null where id = cid and text_stopped_at is not null;
    return new_id;
  end if;
  if c.text_stopped_at is not null then return new_id; end if;
  if not coalesce((private.texting() ->> 'enabled')::boolean, false) then return new_id; end if;
  human := exists (select 1 from public.text_sessions where phone = v_phone and kind = 'human' and updated_at > now() - interval '3 hours');
  if human then return new_id; end if;

  select ap.id into nxt from public.appointments ap
   where ap.client_id = cid and ap.status = 'booked' and ap.starts_at > now() and ap.starts_at < now() + interval '14 days'
   order by ap.starts_at limit 1;

  if word in ('C', 'CONFIRM', 'CONFIRMED', 'CONFIRMING', 'Y', '👍') and nxt is not null
     and not exists (select 1 from public.text_sessions where phone = v_phone and kind = 'offer' and updated_at > now() - interval '3 hours') then
    perform private.queue_reply('confirmed', cid, v_phone, nxt, interval '1 hour');
    return new_id;
  elsif cid is not null and word ~ '^(X|CANCEL|CHANGE|MOVE|RESCHEDULE)( (PLEASE|PLS|IT|MY APPOINTMENT|APPOINTMENT))?[.!]*$' then
    perform private.queue_reply('change', cid, v_phone, null, interval '1 hour');
    return new_id;
  end if;

  begin
    handled := private.text_helper(c, v_phone, p_body);
  exception when others then
    handled := false;   -- the helper must never lose a message
  end;
  if handled then return new_id; end if;

  if cid is null then
    perform private.queue_reply('new_number', null, v_phone, null, interval '30 days');
  elsif private.is_open_at(now()) then
    perform private.queue_reply('busy', cid, v_phone, null, interval '3 hours');
  else
    perform private.queue_reply('after_hours', cid, v_phone, null, interval '12 hours');
  end if;
  return new_id;
end;
$function$;
