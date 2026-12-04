-- =====================================================================
-- The full set of client texts, as approved by Ellice (Dec 4)
--
-- Plain English:
--   * Automatic: request received, booked (including online bookings),
--     declined, moved, cancelled (says the late-cancellation fee when
--     there is one), 3 days before, 1 hour before, year plan booked,
--     visit notes ready.
--   * Buttons on the staff screen (you see the words first): ready for
--     pickup (with the total and how to pay), earlier time opened up,
--     missed appointment, closed today, due for a visit.
--   * Replies when a client texts in: "C" = confirmed, "X"/cancel/change =
--     their link + the 48-hour notice, a new number = how to start, and
--     otherwise "we're with pets" (open hours) or "we're closed"
--     (after hours). Each at most once every few hours, so nobody gets
--     the same reply twice in a row. Everything still lands on the
--     staff Texts tab.
--   * Message hours: Monday-Friday 9-6, and Saturday 10-4 when a nail
--     day is booked that Saturday.
-- =====================================================================

update public.app_settings set value = value || jsonb_build_object(
  'hours', jsonb_build_object('1', '09:00-18:00', '2', '09:00-18:00', '3', '09:00-18:00', '4', '09:00-18:00', '5', '09:00-18:00',
                              '6', 'nail-days 10:00-16:00'),
  'pay_email', 'crzy4k9s@gmail.com')
 where key = 'texting';

update public.app_settings set value = jsonb_build_object(
  'request_received', 'Hi {first}! Thanks so much for your request for {pets} on {day} at {time}. We''ll get back to you as soon as we can to confirm. Your details: {link} - Crzy4k9s & Cats 2 (calls: {calls}). Reply STOP to opt out.',
  'approved',     'Hi {first}! You''re booked: {pets} on {day} at {time} with {groomer}. Your details: {link} - Crzy4k9s & Cats 2 (calls: {calls}). Reply STOP to opt out.',
  'declined',     'Hi {first}, thank you so much for thinking of us! Unfortunately we can''t fit {pets} in on {day} at {time}. {message}We''d love to see you, so please choose another time that works for you: {link} - Crzy4k9s & Cats 2 (calls: {calls}). Reply STOP to opt out.',
  'moved',        'Hi {first}, {pets}''s appointment is now {day} at {time} with {groomer}. {link} - Crzy4k9s & Cats 2 (calls: {calls}). Reply STOP to opt out.',
  'cancelled',    'Hi {first}, {pets}''s appointment on {day} at {time} is cancelled. {fee_line}To rebook: {link} - Crzy4k9s & Cats 2 (calls: {calls}). Reply STOP to opt out.',
  'reminder_3day','Hi {first}! Reminder: {pets} is booked {day} at {time} with {groomer}. Need to change it? Please let us know by {cutoff} (we need 48 hours'' notice). {link} - Crzy4k9s & Cats 2 (calls: {calls}). Reply STOP to opt out.',
  'reminder_1hr', 'Hi {first}, see you and {pets} at {time} today! 45 Grist Mill Rd, Unit 11. Running late? Just let us know. - Crzy4k9s & Cats 2 (calls: {calls})',
  'plan_saved',   'Hi {first}! {pets}''s visits are all booked through {plan_end}: {plan_count} visits. You can see or move any of them anytime: {link} - Crzy4k9s & Cats 2. Reply STOP to opt out.',
  'visit_notes',  'Hi {first}! {pets}''s visit notes from today are ready, with what we did and what we noticed: {link}#screen-visits - Crzy4k9s & Cats 2',
  'ready',        'Hi {first}! {pets} is all done and ready for pickup! Your total is {total} (incl. HST). Please e-Transfer to {pay_email}, or settle up in the salon with cash, credit or debit (sorry, no American Express or Discover). - Crzy4k9s & Cats 2',
  'earlier',      'Hi {first}! An earlier time just opened up for {pets}: {message}. Would you like it? Reply YES and we''ll move you, or have a look here: {link} - Crzy4k9s & Cats 2',
  'no_show',      'Hi {first}, we missed {pets} today at {time} and hope everything is okay. As per our policy, missed appointments are charged 100% of the appointment cost ({fee}), which will be added to your next visit. Whenever you''re ready to rebook: {link} - Crzy4k9s & Cats 2 (calls: {calls})',
  'closed',       'Hi {first}, we''re so sorry, but we have to close today ({message}). {pets}''s appointment at {time} is cancelled with no fee. Please pick a new time here: {link} - Crzy4k9s & Cats 2 (calls: {calls})',
  'due_visit',    'Hi {first}! It''s been {weeks} weeks since {pets}''s last visit, so it''s a great time to book the next one. Booking a few visits ahead keeps {pets}''s skin and coat on track and saves your spot: {link} - Crzy4k9s & Cats 2. Reply STOP to opt out.',
  'after_hours',  'Thanks for your message! We''re closed right now and will reply as soon as we can, {next_open}. To book or change an appointment anytime: {link} - Crzy4k9s & Cats 2',
  'busy',         'Thanks for your message! We''re with pets right now and will reply as soon as we can. - Crzy4k9s & Cats 2',
  'confirmed',    'Thanks {first}, you''re confirmed! See you and {pets} {day} at {time}. - Crzy4k9s & Cats 2',
  'change',       'No problem! You can move or cancel here anytime: {link}. Just a reminder that we need 48 hours'' notice to avoid a late-cancellation fee. - Crzy4k9s & Cats 2',
  'new_number',   'Hi! Thanks for reaching out to Crzy4k9s & Cats 2. New to us? Start here: {site} or tell us what you''re looking for and we''ll get back to you as soon as we can.'
) where key = 'text_templates';

-- ---------- money helpers ----------
create or replace function private.money_text(n numeric) returns text
language sql immutable set search_path = '' as $$ select '$' || to_char(coalesce(n, 0), 'FM999990.00') $$;

-- What was charged (or estimated) for a visit, before tax.
create or replace function private.visit_subtotal(p_appt uuid) returns numeric
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(coalesce(final_price, quoted_price, 0)), 0) from public.appointment_items where appointment_id = p_appt
$$;

-- ---------- message hours ----------
-- Is a Saturday a nail day (any nail visit booked)?
create or replace function private.is_open_at(t timestamptz) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare loc timestamp := t at time zone 'America/Toronto'; h text; a time; b time;
begin
  h := private.texting() -> 'hours' ->> extract(dow from loc)::int::text;
  if h is null then return false; end if;
  if h like 'nail-days %' then
    if not exists (select 1 from public.appointments ap join public.appointment_items i on i.appointment_id = ap.id
                    join public.services s on s.id = i.service_id
                   where ap.status in ('booked', 'done') and s.is_nail_service
                     and (ap.starts_at at time zone 'America/Toronto')::date = loc::date) then return false; end if;
    h := substr(h, 11);
  end if;
  a := split_part(h, '-', 1)::time; b := split_part(h, '-', 2)::time;
  return loc::time >= a and loc::time < b;
end;
$$;

-- "later today", "tomorrow morning", "on Monday morning"
create or replace function private.next_open_words(t timestamptz) returns text
language plpgsql stable security definer set search_path = '' as $$
declare loc timestamp := t at time zone 'America/Toronto'; d date; h text; i int;
begin
  for i in 0..7 loop
    d := loc::date + i;
    h := private.texting() -> 'hours' ->> extract(dow from d)::int::text;
    if h is null or h like 'nail-days %' then continue; end if;   -- Saturdays only count when known open
    if i = 0 and loc::time < split_part(h, '-', 1)::time then return 'this morning'; end if;
    if i = 0 then continue; end if;
    if i = 1 then return 'tomorrow morning'; end if;
    return 'on ' || trim(to_char(d, 'FMDay')) || ' morning';
  end loop;
  return 'soon';
end;
$$;

-- ---------- filling in the words (all fields) ----------
create or replace function private.text_fill(p_template text, p_appt uuid, p_client uuid, p_message text default null)
returns text language plpgsql stable security definer set search_path = '' as $$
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
      hrs := extract(epoch from (a.starts_at - coalesce(a.cancelled_at, now()))) / 3600.0;
      pct := case when coalesce(a.cancel_reason, '') like 'Salon closed%' or coalesce(a.cancel_reason, '') = 'Online request declined' then 0
                  when hrs >= 48 then 0 when hrs >= 24 then 50 else 100 end;
      fee := round(private.visit_subtotal(p_appt) * pct / 100.0, 2);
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
$$;

-- ---------- more automatic texts ----------
-- New online bookings: "request received" (waiting for OK) or "you're booked" (instant).
create or replace function private.appointment_insert_texts() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.source = 'client' and new.starts_at > now() then
    -- after the booking's pets are added (same transaction), so wait a moment before filling in names
    perform private.queue_text(case when new.status = 'requested' then 'request_received' else 'approved' end,
                               new.id, new.client_id, now() + interval '1 minute');
  end if;
  return new;
end;
$$;
drop trigger if exists appointments_insert_texts on public.appointments;
create trigger appointments_insert_texts after insert on public.appointments
  for each row when (new.status in ('requested', 'booked')) execute function private.appointment_insert_texts();

-- Queued texts are filled in when queued; these two are re-filled right before sending
-- so the pets' names (added just after the booking) are in them.
create or replace function private.refill_text(m public.messages) returns text
language sql stable security definer set search_path = '' as $$
  select coalesce(private.text_fill(m.template, m.appointment_id, m.client_id), m.body)
$$;

-- Cancelled: closing the salon gets its own text instead.
create or replace function private.appointment_texts() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'UPDATE' then
    if old.status = 'booked' and new.status = 'booked' and new.starts_at <> old.starts_at then
      perform private.cancel_waiting_texts(new.id);
      if new.starts_at > now() then perform private.queue_text('moved', new.id, new.client_id); end if;
    elsif old.status = 'booked' and new.status = 'cancelled' then
      perform private.cancel_waiting_texts(new.id);
      if new.starts_at > now() and coalesce(new.cancel_reason, '') not like 'Salon closed%' then
        perform private.queue_text('cancelled', new.id, new.client_id);
      end if;
    elsif old.status = 'booked' and new.status in ('done', 'no_show') then
      perform private.cancel_waiting_texts(new.id);
    end if;
  end if;
  return new;
end;
$$;

-- Year plan approved by the client
create or replace function private.plan_texts() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'approved' and old.status is distinct from 'approved' then
    perform private.queue_text('plan_saved', null, new.client_id);
  end if;
  return new;
end;
$$;
drop trigger if exists schedule_plans_texts on public.schedule_plans;
create trigger schedule_plans_texts after update on public.schedule_plans
  for each row execute function private.plan_texts();

-- Visit notes sent to the client
create or replace function private.visit_notes_texts() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'sent' and (tg_op = 'INSERT' or old.status is distinct from 'sent') and new.appointment_id is not null
     and not exists (select 1 from public.messages m where m.appointment_id = new.appointment_id and m.template = 'visit_notes') then
    perform private.queue_text('visit_notes', new.appointment_id,
      (select client_id from public.appointments where id = new.appointment_id));
  end if;
  return new;
end;
$$;
drop trigger if exists client_reports_texts on public.client_reports;
create trigger client_reports_texts after insert or update on public.client_reports
  for each row execute function private.visit_notes_texts();

-- ---------- the sender re-fills texts queued a moment ago ----------
create or replace function public.texts_take_due(p_limit integer default 20)
returns table (id uuid, phone text, body text, sender text)
language plpgsql security definer set search_path = '' as $$
begin
  if not coalesce((private.texting() ->> 'enabled')::boolean, false) then return; end if;
  update public.messages m set status = 'queued'
   where m.status = 'sending' and m.sent_at is null and m.send_after < now() - interval '10 minutes' and m.tries < 3;
  update public.messages m set status = 'cancelled', error = 'Too late to be useful (texting was paused)'
   where m.status = 'queued' and m.direction = 'outgoing'
     and ((m.template = 'reminder_1hr' and m.send_after < now() - interval '30 minutes')
       or (m.template in ('reminder_3day', 'reminder_1hr', 'approved', 'moved', 'request_received')
           and exists (select 1 from public.appointments a where a.id = m.appointment_id and a.starts_at <= now())));
  update public.messages m set status = 'skipped', error = 'Test mode: only test numbers get texts'
   where m.status = 'queued' and m.direction = 'outgoing' and not private.text_allowed(m.phone);
  update public.messages m set body = private.refill_text(m)
   where m.status = 'queued' and m.template in ('request_received', 'approved') and m.send_after <= now() and m.tries = 0;
  return query
  update public.messages m set status = 'sending', tries = m.tries + 1
   where m.id in (select q.id from public.messages q
                   where q.status = 'queued' and q.direction = 'outgoing' and q.send_after <= now()
                   order by q.send_after limit p_limit for update skip locked)
  returning m.id, m.phone, m.body, private.texting() ->> 'from';
end;
$$;

-- ---------- replies when someone texts in ----------
-- Sent right away (they just wrote to us), never to someone who replied STOP,
-- and the same kind of reply at most once in its window.
create or replace function private.queue_reply(p_template text, p_client uuid, p_phone text, p_appt uuid default null,
                                               p_window interval default interval '3 hours')
returns uuid language plpgsql security definer set search_path = '' as $$
declare body text; new_id uuid;
begin
  if not coalesce((private.texting() ->> 'enabled')::boolean, false) then return null; end if;
  if p_phone is null or not private.text_allowed(p_phone) then return null; end if;
  if exists (select 1 from public.messages m where m.phone = p_phone and m.direction = 'outgoing'
              and m.template = p_template and m.created_at > now() - p_window) then return null; end if;
  body := private.text_fill(p_template, p_appt, p_client);
  if body is null then return null; end if;
  insert into public.messages (client_id, appointment_id, direction, phone, body, template, status, send_after)
  values (p_client, p_appt, 'outgoing', p_phone, body, p_template, 'queued', now())
  returning id into new_id;
  perform private.kick_sender();
  return new_id;
end;
$$;

create or replace function public.texts_incoming(p_from text, p_body text, p_quo_id text, p_at timestamptz default now())
returns uuid language plpgsql security definer set search_path = '' as $$
declare cid uuid; v_phone text := private.e164(p_from); new_id uuid; word text := upper(btrim(coalesce(p_body, '')));
        c public.clients; nxt uuid;
begin
  if p_quo_id is not null and exists (select 1 from public.messages where quo_message_id = p_quo_id) then return null; end if;
  select * into c from public.clients
   where v_phone is not null and private.e164(clients.phone) = v_phone
   order by (status = 'active') desc, updated_at desc limit 1;
  cid := c.id;
  insert into public.messages (client_id, direction, phone, body, status, quo_message_id, created_at)
  values (cid, 'incoming', coalesce(v_phone, p_from), coalesce(p_body, ''), 'received', p_quo_id, coalesce(p_at, now()))
  returning id into new_id;

  if cid is not null and word in ('STOP', 'STOPALL', 'UNSUBSCRIBE', 'CANCEL TEXTS', 'END', 'QUIT') then
    update public.clients set text_consent = false, text_stopped_at = now() where id = cid;
    update public.messages set status = 'cancelled', error = 'Client replied STOP' where client_id = cid and status = 'queued';
    return new_id;
  elsif cid is not null and word in ('START', 'UNSTOP') then
    update public.clients set text_consent = true, text_stopped_at = null where id = cid and text_stopped_at is not null;
    return new_id;
  end if;
  if c.text_stopped_at is not null then return new_id; end if;

  -- Their next booked visit (within 2 weeks), for "C"
  select ap.id into nxt from public.appointments ap
   where ap.client_id = cid and ap.status = 'booked' and ap.starts_at > now() and ap.starts_at < now() + interval '14 days'
   order by ap.starts_at limit 1;

  if cid is null then
    perform private.queue_reply('new_number', null, v_phone, null, interval '30 days');
  elsif word in ('C', 'CONFIRM', 'CONFIRMED', 'CONFIRMING', 'Y', '👍') and nxt is not null then
    perform private.queue_reply('confirmed', cid, v_phone, nxt, interval '1 hour');
  elsif word ~ '^(X|CANCEL|CHANGE|MOVE|RESCHEDULE)( (PLEASE|PLS|IT|MY APPOINTMENT|APPOINTMENT))?[.!]*$' then
    perform private.queue_reply('change', cid, v_phone, null, interval '1 hour');
  elsif private.is_open_at(now()) then
    perform private.queue_reply('busy', cid, v_phone, null, interval '3 hours');
  else
    perform private.queue_reply('after_hours', cid, v_phone, null, interval '12 hours');
  end if;
  return new_id;
end;
$$;

-- ---------- staff buttons ----------
-- See the exact words before sending.
create or replace function public.staff_preview_text(p_client uuid, p_template text, p_appt uuid default null, p_message text default null)
returns text language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  return private.text_fill(p_template, p_appt, p_client, p_message);
end;
$$;

-- Send a button text (ready, earlier, no_show, due_visit) with an optional detail (e.g. the earlier time).
create or replace function public.staff_send_template(p_client uuid, p_template text, p_appt uuid default null, p_message text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare body text; new_id uuid;
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  if p_template not in ('ready', 'earlier', 'no_show', 'due_visit', 'visit_notes') then raise exception 'Unknown message.'; end if;
  body := private.text_fill(p_template, p_appt, p_client, p_message);
  new_id := public.staff_send_text(p_client, body, null, p_appt);
  update public.messages set template = p_template where id = new_id;
  return new_id;
end;
$$;

-- Closed today: cancels every booked visit that day with no fee, and texts each client.
create or replace function public.staff_close_day(p_day date, p_reason text)
returns integer language plpgsql security definer set search_path = '' as $$
declare a record; n integer := 0; why text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  if why is null then raise exception 'Please give a short reason (e.g. snowstorm).'; end if;
  for a in select * from public.appointments
            where status = 'booked' and (starts_at at time zone 'America/Toronto')::date = p_day and starts_at > now() - interval '12 hours' loop
    update public.appointments set status = 'cancelled', cancelled_at = now(), cancel_reason = 'Salon closed: ' || why where id = a.id;
    perform private.queue_text('closed', a.id, a.client_id, now(), why);
    n := n + 1;
  end loop;
  return n;
end;
$$;

create or replace function public.staff_send_text(p_client uuid, p_body text default null, p_template text default null,
                                                  p_appt uuid default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare c public.clients; phone text; body text; new_id uuid;
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  select * into c from public.clients where id = p_client;
  if c.id is null then raise exception 'Client not found.'; end if;
  phone := private.e164(c.phone);
  if phone is null then raise exception 'This client has no usable mobile number.'; end if;
  if c.text_stopped_at is not null then raise exception 'This client replied STOP, so texts can''t be sent until they reply START.'; end if;
  if not private.text_allowed(phone) then raise exception 'Test mode is on: only test numbers can be texted. Go live in Texts first.'; end if;
  body := case when p_template is not null then private.text_fill(p_template, p_appt, p_client)
               else nullif(btrim(coalesce(p_body, '')), '') end;
  if body is null then raise exception 'Type a message first.'; end if;
  if not coalesce((private.texting() ->> 'enabled')::boolean, false) then
    raise exception 'Texting is paused. Switch it on in Texts first.';
  end if;
  insert into public.messages (client_id, appointment_id, direction, phone, body, template, status, send_after, created_by)
  values (p_client, p_appt, 'outgoing', phone, body,
          coalesce(p_template, 'typed'),
          'queued', now(), (select auth.uid()))
  returning id into new_id;
  perform private.kick_sender();
  return new_id;
end;
$$;

revoke all on function public.staff_preview_text(uuid, text, uuid, text), public.staff_send_template(uuid, text, uuid, text),
  public.staff_close_day(date, text) from public, anon;
grant execute on function public.staff_preview_text(uuid, text, uuid, text), public.staff_send_template(uuid, text, uuid, text),
  public.staff_close_day(date, text) to authenticated;
revoke all on function private.money_text(numeric), private.visit_subtotal(uuid), private.is_open_at(timestamptz),
  private.next_open_words(timestamptz), private.queue_reply(text, uuid, text, uuid, interval),
  private.refill_text(public.messages) from public;
