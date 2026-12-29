-- Cancel a visit by text (Ellice, Dec 29: "i also wanna be able to cancel via text").
-- "Cancel" (or "can't make it") → we name the visit and say it's free, or the exact fee → YES cancels, NO keeps it.
-- After a cancel they can text a day for a new time, and hear by when to come in to keep their price.
-- Same rules and fee math as cancelling online. Wording lives in app_settings.helper_templates.

update public.app_settings set value = value || jsonb_build_object(
  'cancel_free',     'Hi {first}! {pet} is booked {when}. It''s FREE to cancel, as you''re giving at least 48 hours'' notice. Reply YES to cancel or NO to keep it. Rather move it? {link}',
  'cancel_fee',      'Hi {first}! {pet} is booked {when}. That''s less than {hours} hours'' notice, so a late-cancellation fee of {fee} (HST included) applies. It''s added to your next visit. Reply YES to cancel and accept the fee, or NO to keep it.',
  'cancel_courtesy', 'Hi {first}! {pet} is booked {when}. That''s less than 48 hours'' notice, but as a one-time courtesy the {fee} late-cancellation fee is waived. Reply YES to cancel or NO to keep it.',
  'cancel_pass',     'Hi {first}! {pet} is booked {when}. That''s less than 48 hours'' notice. Your Life Happens Pass covers the {fee} late-cancellation fee, so there''s nothing to pay. Reply YES to cancel and use your pass, or NO to keep it.',
  'cancel_nofee',    'Hi {first}! {pet} is booked {when}. There''s no further fee to cancel. Reply YES to cancel or NO to keep it.',
  'cancel_which',    'Which visit would you like to cancel, {first}? {options}. Reply {pick}. For a different one: {link}',
  'cancel_kept',     'No problem, {first}! {pet} is still booked {when}.',
  'cancel_done',     'Done, {first}. {pet}''s visit {when} is cancelled. {fee_line}{price_line}{rebook}',
  'cancel_fee_line', 'The {fee} fee is added to your next visit. ',
  'cancel_price',    'To keep {pet}''s current price, please rebook for {by} or sooner. Catch-up pricing applies after that. ',
  'cancel_rebook',   'Want a new time? Text me a day (e.g. "Tuesday") or pick one here: {link}',
  'cancel_rebook_many', 'Want a new time? Pick one here: {link}')
 where key = 'helper_templates';

-- One client cancel, online or by text: the cancel itself, then a note for the groomer(s) that a time opened.
create or replace function private.client_cancel(c public.clients, a public.appointments, p_fee numeric, p_told timestamptz, p_how text)
returns numeric language plpgsql security definer set search_path to '' as $function$
declare fee numeric; pets text; x uuid;
begin
  fee := private.cancel_core(a.id, p_fee, 'Cancelled ' || p_how || ' by client', p_told, true);
  select string_agg(distinct pp.name, ' & ') into pets
    from public.appointment_items i join public.pets pp on pp.id = i.pet_id where i.appointment_id = a.id;
  for x in select staff_id from public.appointment_staff where appointment_id = a.id loop
    insert into public.staff_notes (author_id, to_id, body)
    values (null, x, left('Cancelled ' || p_how || ': ' || btrim(coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, '')) || ' · ' || coalesce(pets, 'pet') || ' · '
      || to_char(a.starts_at at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM')
      || case when fee > 0 then ' · fee ' || private.money_text(fee) || ' added to their account' else ' · no fee' end, 500));
  end loop;
  return fee;
end;
$function$;

CREATE OR REPLACE FUNCTION public.site_cancel(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.clients := private.client_by_code(p ->> 'code'); a public.appointments; fee numeric;
        pets text; pet_ids jsonb;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if (p ->> 'acknowledged') is distinct from 'true' then return jsonb_build_object('ok', false, 'error', 'acknowledge'); end if;
  begin
    select * into a from public.appointments where id = (p ->> 'ticket')::uuid and client_id = c.id;
  exception when others then return jsonb_build_object('ok', false, 'error', 'noappointment');
  end;
  if a.id is null or a.status <> 'booked' or a.starts_at < now() then
    return jsonb_build_object('ok', false, 'error', 'noappointment');
  end if;
  begin
    fee := private.client_cancel(c, a, coalesce((p ->> 'fee')::numeric, -1), null, 'online');
  exception
    when others then
      if sqlerrm = 'fee_changed' then return jsonb_build_object('ok', false, 'error', 'fee_changed'); end if;
      if sqlerrm = 'not_cancellable' then return jsonb_build_object('ok', false, 'error', 'noappointment'); end if;
      raise;
  end;
  select string_agg(distinct pp.name, ' & '), coalesce(jsonb_agg(distinct pp.id), '[]'::jsonb) into pets, pet_ids
    from public.appointment_items i join public.pets pp on pp.id = i.pet_id where i.appointment_id = a.id;
  return jsonb_build_object('ok', true, 'fee', fee, 'pets', coalesce(pets, ''), 'pet_ids', pet_ids,
    'when', to_char(a.starts_at at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'));
end;
$function$;

-- "By when to keep the price" after a cancel. Null unless waiting past that day really raises the estimate,
-- and null when the pet is already booked again by then.
create or replace function private.keep_price_by(p_pet uuid)
returns date language plpgsql stable security definer set search_path to '' as $function$
declare last_visit date; by_day date; svc uuid := private.usual_service(p_pet);
begin
  if svc is null or private.estimate_held(p_pet) then return null; end if;
  select max(private.local_date(a.starts_at)) into last_visit
    from public.appointments a join public.appointment_items i on i.appointment_id = a.id
   where i.pet_id = p_pet and private.visit_happened(a);
  by_day := last_visit + 42 + 7;   -- the same day the price text gives
  if by_day is null or by_day <= private.local_date(now()) then return null; end if;
  if exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
              where i.pet_id = p_pet and a.status in ('booked', 'requested') and a.starts_at > now()
                and private.local_date(a.starts_at) <= by_day) then return null; end if;
  if coalesce(private.service_price(p_pet, svc, by_day + 1, private.days_late_for(p_pet, by_day + 1)), 0)
     <= coalesce(private.service_price(p_pet, svc, by_day, private.days_late_for(p_pet, by_day)), 0) then return null; end if;
  return by_day;
end;
$function$;

-- Ask before cancelling one visit: free, or the exact fee. Nothing is cancelled here.
create or replace function private.cancel_ask(c public.clients, p_phone text, p_appt uuid, p_told timestamptz)
returns boolean language plpgsql security definer set search_path to '' as $function$
declare a public.appointments; d jsonb; petname text; k text; sent uuid; owed numeric; hrs numeric;
begin
  select * into a from public.appointments where id = p_appt and client_id = c.id and status = 'booked' and starts_at > now();
  if a.id is null then return false; end if;
  d := private.fee_decision(a.id, 'cancel', p_told);
  hrs := (d ->> 'hours_notice')::numeric;
  -- A short-notice Care Within Reach change counts as a missed visit: their page or a person explains that.
  if hrs < 48 and exists (select 1 from public.care_visits v where v.appointment_id = a.id) then return false; end if;
  owed := (d ->> 'full_fee')::numeric;
  k := case when hrs >= 48 then 'cancel_free'
            when owed <= 0 then 'cancel_nofee'
            when (d ->> 'courtesy')::boolean then 'cancel_courtesy'
            when (d ->> 'pass_available')::boolean then 'cancel_pass'
            else 'cancel_fee' end;
  select string_agg(distinct p.name, ' & ') into petname from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = a.id;
  sent := private.helper_reply(k, c, p_phone, jsonb_build_object('pet', coalesce(petname, 'Your pet'), 'when', private.say_time(a.starts_at),
    'fee', private.money_text(owed), 'hours', case when hrs < 24 then '24' else '48' end));
  if sent is null then return false; end if;   -- they can't be texted: never leave a question they didn't see
  insert into public.text_sessions (phone, client_id, kind, data, updated_at)
  values (p_phone, c.id, 'cancel', jsonb_build_object('appt', a.id, 'told', p_told, 'ask', k,
            'fee', case when k in ('cancel_courtesy', 'cancel_pass') then 0 else owed end), now())
  on conflict (phone) do update set client_id = excluded.client_id, kind = 'cancel', data = excluded.data, updated_at = now();
  return true;
end;
$function$;

create or replace function private.text_cancel(c public.clients, p_phone text, p_body text, p_at timestamptz)
returns boolean language plpgsql security definer set search_path to '' as $function$
declare t text := private.text_normalize(p_body); s public.text_sessions; a public.appointments; fee numeric; petname text; pet_ids uuid[];
        ids uuid[]; opts text := ''; r record; n int := 0; day date; named uuid; by_day date; told timestamptz;
begin
  select * into s from public.text_sessions where phone = p_phone and client_id = c.id and kind in ('cancel', 'cancel_which')
     and updated_at > now() - interval '3 hours';
  -- We asked them something else since then: a YES or NO answers that.
  if s.phone is not null and exists (select 1 from public.messages m where m.phone = p_phone and m.direction = 'outgoing'
       and m.created_at > s.updated_at and m.template in ('new_estimate', 'earlier', 'care_offer', 'year_booked')) then
    s := null;
  end if;

  if s.kind = 'cancel_which' and t ~ '^(#|option |number )?[1-3][.!)]*$' then
    told := (s.data ->> 'told')::timestamptz;
    return private.cancel_ask(c, p_phone, (s.data -> 'appts' ->> (substring(t from '[1-3]')::int - 1))::uuid, told);
  end if;

  if s.kind = 'cancel' then
    select * into a from public.appointments where id = (s.data ->> 'appt')::uuid;
    select string_agg(distinct p.name, ' & '), array_agg(distinct p.id) into petname, pet_ids
      from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = a.id;
    if t ~ '^(no|n|nope|no thanks|no thank you|keep it|no,? keep it|never ?mind|nvm)[.! ]*$' then
      delete from public.text_sessions where phone = p_phone;
      if a.status = 'booked' then
        perform private.helper_reply('cancel_kept', c, p_phone, jsonb_build_object('pet', petname, 'when', private.say_time(a.starts_at)), false);
        return true;
      end if;
      return false;
    end if;
    -- A fee needs a clear yes; "ok" or a thumbs-up is enough when nothing is charged.
    if t ~ '^(yes|y|yep|yeah|yes please|yes,? cancel( it)?( please)?)[.! ]*$'
       or (s.data ->> 'ask' <> 'cancel_fee' and t ~ '^(ok|okay|k|sure|please do|👍)[.! ]*$') then
      if a.status is distinct from 'booked' or a.starts_at <= now() then
        delete from public.text_sessions where phone = p_phone;
        return false;
      end if;
      told := (s.data ->> 'told')::timestamptz;
      begin
        fee := private.client_cancel(c, a, (s.data ->> 'fee')::numeric, told, 'by text');
      exception when others then
        if sqlerrm = 'fee_changed' then return private.cancel_ask(c, p_phone, a.id, told); end if;
        raise;
      end;
      -- The helper's own reply replaces the automatic "is cancelled" text.
      update public.messages set status = 'cancelled', error = 'Replaced by the text helper reply'
       where appointment_id = a.id and status = 'queued' and template = 'cancelled';
      delete from public.text_sessions where phone = p_phone;
      if cardinality(pet_ids) = 1 then
        by_day := private.keep_price_by(pet_ids[1]);
        insert into public.text_sessions (phone, client_id, kind, data, updated_at)
        values (p_phone, c.id, 'ask_day', jsonb_build_object('pet', pet_ids[1]), now());
      end if;
      perform private.helper_reply('cancel_done', c, p_phone, jsonb_build_object('pet', petname, 'when', private.say_time(a.starts_at),
        'fee_line', case when fee > 0 then replace(private.helper_text('cancel_fee_line'), '{fee}', private.money_text(fee)) else '' end,
        'price_line', case when by_day is not null then replace(replace(private.helper_text('cancel_price'), '{pet}', petname),
                                                                '{by}', trim(to_char(by_day, 'FMDay, FMMonth FMDD'))) else '' end,
        'rebook', private.helper_text(case when cardinality(pet_ids) = 1 then 'cancel_rebook' else 'cancel_rebook_many' end)), false);
      return true;
    end if;
  end if;

  -- Asking to cancel. Not: "any cancellations?", "is there a fee if I cancel?", "don't cancel", "cancel all" (their page does that).
  if t !~ '(\m(cancel|cancle|cancell)\M|\m(can''?t|cannot|can not|won''?t be able to|unable to) make (it|my|our|the|his|her|their)\M)' then return false; end if;
  if t ~ '\m(don''?t|do not|not|never|didn''?t|if|fee|fees|policy|charge|charged|how (much|late|do)|cancel texts?|all|everything|every)\M' then return false; end if;
  -- Health or behaviour worries always go to a person (same words as the helper).
  if t ~ '\m(sick|vomit|throw(ing)? up|bleed|blood|got cut|cut (him|her|them|it|his|her|their|my)self|nick|injur|hurt|limp|rash|infection|itch|scratch|lump|bite|bitten|bit (him|her|me|someone|my|a)|aggress|seizure|allerg|pain|emergenc|swell|swollen|breathing|collapse)' then return false; end if;

  day := private.parse_day(t);
  select p.id into named from public.pets p
   where p.client_id = c.id and p.merged_into is null
     and exists (select 1 from regexp_split_to_table(regexp_replace(lower(p.name), '^test\s+', ''), '\s*&\s*') w
                  where w <> '' and t ~ ('\m' || regexp_replace(w, '([^a-z0-9 ])', '\', 'g') || '\M'))
   order by length(p.name) desc limit 1;
  for r in select ap.id, ap.starts_at, (select string_agg(distinct p.name, ' & ') from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = ap.id) pets
             from public.appointments ap
            where ap.client_id = c.id and ap.status = 'booked' and ap.starts_at > now()
              and (day is null or private.local_date(ap.starts_at) = day)
              and (named is null or exists (select 1 from public.appointment_items i where i.appointment_id = ap.id and i.pet_id = named))
            order by ap.starts_at limit 3 loop
    n := n + 1; ids := ids || r.id;
    opts := opts || case when n > 1 then ', ' else '' end || n || ') ' || coalesce(r.pets, 'Visit') || ' ' || private.say_time(r.starts_at);
  end loop;
  if n = 0 then
    -- Nothing booked at all: say so. Something booked that doesn't match, or a request still waiting: the usual replies.
    if exists (select 1 from public.appointments ap where ap.client_id = c.id and ap.status in ('booked', 'requested') and ap.starts_at > now()) then return false; end if;
    return private.helper_reply('no_appt', c, p_phone, jsonb_build_object('pet', coalesce((select name from public.pets where id = named), 'my pet'))) is not null;
  elsif n = 1 then
    return private.cancel_ask(c, p_phone, ids[1], p_at);
  end if;
  if private.helper_reply('cancel_which', c, p_phone, jsonb_build_object('options', opts, 'pick', case n when 2 then '1 or 2' else '1, 2 or 3' end)) is null then return false; end if;
  insert into public.text_sessions (phone, client_id, kind, data, updated_at)
  values (p_phone, c.id, 'cancel_which', jsonb_build_object('appts', to_jsonb(ids), 'told', p_at), now())
  on conflict (phone) do update set client_id = excluded.client_id, kind = 'cancel_which', data = excluded.data, updated_at = now();
  return true;
end;
$function$;

CREATE OR REPLACE FUNCTION public.texts_incoming(p_from text, p_body text, p_quo_id text, p_at timestamp with time zone DEFAULT now())
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cid uuid; v_phone text := private.e164(p_from); new_id uuid; word text := upper(btrim(coalesce(p_body, '')));
        c public.clients; eo public.earlier_offers; nxt uuid; rx text; quoted text; staffing boolean := false; handled boolean := false; human boolean; via_alt boolean := false; pickup boolean := false; care text;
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

  -- Cancelling by text (Ellice, Dec 29): we name the visit and any fee, and only a YES cancels it.
  if cid is not null then
    begin
      handled := private.text_cancel(c, v_phone, p_body, least(coalesce(p_at, now()), now()));
    exception when others then
      handled := false;   -- never lose a message: the usual replies take over
    end;
    if handled then return new_id; end if;
  end if;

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
  -- A Care Within Reach spot we offered: YES holds it for us to book, NO passes it to the next pet on the list.
  if cid is not null and word ~ '^(YES|Y|YEP|YEAH|YES PLEASE|YES PLS|OK|OKAY|SURE|👍|NO|N|NOPE|NO THANKS|NO THANK YOU)[.!]*$' then
    care := private.care_offer_answer(cid, word !~ '^(NO|N|NOPE|NO THANKS|NO THANK YOU)[.!]*$');
    if care = 'booked' then
      return new_id;   -- the usual "is booked" text follows by itself
    elsif care = 'accepted' then
      perform private.queue_reply('care_offer_yes', cid, v_phone, null, interval '10 minutes');
      return new_id;
    elsif care = 'gone' then
      perform private.queue_reply('care_offer_gone', cid, v_phone, null, interval '10 minutes');
      return new_id;
    elsif care = 'declined' then
      perform private.queue_reply('care_offer_no', cid, v_phone, null, interval '10 minutes');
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
  -- Next year's visits (Dec 20, Ellice: "yes to reply c for confirming"): C confirms the published year, with the
  -- usual thank-you text. A visit in the next 14 days is confirmed by the same C, as before.
  if cid is not null and word in ('C', 'CONFIRM', 'CONFIRMED', 'CONFIRMING', 'Y', '👍')
     and not exists (select 1 from public.text_sessions where phone = v_phone and kind = 'offer' and updated_at > now() - interval '3 hours')
     and exists (select 1 from public.schedule_year_clients yc join public.schedule_drafts d on d.id = yc.draft_id
                  where yc.client_id = cid and d.status in ('publishing', 'published') and yc.confirmed_at is null
                    and yc.released_at is null and yc.visits > 0) then
    update public.schedule_year_clients yc set confirmed_at = now(), confirmed_by = 'client'
      from public.schedule_drafts d
     where d.id = yc.draft_id and d.status in ('publishing', 'published') and yc.client_id = cid
       and yc.confirmed_at is null and yc.released_at is null;
    perform private.queue_reply('year_confirmed', cid, v_phone, null, interval '10 minutes');
    if nxt is not null then perform private.queue_reply('confirmed', cid, v_phone, nxt, interval '1 hour'); end if;
    return new_id;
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

revoke all on function private.client_cancel(public.clients, public.appointments, numeric, timestamptz, text) from public;
revoke all on function private.keep_price_by(uuid) from public;
revoke all on function private.cancel_ask(public.clients, text, uuid, timestamptz) from public;
revoke all on function private.text_cancel(public.clients, text, text, timestamptz) from public;
