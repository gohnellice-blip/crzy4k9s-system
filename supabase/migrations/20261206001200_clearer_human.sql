-- Paste-in 77 (Dec 6, 2026): HUMAN never sounds like we're available right now (Ellice).
--  * The helper's sign-off and the "needs details" reply now say Shauntra and Ellice will GET BACK to you
--    as soon as they can (not "reply HUMAN and we'll help" / "reach Shauntra and Ellice").
--  * "needs details" no longer mentions HUMAN twice.
--  * tm -> tomorrow, td -> today.
--  * Phone "reactions" to our texts (e.g. '❓ to "…"', 'Liked "…"') are saved but don't get an automatic reply.

update public.app_settings
   set value = value || jsonb_build_object(
     'footer', ' (I''m an automated helper designed by Ellice, still being tested, so I may make mistakes. Reply HUMAN anytime and Shauntra or Ellice will get back to you as soon as they can.)',
     'needs_details', 'Hi {first}! To book {pet} by text, we need a few more details first. You can finish them here anytime: {link}')
 where key = 'helper_templates';

create or replace function private.text_normalize(p text) returns text
language plpgsql immutable set search_path = '' as $$
declare t text := lower(btrim(coalesce(p, '')));
begin
  t := replace(replace(t, '’', ''''), '‘', '''');
  t := regexp_replace(t, '\s+', ' ', 'g');
  -- days
  t := regexp_replace(t, '\m(tm|tmrw|tmrow|tmrrw|tmw|tmr|tmro|tmoro|tomoz|tomo|2morrow|2morow|2moro|2mrw|2mro|tomorow|tommorow|tommorrow|tomorro|tomrrow|tomrow|tomarrow|tommorrow|tom[a-z]{0,3}r+[a-z]{0,3}w)\M', 'tomorrow', 'g');
  t := regexp_replace(t, '\m(2day|tdy|tday|td|todya|toady)\M', 'today', 'g');
  t := regexp_replace(t, '\m(2nite|2night|tonite|tonigt)\M', 'tonight', 'g');
  t := regexp_replace(t, '\m(weds|wednes|wendsday|wensday|wednsday)\M', 'wednesday', 'g');
  t := regexp_replace(t, '\m(thur|thrs|thursd)\M', 'thursday', 'g');
  t := regexp_replace(t, '\m(tue|teus|tuseday|tuesay)\M', 'tuesday', 'g');
  t := regexp_replace(t, '\m(satur|saterday|sattuday)\M', 'saturday', 'g');
  t := regexp_replace(t, '\m(fryday|firday)\M', 'friday', 'g');
  t := regexp_replace(t, '\m(mon|mondy)\M', 'monday', 'g');
  t := regexp_replace(t, '\mnxt\M', 'next', 'g');
  -- words
  t := regexp_replace(t, '\mr u\M', 'are you', 'g');
  t := regexp_replace(t, '\mr\M', 'are', 'g');
  t := regexp_replace(t, '\mu\M', 'you', 'g');
  t := regexp_replace(t, '\m(ur|yr)\M', 'your', 'g');
  t := regexp_replace(t, '\m(pls|plz|pleas|pleeze)\M', 'please', 'g');
  t := regexp_replace(t, '\m(cn|cann)\M', 'can', 'g');
  t := regexp_replace(t, '\m(cud|cld|culd)\M', 'could', 'g');
  t := regexp_replace(t, '\m(avail|availble|availabe|avalible|avaliable|availabilty)\M', 'available', 'g');
  t := regexp_replace(t, '\m(apt|appt|apppt|appointmnt|appoinment|apointment)\M', 'appointment', 'g');
  t := regexp_replace(t, '\m(apts|appts|appointmnts|appoinments)\M', 'appointments', 'g');
  t := regexp_replace(t, '\m(nail trm|nails trim|nailtrim|nail trimm?)\M', 'nail trim', 'g');
  t := regexp_replace(t, '\m(grooom|groome|groomin)\M', 'groom', 'g');
  t := regexp_replace(t, '\m(wat|wut|wht)\M', 'what', 'g');
  t := regexp_replace(t, '\m(hw)\M', 'how', 'g');
  t := regexp_replace(t, '\m(hrs)\M', 'hours', 'g');
  t := regexp_replace(t, '\m(addy|adress|addres)\M', 'address', 'g');
  return t;
end;
$$;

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
  -- A reaction to one of our texts (e.g. '❓ to "…"', 'Liked "…"'): saved for us to see, no automatic reply.
  if btrim(coalesce(p_body, '')) ~* '^(\S{1,8}\s+to|liked|loved|laughed at|emphasi[sz]ed|disliked|questioned|reacted \S{1,8} to)\s+["“”'']' then
    return new_id;
  end if;
  -- Shauntra or Ellice is replying (Quo app or staff screen): the helper stays quiet for 3 hours.
  if exists (select 1 from public.text_sessions where phone = v_phone and kind = 'staff' and updated_at > now() - interval '3 hours') then
    return new_id;
  end if;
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
