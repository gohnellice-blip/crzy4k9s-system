-- Pawdrey, first real clients (Jan 1, 2027). Found by trying likely replies to the invite text on a private copy:
--   1. A client who hasn't finished signing in and texts a day was only sent a link. Now the text is passed on too.
--   2. "I can't sign in" / "the code never came" and "who is this?" get an answer.
--   3. "Unsubscribe please" / "remove me from your list" count as STOP.
--   4. "Are my visits still the same?" lists them; "I'll be away Feb 17" goes to a person; "rebook" means a new visit;
--      "family emergency, can we move it?" is a move, not a pet health worry.
--   5. No reply when there's nothing to answer (Ellice, Jan 1): thanks, good wishes, "ok", "see you then".
--   6. Everyone who texts in gets an answer (Ellice, Jan 1), also before they're invited and when they're new to us.
--      Test mode still stops every text Pawdrey or the system would START. Setting: texting.reply_all.
--      Sign-in codes, automated texts and links from unknown numbers, and STOP, get no reply.
--   7. Clients who haven't finished setting up get their link with the answer, once a day.
--   8. A missed call Quo didn't text back about gets a short text.
-- No price, fee or booking rule changes. Safe to run twice.

create or replace function private.text_optout(p_body text)
returns boolean language sql immutable set search_path to '' as $function$
  select coalesce(private.text_normalize(p_body) ~ '^(please )?(stop|unsubscribe)( me)?( please| (texting|messaging)( me)?| ((sending|these|the|your|all|me) )*(texts?|messages?))*[.! ]*$'
      or private.text_normalize(p_body) ~ '\m(unsubscribe me|(stop|quit) (texting|messaging) (me|us)|(stop|quit) sending (me|us)( \w+)? (texts?|messages?)|(take|remove) (me|us|my number) (off|from) (of )?(your|the|this|these|all)( \w+)? ?(list|lists|texts?|messages?))\M', false)
$function$;

-- New questions, checked before the others.
do $do$
declare d text := pg_get_functiondef('private.text_question(text)'::regprocedure);
        a text := '    when length(t) > 240 then null' || chr(10);
begin
  if d not like '%faq_signin%' then
    if position(a in d) = 0 then raise exception 'text_question has changed: update this migration'; end if;
    execute replace(d, a, a || $q$    when t ~ '\m(new|changed|different|update|change)\M.{0,20}\me-?mail\M' then null   -- a person updates it
    when t ~ '\m(can''?t|cannot|can not|couldn''?t|unable|won''?t let|how (do|can|to)|trouble|problem|trying|where)\M.{0,30}\m(sign(ing)?|log(ging)?) ?-?in\M'
         or t ~ '\m(no|never|not|didn''?t|haven''?t|hasn''?t|where)\M.{0,30}\mcode\M' or t ~ '\m(the|my|a|sign-?in) code (is |has |was |did )?(never|not|didn''?t|hasn''?t|doesn''?t|isn''?t|expired|wrong|invalid)\M'
         or t ~ '\m(what|which) (e-?mail|is my e-?mail)\M' or t ~ '\m(link|website|site|page)\M.{0,20}\m(not|isn''?t|doesn''?t|won''?t|didn''?t)\M.{0,12}\m(work(ing)?|load(ing)?|open(ing)?)\M' then 'faq_signin'
    when t ~ '\mwho (is|are) (this|you|pawdrey)\M|\mwho''?s (this|pawdrey)\M|\mwhat is (this number|pawdrey)\M' or t ~ '\m(is this|are you|is pawdrey) (an? )?(real|robot|bot|scam|legit|spam|ai|automated|person)\M' then 'faq_who'
$q$);
  end if;
end $do$;

-- Nothing to answer: every word is a thank-you, a good wish, an "ok" or a "see you".
create or replace function private.text_ack(t text)
returns boolean language sql immutable set search_path to '' as $function$
  select t !~ '\?|\d'
     and (t ~ '\m(thanks?|thank you|thx|ty|tysm|ok|okay|k|great|perfect|awesome|amazing|wonderful|cool|nice|lovely|yay|got it|will do|sounds good|all (good|set)|noted|see (you|ya|u)|you too|same to you|happy|merry|have a|appreciate|no (problem|worries)|welcome|looking forward|signed (in|up)|done|love|be there)\M'
          or t !~ '[a-z]')
     and regexp_replace(regexp_replace(t, '\m(thanks?|thank you|thx|tysm|ty|so|very|much|a lot|again|both|all|everyone|ladies|girls|guys|ellice|shauntra|pawdrey|hi|hello|hey|ok|okay|k|great|perfect|awesome|amazing|wonderful|excellent|fantastic|cool|nice|lovely|good|yay|yes|yep|yeah|sure|got|it|that|this|that''?s|it''?s|is|will|do|sounds|set|noted|done|see|you|ya|u|your|yours|too|then|soon|there|later|tomorrow|tonight|today|next|week|month|mon|tues|wednes|thurs|fri|satur|sun|monday|tuesday|wednesday|thursday|friday|saturday|sunday|same|to|and|the|family|families|happy|merry|new|year|years|xmas|christmas|holidays?|easter|thanksgiving|birthday|have|has|had|hope|a|an|day|night|evening|morning|afternoon|weekend|one|best|wishes|for|from|us|we|i|i''?m|we''?re|i''?ll|we''?ll|be|all of you|appreciate|no|problem|worries|you''?re|are|welcome|looking|forward|signed|in|up|just|love|loved|really|everything|info|information|update|letting|know|me|my|myself|of|with|at|on|as|well|care|take|safe|enjoy|wishing|blessed|healthy|xo+|haha+|lol)\M', '', 'g'), '[^a-z]', '', 'g') = ''
     and t !~ '\m(do you|are you|have you|can|could|let me know|no i|not|on my)\M'
     -- "ok Tuesday" answers a question about days; "see you Tuesday" doesn't.
     and not (t ~ '\m(mon|tues|wednes|thurs|fri|satur|sun)day\M|\m(today|tonight|tomorrow|next (week|month))\M'
          and t !~ '\m(see (you|ya|u)|be there|looking forward|have a|happy|will do|do (that|it)|thanks?|thank you)\M')
$function$;

-- Small rewordings before Pawdrey reads the text.
do $do$
declare d text := pg_get_functiondef('private.text_helper(public.clients, text, text)'::regprocedure);
        a text := '    ok := private.text_helper_core(c, p_phone, p_body);' || chr(10);
begin
  if d not like '%out of town%' then
    if position(a in d) = 0 then raise exception 'text_helper has changed: update this migration'; end if;
    execute replace(d, a, $q$    if private.text_ack(t) and (s.phone is null or s.kind in ('staff', 'human')) then
      return true;   -- nothing to answer
    elsif t ~ '\m(away|out of town|on (vacation|holidays?))\M' and t !~ '\?|\m(book|move|cancel|reschedule|change|switch|can|could|need|want)\M' then
      ok := false;   -- telling us something: a person reads it
    elsif t ~ '^(so |and |hi,? |hello,? )?(are|is) (my|our|the) ([a-z]+ )?(visits?|appointments?|appts?|bookings?)\M.{0,25}\m(still|same|there|ok|okay)\M' then
      ok := private.text_helper_core(c, p_phone, 'when is my next appointment');
    else
      ok := private.text_helper_core(c, p_phone, p_body);
    end if;
$q$);
  end if;
end $do$;
do $do$
declare d text := pg_get_functiondef('private.text_helper(public.clients, text, text)'::regprocedure);
        a text := '    return private.helper_reply(''kind'', c, p_phone) is not null;' || chr(10);
        b text := '    on conflict (message_id) do nothing;' || chr(10) || '  end if;' || chr(10) || '  return false;';
begin
  if d not like '%it asked nothing%' then
    if position(a in d) = 0 or position(b in d) = 0 or position('  -- Kind words: thank them' in d) = 0 then raise exception 'text_helper has changed: update this migration'; end if;
    d := replace(d, a, '    return true;   -- kind words: no automatic reply' || chr(10));
    d := replace(d, '  if ok then return true; end if;' || chr(10), '  if ok or (bad is null and private.text_ack(t)) then return true; end if;' || chr(10));
    d := replace(d, '  -- Kind words: thank them', $q$  -- A past client who wants to come back: passed on, with their own link.
  if c.status = 'archived' and c.blocked_at is null and c.merged_into is null and bad is null and s.kind is distinct from 'staff' and not private.text_worry(t)
     and t ~ '\m(book|booking|appointment|appt|openings?|available|availability|come in|bring|get (him|her|them) in|groom(ed|ing)?|nails?|bath)\M' then
    return private.helper_reply('needs_details', c, p_phone, jsonb_build_object('pet', 'a visit')) is not null;
  end if;
$q$ || '  -- Kind words: thank them');
    d := replace(d, b, $q$    on conflict (message_id) do nothing;
  end if;
  -- A bare "no", "lol", or a "yes" to the invite (it asked nothing): no automatic reply.
  if c.id is not null and bad is null and (t ~ '^(no|nope|nah|n|lol|haha+)[.! ]*$' or (t ~ '^(yes|yep|yeah|y)[.! ]*$' and (select m.template from public.messages m
       where m.phone = p_phone and m.direction = 'outgoing' and m.status not in ('cancelled', 'skipped', 'draft', 'failed') order by m.created_at desc limit 1) = 'heads_up')) then return true; end if;
  return false;$q$);
    execute d;
  end if;
end $do$;

-- "Rebook" is a new visit, even with another one on the calendar.
do $do$
declare d text := pg_get_functiondef('private.text_helper_core(public.clients, text, text)'::regprocedure);
        a text := ' and not exists (select 1 from public.appointments ap where ap.client_id = c.id and ap.status in (''booked'', ''requested'') and ap.starts_at > now()) then' || chr(10) || '      null;';
begin
  if position(a in d) > 0 then
    execute replace(d, a, ' then' || chr(10) || '      null;');
  elsif d !~ 'mrebook\\M'' and t !~ [^\n]* then\n      null;' then
    raise exception 'text_helper_core has changed: update this migration';
  end if;
end $do$;

-- "Do you take rabbits?" isn't about paying.
do $do$
declare d text := pg_get_functiondef('private.text_helper_core(public.clients, text, text)'::regprocedure);
begin
  if position('do you (take|accept)|' in d) > 0 then
    execute replace(d, 'do you (take|accept)|', 'do you (take|accept) .{0,25}\m(cards?|credit|debit|visa|mastercard|amex|cash|interac|che(que|ck)s?|tap|apple pay)\M|');
  elsif position('do you (take|accept) .{0,25}' in d) = 0 then raise exception 'text_helper_core has changed: update this migration'; end if;
end $do$;

-- STOP in a sentence, and "family emergency".
do $do$
declare d text := pg_get_functiondef('public.texts_incoming(text, text, text, timestamptz)'::regprocedure);
        w text := 'word in (''STOP'', ''STOPALL'', ''UNSUBSCRIBE'', ''CANCEL TEXTS'', ''END'', ''QUIT'')';
        calm text := $q$regexp_replace(p_body, '\m(family|work|personal|dental|dentist)\s+emergency\M|\memergency\M(?=\s+(root canal|dentist|dental|meeting|at work|appointment with my))', 'something', 'gi')$q$;
begin
  if d not like '%text_optout%' then
    if position(w in d) = 0 or d not like '%text_cancel(c, v_phone, p_body,%' or d not like '%text_move(c, v_phone, p_body,%' then
      raise exception 'texts_incoming has changed: update this migration';
    end if;
    d := replace(d, w, '(' || w || ' or private.text_optout(p_body))');
    d := replace(d, 'text_cancel(c, v_phone, p_body,', 'text_cancel(c, v_phone, ' || calm || ',');
    d := replace(d, 'text_move(c, v_phone, p_body,', 'text_move(c, v_phone, ' || calm || ',');
    execute d;
  end if;
end $do$;

update public.app_settings set value = value || jsonb_build_object(
  'needs_details', '{hi}I''ve passed this to Shauntra and Ellice, and they''ll reply as soon as they can. Or, to book {pet} yourself anytime, sign in and finish your details here: {link}',
  'faq_signin', 'Go to app.crzy4k9s.ca, type the email we have on file, and we''ll email you a code. If you don''t see it in a few minutes, check your junk folder. Still stuck, or not sure which email? Text HUMAN and Shauntra or Ellice will help as soon as they can.',
  'faq_who', 'This is Crzy4k9s & Cats 2 in Holland Landing. I''m Pawdrey, the automated helper, not a person. Ask for Shauntra or Ellice anytime and they''ll reply as soon as they can.')
where key = 'helper_templates';

revoke all on function private.text_optout(text), private.text_ack(text) from public;

-- ===== Everyone who texts in gets an answer =====
create or replace function private.reply_allowed(p_phone text)
returns boolean language sql stable security definer set search_path to '' as $function$
  select private.text_allowed(p_phone)
      or (coalesce((private.texting() ->> 'reply_all')::boolean, false)
          and (exists (select 1 from public.messages m where m.phone = p_phone and m.direction = 'incoming' and m.created_at > now() - interval '24 hours')
            or exists (select 1 from public.calls k where k.phone = p_phone and k.called_at > now() - interval '1 hour')))
$function$;

-- Texts from an unknown number that want no answer: sign-in codes, automated texts, links, STOP.
create or replace function private.text_robot(p_body text)
returns boolean language sql immutable set search_path to '' as $function$
  select coalesce(p_body ~* '\m(verification|security|one[- ]time|passcode|password|otp)\M|\mcode\M.{0,40}\d{4,8}|\d{4,8}.{0,40}\mcode\M|(do not|don''?t) (reply|share)|no-?reply|\m(reply|text|send) "?stop\M|stop to (opt|end|unsub|cancel|quit)|msg ?(&|and) ?data|https?://', false)
$function$;

-- The link for a client who hasn't finished setting up: with an answer, once a day, never with bad news or a health worry.
create or replace function private.setup_line(c public.clients, p_phone text, p_body text)
returns text language plpgsql stable security definer set search_path to '' as $function$
begin
  if exists (select 1 from public.text_sessions z where z.phone = p_phone and z.kind = 'staff' and z.updated_at > now() - interval '3 hours') then return ''; end if;
  if c.id is null or c.link_code is null or c.blocked_at is not null or c.merged_into is not null or p_body ~ 'app\.crzy4k9s\.ca' or private.client_ready(c)
     or exists (select 1 from public.messages m where m.phone = p_phone and m.direction = 'outgoing' and m.created_at > now() - interval '24 hours'
                 and m.status not in ('cancelled', 'skipped', 'draft', 'failed') and m.body like '%?c=%'
                 and (m.template like 'helper\_%' or m.template in ('busy', 'after_hours', 'passed', 'missed_call'))) then return ''; end if;
  return ' To book or see your visits online, finish setting up here: ' || coalesce(private.texting() ->> 'site', '') || '?c=' || c.link_code;
end;
$function$;
revoke all on function private.reply_allowed(text), private.text_robot(text), private.setup_line(public.clients, text, text) from public;

do $do$
declare d text; f text; a text;
begin
  foreach f in array array['private.helper_reply(text, public.clients, text, jsonb, boolean)', 'private.queue_reply(text, uuid, text, uuid, interval)',
                           'public.staff_send_text(uuid, text, text, uuid)', 'public.texts_take_due(integer)'] loop
    d := pg_get_functiondef(f::regprocedure);
    if position('private.text_allowed(' in d) > 0 then
      execute replace(d, 'private.text_allowed(', 'private.reply_allowed(');
    elsif position('private.reply_allowed(' in d) = 0 then raise exception '% has changed: update this migration', f; end if;
  end loop;

  d := pg_get_functiondef('private.helper_reply(text, public.clients, text, jsonb, boolean)'::regprocedure);
  if d not like '%setup_line%' then
    a := '  -- The full note once per conversation';
    if position(a in d) = 0 then raise exception 'helper_reply has changed: update this migration'; end if;
    execute replace(d, a, $q$  if p_key !~ '^(loss|health|late|kind|confirmed|cancel|move|booked$|times|which|ask|menu)' then body := body || private.setup_line(c, p_phone, body); end if;
$q$ || a);
  end if;

  d := pg_get_functiondef('private.queue_reply(text, uuid, text, uuid, interval)'::regprocedure);
  if d not like '%setup_line%' then
    a := '  insert into public.messages (';
    if position(a in d) = 0 then raise exception 'queue_reply has changed: update this migration'; end if;
    execute replace(d, a, $q$  if p_template in ('busy', 'after_hours', 'passed', 'missed_call') and p_client is not null then
    body := body || private.setup_line((select x from public.clients x where x.id = p_client), p_phone, body);
  end if;
$q$ || a);
  end if;

  d := pg_get_functiondef('public.texts_incoming(text, text, text, timestamptz)'::regprocedure);
  if d not like '%text_robot%' then
    a := '  -- A phone "reaction"';
    if position(a in d) = 0 or position('''new_number'', null, v_phone, null, interval ''30 days'');' in d) = 0 then raise exception 'texts_incoming has changed: update this migration'; end if;
    d := replace(d, a, $q$  -- Someone we don't know: no reply to codes, automated texts, STOP (or after it), or a plain "thanks".
  if cid is null and (private.text_robot(p_body) or private.text_optout(p_body) or word in ('STOP', 'STOPALL', 'UNSUBSCRIBE', 'CANCEL TEXTS', 'END', 'QUIT', 'START', 'UNSTOP')
       or private.text_ack(private.text_normalize(p_body))
       or coalesce((select upper(btrim(m.body)) not in ('START', 'UNSTOP') from public.messages m where m.phone = v_phone and m.direction = 'incoming' and m.id <> new_id
                     and (upper(btrim(m.body)) in ('STOP', 'STOPALL', 'UNSUBSCRIBE', 'CANCEL TEXTS', 'END', 'QUIT', 'START', 'UNSTOP') or private.text_optout(m.body))
                    order by m.created_at desc limit 1), false)) then return new_id; end if;
$q$ || a);
    d := replace(d, '    perform private.queue_reply(''new_number'', null, v_phone, null, interval ''30 days'');',
      '    if private.queue_reply(''new_number'', null, v_phone, null, interval ''30 days'') is null then' || chr(10) ||
      '      perform private.queue_reply(''passed'', null, v_phone, null, interval ''3 hours'');' || chr(10) || '    end if;');
    execute d;
  end if;

  -- Missed calls: Quo texts back by itself, except when we've texted them lately. Then Pawdrey does, 2 minutes later.
  d := pg_get_functiondef('public.calls_incoming(text, text, text, timestamptz, text, text, integer)'::regprocedure);
  if d not like '%missed_call%' then
    a := '  return r.id;';
    if position(a in d) = 0 then raise exception 'calls_incoming has changed: update this migration'; end if;
    execute replace(d, a, $q$  if v_phone is not null and r.called_at > now() - interval '30 minutes' and c.text_stopped_at is null and c.blocked_at is null
     and not exists (select 1 from public.messages m where m.phone = v_phone and m.direction = 'outgoing' and m.template in ('quo_auto', 'quo_app', 'typed')
                      and m.created_at > r.called_at - interval '2 minutes') then
    declare mc uuid := private.queue_reply('missed_call', c.id, v_phone, null, interval '3 hours');
    begin update public.messages set send_after = now() + interval '2 minutes' where id = mc; end;
  end if;
$q$ || a);
  end if;
  d := pg_get_functiondef('public.texts_outgoing(text, text, text, timestamptz)'::regprocedure);
  if d not like '%missed_call%' then
    a := '  if not auto then' || chr(10);
    if position(a in d) = 0 then raise exception 'texts_outgoing has changed: update this migration'; end if;
    execute replace(d, a, $q$  update public.messages set status = 'cancelled', error = 'Already texted from Quo' where phone = v_phone and template = 'missed_call' and status = 'queued';
$q$ || a);
  end if;
end $do$;

update public.app_settings set value = value || jsonb_build_object('missed_call',
  'Hi {first}! I''m Pawdrey, the automated helper at Crzy4k9s & Cats 2. Sorry we missed your call. Text me what you need and I''ll help if I can, or Shauntra or Ellice will call you back as soon as they can.')
where key = 'text_templates' and not value ? 'missed_call';
update public.app_settings set value = value || '{"reply_all": true}' where key = 'texting' and not value ? 'reply_all';
