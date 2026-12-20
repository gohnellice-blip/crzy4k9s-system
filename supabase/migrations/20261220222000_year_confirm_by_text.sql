-- Fable break-it test, round 3, finding M1 (Dec 20, Ellice: "yes to reply c for confirming").
--
-- Plain English: confirming next year's visits needed the client to sign in by email and finish the 5-minute setup
-- first (checked live read-only Dec 20: 150 regular households, none signed up yet). Now a reply of C to the text
-- confirms the year: they get the usual "visits for the year are confirmed" text, and staff see it as confirmed by the
-- client. If they also have a visit in the next 14 days, the same C confirms that visit too (its usual text).
-- The three year texts now say "or reply C". Everything else in texts_incoming is unchanged (copied from the newest
-- copy, 20261219021000_care_within_reach_clients.sql).
-- To undo: re-run texts_incoming from 20261219021000 and put back the three wordings from 20261220051700.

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

-- The year texts say a reply of C works too (only where the old wording is still in place).
update public.app_settings set value = value
  || case when value ->> 'year_booked' like '%Please look them over and tap Confirm, or move any%'
          then jsonb_build_object('year_booked', replace(value ->> 'year_booked', 'tap Confirm, or move any', 'tap Confirm (or reply C), or move any')) else '{}'::jsonb end
  || case when value ->> 'year_confirm_reminder' like '%Please tap Confirm, or move any%'
          then jsonb_build_object('year_confirm_reminder', replace(value ->> 'year_confirm_reminder', 'Please tap Confirm, or move any', 'Please tap Confirm (or reply C), or move any')) else '{}'::jsonb end
  || case when value ->> 'year_final_notice' like '%please tap Confirm (or move any%'
          then jsonb_build_object('year_final_notice', replace(value ->> 'year_final_notice', 'please tap Confirm (or move any', 'please reply C or tap Confirm (or move any')) else '{}'::jsonb end
 where key = 'text_templates';
