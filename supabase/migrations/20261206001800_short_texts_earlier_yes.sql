-- Paste-in 83 (Dec 6, 2026): shorter texts, "Reply C to confirm", earlier-time YES, new-estimate fix.
-- * Every text shortened (same meaning; estimate, late and no-show wording kept intact). The "hello" texts
--   (closed / with pets) stay in Ellice's own wording.
-- * Booked / moved / 3-day reminder texts now say "Reply C to confirm" (C already worked; now clients are told).
-- * Offer earlier time: staff pick a real open time; the client's YES moves them automatically (they get the
--   "moved" text) or, if it's gone, a short "just taken" text. Before, YES got no answer.
-- * New estimate: a price raised soon after booking was being treated as "what they agreed to" (15-minute
--   window), so no OK was asked. Now only the booking itself sets the agreed total.

update public.app_settings set value = value || '{"request_received": "Hi {first}! We got your request for {pets} on {day} at {time} and will confirm as soon as we can. {link} - Crzy4k9s & Cats 2. Reply STOP to opt out.", "approved": "Hi {first}! {pets} is booked {day} at {time} with {groomer}. Reply C to confirm. {link} - Crzy4k9s & Cats 2. Reply STOP to opt out.", "moved": "Hi {first}! {pets} is now booked {day} at {time} with {groomer}. Reply C to confirm. {link} - Crzy4k9s & Cats 2", "confirmed": "Confirmed, thanks {first}! See you and {pets} {day} at {time}. - Crzy4k9s & Cats 2", "reminder_3day": "Hi {first}! {pets} is booked {day} at {time} with {groomer}. Reply C to confirm. Need a change? Please tell us by {cutoff}: {link} - Crzy4k9s & Cats 2. Reply STOP to opt out.", "reminder_1hr": "See you and {pets} at {time}, {first}! 45 Grist Mill Rd, Unit 11. Running late? Text us before {time}. - Crzy4k9s & Cats 2", "declined": "Hi {first}, sorry, we can''t fit {pets} in {day} at {time}. {message}Please pick another time: {link} - Crzy4k9s & Cats 2. Reply STOP to opt out.", "cancelled": "Hi {first}, {pets}''s appointment {day} at {time} is cancelled. {fee_line}Rebook anytime: {link} - Crzy4k9s & Cats 2", "change": "No problem! Move or cancel here: {link} We need 48 hours'' notice to avoid a fee; your notice counts from this text. - Crzy4k9s & Cats 2", "closed": "Hi {first}, so sorry, we have to close today ({message}). {pets}''s {time} appointment is cancelled, no fee. Pick a new time: {link} - Crzy4k9s & Cats 2 ({calls})", "earlier": "Hi {first}! An earlier time opened for {pets}: {message}. Want it? Reply YES and we''ll move you. - Crzy4k9s & Cats 2", "earlier_taken": "Sorry {first}, that earlier time was just taken. {pets} stays booked {day} at {time}. We''ll text if another opens! - Crzy4k9s & Cats 2", "no_show": "Hi {first}, we missed {pets} today at {time} and hope all is okay. Per our policy, missed visits are charged 100% ({fee}), added to your next visit. Rebook anytime: {link} - Crzy4k9s & Cats 2", "ready": "Hi {first}! {pets} is ready for pickup! Total: {total} (incl. HST). e-Transfer to {pay_email}, or cash, credit or debit here (no Amex or Discover). - Crzy4k9s & Cats 2", "ready_pickup": "Hi {name}! {pets} is ready for pickup at 45 Grist Mill Rd, Unit 11. - Crzy4k9s & Cats 2", "visit_notes": "Hi {first}! {pets}''s visit notes are ready: {link}#screen-visits - Crzy4k9s & Cats 2", "due_visit": "Hi {first}! It''s been {weeks} weeks since {pets}''s last visit. Regular visits keep skin and coat on track. Book here: {link} - Crzy4k9s & Cats 2. Reply STOP to opt out.", "plan_saved": "Hi {first}! {pets} is booked through {plan_end} ({plan_count} visits). See or move any: {link} - Crzy4k9s & Cats 2. Reply STOP to opt out.", "new_estimate": "Hi {first}! After checking {pets} today: {message}New estimate: {new_total} + HST (was {old_total}). Reply YES to OK it, or NO and we''ll call you. - Crzy4k9s & Cats 2", "estimate_ok": "Thank you! We''ll carry on with {pets}''s visit. - Crzy4k9s & Cats 2", "estimate_no": "No problem. We''ve paused and will call you shortly. - Crzy4k9s & Cats 2 ({calls})", "passed": "Thanks, {first}! I''ve passed this to Shauntra and Ellice, and they''ll reply as soon as they can.", "unclear": "Sorry if that wasn''t clear, {first}! I''ve passed it to Shauntra and Ellice, and they''ll reply as soon as they can.", "new_number": "Hi! I''m the automated helper at Crzy4k9s & Cats 2. New to us? Start here: {site} Or tell us what you need, and Shauntra and Ellice will reply as soon as they can. (Still being tested!)", "vip_birthday": "Happy birthday, {message}🎂 Thank you for being one of our Very Important Pets! - Shauntra and Ellice, Crzy4k9s & Cats 2. Reply STOP to opt out."}'::jsonb where key = 'text_templates';
update public.app_settings set value = value || '{"footer": " (Automated helper, still being tested. Text HUMAN and Shauntra or Ellice will reply as soon as they can.)", "human": "Got it, {first}! Shauntra and Ellice will reply as soon as they can. Meanwhile, I can still help with open times, prices, your appointment, hours and address.", "handoff": "Thanks, {first}! I''ve passed this to Shauntra and Ellice, and they''ll reply as soon as they can.", "hours": "We''re by appointment only, usually weekdays, plus one Saturday a month for nail trims. Book or change anytime: {link}", "address": "45 Grist Mill Rd, Unit 11 (Grist Mill Plaza), East Gwillimbury (Holland Landing).", "late": "Thanks for the heads-up, {first}! We''ve told your groomer. Since you told us first, there''s no late fee if you''re here within 20 min. Over 20 min: $20 if we can still fit you in; if we can''t, it''s a late cancellation (50% of the visit). Drive safe!", "price": "Hi {first}! {pet}''s {service} estimate is {price} + HST if {pet} comes in by {by}; catch-up pricing after that. Estimates are subject to change based on condition.", "price_plain": "Hi {first}! {pet}''s {service} estimate is {price} + HST. Estimates are subject to change based on condition.", "price_late": "Hi {first}! {pet}''s {service} estimate is {price} + HST, including {timing} pricing since it''s been a while. Estimates are subject to change based on condition.", "price_booked": "Hi {first}! {pet}''s estimate for {day} is {price} + HST. Estimates are subject to change based on condition.", "price_unknown": "Hi {first}! We''d love to meet {pet} at a free consultation to give an estimate. Request one here: {link}", "times": "Hi {first}! Open times for {pet} on {day}: {options}. Reply {pick} to request one (we''ll confirm), or see more: {link}", "times_other": "Sorry {first}, {day} is full! Closest openings for {pet}: {options}. Reply {pick} to request one (we''ll confirm), or see more: {link}", "taken": "Sorry {first}, that time was just taken! Latest for {pet}: {options}. Reply {pick}, or see more: {link}", "no_times": "Hi {first}, I couldn''t find an opening for {pet} in the next two weeks, so I''ve passed this to Shauntra and Ellice. They''ll reply as soon as they can.", "ask_day": "Happy to check, {first}! Which day for {pet}? (e.g. \"Tuesday\" or \"Dec 8\")", "which_pet": "Happy to check, {first}! Which pet: {petlist}?", "next_appt": "Hi {first}! {pet}''s next appointment is {day} at {time} with {groomer}. Need a change? {link}", "pending_appt": "Hi {first}! {pet}''s request for {day} at {time} is waiting to be confirmed. We''ll be in touch as soon as we can.", "requested": "Got it, {first}! I''ve requested {pet} on {day} at {time}. We''ll confirm as soon as we can.", "no_appt": "Hi {first}! Nothing''s booked right now. Tell me a day (e.g. \"Can you see {pet} Tuesday?\") or see open times: {link}", "needs_details": "Hi {first}! To book {pet} by text, we need a few more details first: {link}", "in_care": "Hi {first}! {pet} is still with us until about {end}. We''ll text you when {pet}''s ready!", "payment": "We take e-Transfer (crzy4k9s@gmail.com), cash, credit and debit. Sorry, no Amex or Discover.", "cats": "Yes! Shauntra grooms cats, gently and force-free. {booklink}", "health": "Thanks for letting us know, {first}. I''ve passed this to Shauntra and Ellice. If it''s an emergency, please call your vet or the nearest emergency vet right away."}'::jsonb where key = 'helper_templates';

-- New estimate: only the booking itself (same transaction) sets what the client agreed to.
create or replace function private.set_agreed_total() returns trigger
language plpgsql security definer set search_path = '' as $$
declare appt uuid := coalesce(new.appointment_id, old.appointment_id);
begin
  update public.appointments set agreed_total = private.visit_subtotal(appt)
   where id = appt and created_at = now() and status in ('booked', 'requested')
     and not exists (select 1 from public.estimate_approvals e where e.appointment_id = appt);
  return null;
end;
$$;
revoke all on function private.set_agreed_total() from public;

-- Earlier-time offers.
create table if not exists public.earlier_offers (
  id             uuid primary key default gen_random_uuid(),
  appointment_id uuid not null references public.appointments (id) on delete cascade,
  client_id      uuid not null references public.clients (id) on delete cascade,
  old_start      timestamptz not null,
  new_start      timestamptz not null,
  status         text not null default 'offered' check (status in ('offered', 'accepted', 'taken', 'replaced')),
  offered_by     uuid references public.staff (id),
  offered_at     timestamptz not null default now(),
  answered_at    timestamptz
);
alter table public.earlier_offers enable row level security;
drop policy if exists earlier_offers_staff_read on public.earlier_offers;
create policy earlier_offers_staff_read on public.earlier_offers for select to authenticated using (private.is_staff());
revoke all on public.earlier_offers from anon;

-- Can this appointment move to p_start? (same checks as a staff move)
create or replace function private.slot_ok_for(p_appt uuid, p_start timestamptz) returns boolean
language plpgsql security definer set search_path = '' as $$
declare a public.appointments; cat boolean; cat_cat text; st uuid;
begin
  select * into a from public.appointments where id = p_appt and status = 'booked';
  if not found then return false; end if;
  select bool_or(p.species = 'cat'), max(s.category) into cat, cat_cat
    from public.appointment_items i left join public.pets p on p.id = i.pet_id left join public.services s on s.id = i.service_id
   where i.appointment_id = p_appt;
  for st in select staff_id from public.appointment_staff where appointment_id = p_appt loop
    perform private.check_slot(st, p_start, p_start + (a.ends_at - a.starts_at), coalesce(cat_cat, 'groom'), coalesce(cat, false), p_appt);
  end loop;
  return true;
exception when others then
  return false;
end;
$$;
revoke all on function private.slot_ok_for(uuid, timestamptz) from public;

-- Staff: preview (p_send false) or send (p_send true) an earlier-time offer for a real open time.
create or replace function public.staff_offer_earlier(p_appt uuid, p_start timestamptz, p_send boolean default false)
returns text language plpgsql security definer set search_path = '' as $$
declare a public.appointments; words text; body text; new_id uuid; err text;
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  select * into a from public.appointments where id = p_appt and status = 'booked';
  if not found then raise exception 'Only booked appointments can be offered an earlier time.'; end if;
  if p_start <= now() + interval '30 minutes' then raise exception 'That time has already passed (or is too soon).'; end if;
  if p_start >= a.starts_at then raise exception 'That time isn''t earlier than their appointment.'; end if;
  if not private.slot_ok_for(p_appt, p_start) then raise exception 'That time isn''t open any more.'; end if;
  words := trim(to_char(p_start at time zone 'America/Toronto', 'FMDay, FMMon FMDD "at" FMHH12:MI '))
           || lower(to_char(p_start at time zone 'America/Toronto', 'am'));
  body := private.text_fill('earlier', p_appt, a.client_id, words);
  if not p_send then return body; end if;
  update public.earlier_offers set status = 'replaced', answered_at = now() where appointment_id = p_appt and status = 'offered';
  insert into public.earlier_offers (appointment_id, client_id, old_start, new_start, offered_by)
  values (p_appt, a.client_id, a.starts_at, p_start, (select auth.uid()));
  new_id := public.staff_send_text(a.client_id, body, null, p_appt);
  update public.messages set template = 'earlier' where id = new_id;
  return body;
end;
$$;
revoke all on function public.staff_offer_earlier(uuid, timestamptz, boolean) from public, anon;
grant execute on function public.staff_offer_earlier(uuid, timestamptz, boolean) to authenticated;

-- Client said YES: move them if the time is still free and the appointment hasn't changed.
create or replace function private.earlier_accept(p_offer uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare o public.earlier_offers; a public.appointments;
begin
  select * into o from public.earlier_offers where id = p_offer and status = 'offered' for update;
  if not found then return false; end if;
  select * into a from public.appointments where id = o.appointment_id for update;
  if a.status <> 'booked' or a.starts_at <> o.old_start or o.new_start <= now() + interval '15 minutes'
     or not private.slot_ok_for(a.id, o.new_start) then
    update public.earlier_offers set status = 'taken', answered_at = now() where id = o.id;
    return false;
  end if;
  update public.appointments set starts_at = o.new_start, ends_at = o.new_start + (a.ends_at - a.starts_at) where id = a.id;
  update public.earlier_offers set status = 'accepted', answered_at = now() where id = o.id;
  return true;
end;
$$;
revoke all on function private.earlier_accept(uuid) from public;

create or replace function public.texts_incoming(p_from text, p_body text, p_quo_id text, p_at timestamp with time zone DEFAULT now())
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cid uuid; v_phone text := private.e164(p_from); new_id uuid; word text := upper(btrim(coalesce(p_body, '')));
        c public.clients; eo public.earlier_offers; nxt uuid; rx text; quoted text; staffing boolean := false; handled boolean := false; human boolean; via_alt boolean := false; pickup boolean := false;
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
  -- A phone "reaction" (e.g. 'Liked "…"', '👍 to "…"'): saved for us to see, no automatic reply.
  -- Except ❓ (a question): on their own text, we answer that text; on ours, they get a short "passed along".
  rx := btrim(regexp_replace(coalesce(p_body, ''), '[\u200B-\u200D\u2060\uFEFF]', '', 'g'));
  if rx ~* '^(\S{1,8}\s+to|liked|loved|laughed at|emphasi[sz]ed|disliked|questioned|reacted \S{1,8} to)\s+["“”'']' then
    if rx ~ '^(❓|❔|\?)\s+to\s' or rx ~* '^questioned\s' then
      quoted := btrim(coalesce(substring(rx from '["“”'']\s*(.*?)\s*["“”'']\s*$'), ''));
      if quoted <> '' and exists (select 1 from public.messages m where m.phone = v_phone and m.direction = 'incoming' and m.id <> new_id
                                    and btrim(m.body) = quoted and m.created_at > now() - interval '2 days') then
        p_body := quoted;
        word := upper(quoted);
      else
        if not staffing then perform private.queue_reply('unclear', cid, v_phone, null, interval '3 hours'); end if;
        return new_id;
      end if;
    else
      return new_id;
    end if;
  end if;
  -- Shauntra or Ellice replied in the last 3 hours (Quo app or staff screen): the helper still answers questions
  -- (address, hours, times…), but never adds a text of its own ("hello", "passed along") while they're talking.
  staffing := exists (select 1 from public.text_sessions where phone = v_phone and kind = 'staff' and updated_at > now() - interval '3 hours');
  -- The client asked for a person (HUMAN): we've been told; the helper still answers what it can.
  human := exists (select 1 from public.text_sessions where phone = v_phone and kind = 'human' and updated_at > now() - interval '3 hours');

  select ap.id into nxt from public.appointments ap
   where ap.client_id = cid and ap.status = 'booked' and ap.starts_at > now() and ap.starts_at < now() + interval '14 days'
   order by ap.starts_at limit 1;

  -- A new estimate waiting for their OK: YES approves it, NO passes it to us.
  if cid is not null and exists (select 1 from public.estimate_approvals e where e.client_id = cid and e.status = 'pending'
                                   and e.asked_at > now() - interval '2 days') then
    if word ~ '^(YES|Y|OK|OKAY|SURE|APPROVED?|SOUNDS GOOD|👍)[.!]*$' then
      nxt := private.estimate_answer(cid, true, 'Text YES from ' || v_phone);
      perform private.queue_reply('estimate_ok', cid, v_phone, nxt, interval '10 minutes');
      return new_id;
    elsif word ~ '^(NO|N|NOPE)[.!]*$' then
      nxt := private.estimate_answer(cid, false, 'Text NO from ' || v_phone);
      perform private.queue_reply('estimate_no', cid, v_phone, nxt, interval '10 minutes');
      return new_id;
    end if;
  end if;
  -- An earlier time we offered: YES moves them if it's still free (they get the "moved" text), otherwise "just taken".
  if cid is not null and word ~ '^(YES|Y|YEP|YEAH|YES PLEASE|YES PLS|OK|OKAY|SURE|👍)[.!]*$' then
    select * into eo from public.earlier_offers
     where client_id = cid and status = 'offered' and offered_at > now() - interval '2 days'
     order by offered_at desc limit 1;
    if found then
      if not private.earlier_accept(eo.id) then
        perform private.queue_reply('earlier_taken', cid, v_phone, eo.appointment_id, interval '10 minutes');
      end if;
      return new_id;
    end if;
  end if;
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
  if staffing then return new_id; end if;   -- they're talking with Shauntra or Ellice: no extra text

  -- Never leave a client hanging: the "hello" once in a while, otherwise a short "passed along" (max every 3 h).
  if cid is null then
    perform private.queue_reply('new_number', null, v_phone, null, interval '30 days');
  elsif human then
    perform private.queue_reply('passed', cid, v_phone, null, interval '3 hours');
  elsif private.is_open_at(now()) then
    if private.queue_reply('busy', cid, v_phone, null, interval '3 hours') is null then
      perform private.queue_reply('passed', cid, v_phone, null, interval '3 hours');
    end if;
  else
    if private.queue_reply('after_hours', cid, v_phone, null, interval '12 hours') is null then
      perform private.queue_reply('passed', cid, v_phone, null, interval '3 hours');
    end if;
  end if;
  return new_id;
end;
$function$;
