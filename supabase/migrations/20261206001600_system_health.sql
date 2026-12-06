-- Paste-in 81 (Dec 6, 2026):
-- RULE (Ellice): the helper ALWAYS answers questions, even right after Shauntra or Ellice replied; it never sends
-- a text of its own on top (no "hello"/"passed along" while they're talking).
-- And a red "Needs attention" box at the top of the staff screen when something is wrong,
-- so a problem never sits unnoticed (Ellice). Checked every minute while the staff screen is open.
--  * Texting is paused (no texts or reminders going out).
--  * Texts that failed to send in the last 2 days.
--  * Texts stuck waiting more than 20 minutes (the sender or its 5-minute timer is down).
--  * The 5-minute texting timer hasn't run in 20 minutes, or its last run failed.
--  * Client texts unread for more than a day.
--  * Client requests (bookings, cancels, call-backs) waiting more than a day.
create or replace function public.staff_system_health() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare out jsonb := '[]'::jsonb; n int; last_run timestamptz; last_status text;
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;

  if not coalesce((private.texting() ->> 'enabled')::boolean, false) then
    out := out || jsonb_build_object('text', 'Texting is paused: no texts or reminders are going out. Turn it back on in Texts.', 'go', 'texts');
  end if;

  select count(*) into n from public.messages
   where direction = 'outgoing' and status = 'failed' and coalesce(sent_at, send_after, created_at) > now() - interval '2 days';
  if n > 0 then
    out := out || jsonb_build_object('text', n || case when n = 1 then ' text' else ' texts' end
                   || ' didn''t send in the last 2 days. Open Texts to see why, then tap "Try again".', 'go', 'texts');
  end if;

  select count(*) into n from public.messages
   where direction = 'outgoing' and status in ('queued', 'sending') and send_after < now() - interval '20 minutes';
  if n > 0 then
    out := out || jsonb_build_object('text', n || case when n = 1 then ' text is' else ' texts are' end
                   || ' stuck waiting to send for over 20 minutes. Texting may be down: tell Claude, and phone any client who needs to hear from us today.', 'go', 'texts');
  end if;

  begin
    execute $q$select max(d.end_time), (array_agg(d.status order by d.end_time desc))[1]
                 from cron.job_run_details d join cron.job j on j.jobid = d.jobid
                where j.jobname = 'texts-every-5-min' and d.start_time > now() - interval '1 day'$q$
      into last_run, last_status;
    if last_run is null or last_run < now() - interval '20 minutes' then
      out := out || jsonb_build_object('text', 'The automatic texting timer hasn''t run in over 20 minutes, so reminders may not go out. Tell Claude.', 'go', null);
    elsif last_status = 'failed' then
      out := out || jsonb_build_object('text', 'The automatic texting timer''s last run failed. If this stays, tell Claude.', 'go', null);
    end if;
  exception when others then null;   -- no timer information here (e.g. the test database)
  end;

  select count(*) into n from public.messages
   where direction = 'incoming' and read_at is null and created_at < now() - interval '1 day';
  if n > 0 then
    out := out || jsonb_build_object('text', n || case when n = 1 then ' client text has' else ' client texts have' end
                   || ' been waiting more than a day for you to read it.', 'go', 'texts');
  end if;

  select count(*) into n from public.requests where status = 'pending' and created_at < now() - interval '1 day';
  if n > 0 then
    out := out || jsonb_build_object('text', n || case when n = 1 then ' client request has' else ' client requests have' end
                   || ' been waiting more than a day.', 'go', 'requests');
  end if;
  return out;
end;
$$;
revoke all on function public.staff_system_health() from public, anon;
grant execute on function public.staff_system_health() to authenticated;

create or replace function public.texts_incoming(p_from text, p_body text, p_quo_id text, p_at timestamp with time zone DEFAULT now())
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cid uuid; v_phone text := private.e164(p_from); new_id uuid; word text := upper(btrim(coalesce(p_body, '')));
        c public.clients; nxt uuid; rx text; quoted text; staffing boolean := false; handled boolean := false; human boolean; via_alt boolean := false; pickup boolean := false;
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
