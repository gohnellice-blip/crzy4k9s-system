-- =====================================================================
-- Pawdrey stays out of conversations, and HUMAN turns it off (Ellice, Jan 1, 2027).
--
-- Plain English:
-- * When Shauntra or Ellice text someone themselves (staff screen or Quo app), that's a conversation. It lasts until a day
--   passes with no texts between them. Double texts, reminders and the helper's own replies don't end it.
-- * In a conversation the helper answers only a plain question of fact (address, hours, how to pay, when's my visit...).
--   Everything else waits for a person, with no automatic reply. C, X, and YES/NO to our own automatic texts still work.
-- * HUMAN (or "stop the auto helper") turns the helper off for that number until they text HELPER. Staff can switch it too.
--   STOP and START work as before, and appointment reminders still go out.
-- * New gentle reply for serious illness or a goodbye coming. New first-message note.
-- * A second text the helper can't answer no longer gets a second "passed it on".
-- No prices, fees or bookings change, and merging texts nobody. Safe to run twice. Undo: see the end of this file.
-- =====================================================================

create table if not exists public.helper_off (
  phone text primary key,
  set_by text not null default 'client' check (set_by in ('client', 'staff')),
  created_at timestamptz not null default now()
);
alter table public.helper_off enable row level security;
revoke all on public.helper_off from public, anon, authenticated;
comment on table public.helper_off is 'Numbers that asked for a person only: the texting helper never answers them. Reached through functions only.';

create or replace function private.helper_is_off(p_phone text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.helper_off o where o.phone = p_phone)
$$;

-- In a conversation with Shauntra or Ellice: they texted this number themselves, and no gap of a day since
-- (counting only their texts and the client's, never automatic ones).
create or replace function private.in_talk(p_phone text)
returns boolean language sql stable security definer set search_path = '' as $$
  with m as (
    select x.created_at as at, x.direction = 'outgoing' as ours from public.messages x
     where x.phone = p_phone and x.created_at > now() - interval '30 days'
       and (x.direction = 'incoming' or (x.template in ('typed', 'quo_app', 'manual') and x.status not in ('cancelled', 'skipped', 'draft', 'failed')))
  ), g as (
    select m.at, m.ours, coalesce(lead(m.at) over (order by m.at), greatest(now(), m.at)) - m.at > interval '24 hours' as quiet_after from m
  )
  select exists (select 1 from g where g.ours and g.at > coalesce((select max(q.at) from g q where q.quiet_after), '-infinity'::timestamptz))
$$;

-- "HUMAN", "human only", "stop the auto helper", "turn off pawdrey". (STOP by itself still stops all texts.)
create or replace function private.text_human_only(t text)
returns boolean language sql immutable set search_path = '' as $$
  select t !~ '\m(are|is) (you|this|it|pawdrey)\M.{0,10}\mhuman\M'
     and (t ~ '^(hi|hey|hello)?[,! ]*human\M(?! (hair|food|shampoo|grade|being))'
       or t ~ '\m(a|an actual|real|actual) human\M|\mhumans? (only|please)\M|\monly (a )?humans?\M|\m(text(ing|ed)?|say(ing)?|reply(ing)?) human\M'
       or t ~ '\m(stop|turn off|shut off|switch off|disable|remove|no|no more|quit)( with)?( the| this| your| that)? ((auto|automated|automatic)[- ]?(helper|assistant|bot|repl(y|ies)|responses?)|helper|bot|robot|chat ?bot|pawdrey|ai)\M'
       or t ~ '\m(turn|shut|switch) (the |this |your |that )?((auto|automated|automatic)[- ]?)?(helper|bot|robot|pawdrey|ai) off\M')
$$;

create or replace function private.text_helper_back(t text)
returns boolean language sql immutable set search_path = '' as $$
  select t ~ '^(please )?((turn|switch|bring|put) )?(back )?(on )?(the )?(auto(mated)? )?(helper|pawdrey)( back)?( on)?( please)?[.! ]*$' and t !~ '\m(off|stop)\M'
$$;

-- Serious illness, or a goodbye coming. Never a question about a past visit, and never an emergency (that keeps the vet line).
create or replace function private.text_gentle(t text)
returns boolean language sql immutable set search_path = '' as $$
  select t ~ ('\m(cancer|tumou?rs?|terminal(ly)?|palliative|hospice|euthan\w*|dying|end of life|quality of life)\M|\m((hurt|break)(s|ing)? my heart|heart ?-?broken|heartbreaking)\M'
         || '|\m(be|probably|likely|maybe) (her|his|their|my \w+''?s) (very )?last\M|\m(her|his|their) (very )?last (trip|visit|groom|bath|time|days?|weeks?)\M.{0,40}\m(with|before|ever)\M'
         || '|\m(she|he|they|it)(''?ll| will)? (won''?t|will not|might not|may not|not) (still )?be (here|around|with us)\M|\mif (she|he|they)(''?ll| will| is|''?s) (still )?be (here|around) (then|by then)\M'
         || '|\m(not|don''?t) (have |has )?(much|long) (time )?left\M|\msay(ing)? goodbye\M')
     and t !~ '\m(seizures?|collapsed?|breath\w*|chok\w*|unconscious|unresponsive|poison\w*|bleed\w*|emergency)\M'
$$;

-- A plain question of fact that needs nothing from the conversation around it. One sentence, not to Shauntra or Ellice by name.
create or replace function private.text_fact(t text)
returns text language plpgsql stable security definer set search_path = '' as $$
declare x text := btrim(regexp_replace(t, '^(hi|hey|hello)( there)?[,.! ]+', '')); q text;
begin
  if length(x) > 90 or x ~ '[.?!]+ +[a-z0-9]' or private.text_worry(x) or private.text_gentle(x) or private.text_loss(x)
     or x ~ '\m(ellice|shauntra|instead|then|earlier|later|sooner|still|sorry)\M' then return null; end if;
  if x ~ '^(hours|open hours|opening hours)\?+$' or x ~ '^(what are (your|the) (open |opening |business )?hours|what''?s your hours|when (are|do) you open|what (time|days) (do|are) you (open|close))\??$' then return 'hours'; end if;
  if x ~ '^(the )?address\?+$' or x ~ '^(what(''?s| is) (your|the) address|where are you located|where is (the|your) (salon|shop))( again)?\??$' then return 'address'; end if;
  if x ~ '^(how (can|do|should) (i|we) pay|(do|can) you (take|accept) (a )?(cards?|credit( cards?)?|debit|visa|mastercard|amex|cash|interac|che(que|ck)s?|tap|apple pay|e-?transfers?))( you)?\??$' then return 'payment'; end if;
  if x ~ '^(so )?((when|what time|what day)(''?s| is) (my|our) (next )?(appointment|visit|groom)|when am i booked|do i have an appointment( booked)?)( again)?\??$' then return 'next_visit'; end if;
  if x !~ '\?$' and x !~ '^(what|when|where|how|do|does|can|could|should|is|are|which)\M' then return null; end if;
  q := private.text_question(x);
  if q in ('faq_signin', 'faq_bring', 'faq_teeth', 'faq_glands', 'faq_vaccines', 'faq_often', 'faq_nails_often', 'faq_meds', 'faq_sedate', 'faq_catbath', 'faq_stay', 'faq_puppy')
     and private.helper_text(q) is not null then return q; end if;
  return null;
end;
$$;

-- Staff: which clients have the helper off, and switching it for one client.
create or replace function public.staff_helper_off(p_client uuid default null, p_off boolean default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare ph text;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if p_client is not null and p_off is not null then
    select private.e164(phone) into ph from public.clients where id = p_client;
    if ph is null then return jsonb_build_object('ok', false, 'message', 'This client has no usable mobile number.'); end if;
    if p_off then
      insert into public.helper_off (phone, set_by) values (ph, 'staff') on conflict (phone) do nothing;
      delete from public.text_sessions where phone = ph and kind not in ('staff', 'human');
    else
      delete from public.helper_off where phone = ph;
    end if;
  end if;
  return jsonb_build_object('ok', true, 'off', coalesce((select jsonb_agg(c.id) from public.clients c join public.helper_off o on o.phone = private.e164(c.phone)), '[]'::jsonb));
end;
$$;
revoke all on function public.staff_helper_off(uuid, boolean) from public, anon;
grant execute on function public.staff_helper_off(uuid, boolean) to authenticated;
revoke all on function private.helper_is_off(text), private.in_talk(text), private.text_fact(text) from public, anon, authenticated;

drop function if exists private.text_loss_told(public.clients, text, text);
CREATE OR REPLACE FUNCTION private.helper_text(p_key text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select replace(replace(value ->> p_key, '{name}', coalesce(nullif(value ->> 'name', ''), 'Automated helper')), '{helper}', case when coalesce(value ->> 'name', '') = '' then 'Automated helper' else (value ->> 'name') || ', automated helper' end)
    from public.app_settings where key = 'helper_templates'
$function$;

CREATE OR REPLACE FUNCTION private.helper_reply(p_key text, c clients, p_phone text, p_vars jsonb DEFAULT '{}'::jsonb, p_footer boolean DEFAULT true)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare body text; k text; s jsonb := private.texting(); new_id uuid; cv uuid; known boolean; nm text; who text;
begin
  if p_key not in ('human_off', 'helper_back') and private.helper_is_off(p_phone) then return null; end if;   -- they asked for a person
  if p_key = 'late' and c.id is not null then
    select v.appointment_id into cv from public.care_visits v join public.appointments a on a.id = v.appointment_id
     where a.client_id = c.id and a.status = 'booked' and a.starts_at between now() - interval '2 hours' and now() + interval '3 hours'
     order by abs(extract(epoch from a.starts_at - now())) limit 1;
    if cv is not null then
      update public.care_visits v set late_told_at = coalesce(v.late_told_at, now())
        from public.appointments a where a.id = v.appointment_id and v.appointment_id = cv and a.starts_at > now();
      if private.helper_text('late_care') is not null then p_key := 'late_care'; end if;
    end if;
  end if;
  if p_key = 'which_pet' and c.id is not null then
    p_vars := p_vars || jsonb_build_object('petlist', (select private.or_list(array_agg(p.name order by x.n) || case when count(*) = 2 then 'both' else 'all of them' end)
                from unnest(private.pet_list(c.id)) with ordinality x(id, n) join public.pets p on p.id = x.id));
  end if;
  body := private.helper_text(p_key);
  if body is null then return null; end if;
  if not coalesce((s ->> 'enabled')::boolean, false) or p_phone is null or not private.reply_allowed(p_phone) then return null; end if;
  -- Have we introduced ourselves in this conversation?
  known := exists (select 1 from public.messages m where m.phone = p_phone and m.direction = 'outgoing' and m.status not in ('cancelled', 'skipped', 'draft', 'failed')
                     and m.created_at > now() - interval '24 hours' and (m.template like 'helper\_%' or m.template in ('busy', 'after_hours', 'new_number')));
  nm := nullif(regexp_replace(coalesce(c.first_name, ''), '^TEST\s+', ''), '');
  body := replace(body, '{hi}', case when known then '' else 'Hi' || coalesce(' ' || nm, '') || '! ' end);
  body := replace(body, '{sure}', case when not known then 'Hi' || coalesce(' ' || nm, '') || '! ' when private.just_said(p_phone, 'Sure! ') then '' else 'Sure! ' end);
  body := replace(body, '{cf}', case when known or nm is null then '' else ', ' || nm end);
  for k in select jsonb_object_keys(p_vars) loop
    body := replace(body, '{' || k || '}', coalesce(p_vars ->> k, ''));
  end loop;
  body := replace(body, '{first}', coalesce(nullif(regexp_replace(coalesce(c.first_name, ''), '^TEST\s+', ''), ''), 'there'));
  body := replace(body, '{link}', coalesce(s ->> 'site', '') || case when c.link_code is not null then '?c=' || c.link_code else '' end);
  body := replace(body, '{booklink}', case when c.id is not null then 'Book anytime: ' || coalesce(s ->> 'site', '') || '?c=' || coalesce(c.link_code, '')
                                           else 'To get started: ' || coalesce(s ->> 'site', '') end);
  body := replace(body, '{when}', case when private.is_open_at(now()) then '' else ', ' || private.next_open_words(now()) end);
  if private.just_said(p_phone, 'Estimates are subject to change') then body := replace(body, ' Estimates are subject to change based on condition.', ''); end if;
  if p_key !~ '^(loss|gentle|human_off|helper_back|health|late|kind|confirmed|cancel|move|booked$|times|which|ask|menu)' then body := body || private.setup_line(c, p_phone, body); end if;
  -- The full note once per conversation, then just the name. The note says it's automated, can make mistakes, and how to turn it off.
  who := coalesce(nullif((select value ->> 'name' from public.app_settings where key = 'helper_templates'), ''), 'Automated helper');
  body := body || case when p_key = 'human_off' then ' - Crzy4k9s & Cats 2'
                       when known or p_key = 'gentle' or body ~ 'Text HUMAN' then ' - ' || who
                       when p_key = 'loss' then ' - ' || who || case when who = 'Automated helper' then '' else ', automated helper' end
                       when p_footer then coalesce(private.helper_text('footer'), '')
                       else coalesce(private.helper_text('footer_note'), '') end;
  insert into public.messages (client_id, direction, phone, body, template, status, send_after)
  values (c.id, 'outgoing', p_phone, body, 'helper_' || p_key, 'queued', now())
  returning id into new_id;
  perform private.kick_sender();
  return new_id;
end;
$function$;

CREATE OR REPLACE FUNCTION private.queue_reply(p_template text, p_client uuid, p_phone text, p_appt uuid DEFAULT NULL::uuid, p_window interval DEFAULT '03:00:00'::interval)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare body text; new_id uuid;
begin
  -- Pawdrey's own hellos stay out of a conversation with Shauntra or Ellice, and off when they asked for a person.
  if p_template in ('busy', 'after_hours', 'passed', 'new_number', 'unclear', 'missed_call')
     and (private.helper_is_off(p_phone) or private.in_talk(p_phone)) then return null; end if;
  if not coalesce((private.texting() ->> 'enabled')::boolean, false) then return null; end if;
  if p_phone is null or not private.reply_allowed(p_phone) then return null; end if;
  if exists (select 1 from public.messages m where m.phone = p_phone and m.direction = 'outgoing'
              and m.template = p_template and m.created_at > now() - p_window) then return null; end if;
  body := private.text_fill(p_template, p_appt, p_client);
  if body is null then return null; end if;
  body := replace(body, '{pet}', coalesce((select p.name from public.pets p where p.id = (private.pet_list(p_client))[1]), 'a visit'));
  if p_template in ('busy', 'after_hours', 'passed', 'missed_call') and p_client is not null then
    body := body || private.setup_line((select x from public.clients x where x.id = p_client), p_phone, body);
  end if;
  insert into public.messages (client_id, appointment_id, direction, phone, body, template, status, send_after)
  values (p_client, p_appt, 'outgoing', p_phone, body, p_template, 'queued', now())
  returning id into new_id;
  perform private.kick_sender();
  return new_id;
end;
$function$;

CREATE OR REPLACE FUNCTION private.text_loss_told(c clients, p_phone text, p_body text, p_quiet boolean DEFAULT false)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare note uuid;
begin
  if exists (select 1 from public.clients x join public.staff_notes n on n.id = x.loss_note_id where x.id = c.id and not n.done) then return true; end if;   -- already told: stay quiet
  if not p_quiet and private.helper_reply('loss', c, p_phone) is null then return false; end if;
  insert into public.staff_notes (author_id, to_id, body, urgent)
  values (null, null, left('💔 ' || btrim(c.first_name || ' ' || coalesce(c.last_name, '')) || ' texted: "' || left(p_body, 200)
    || '" Please reply yourselves and look at their booked visits. Automatic texts to them are paused until this note is ticked done.', 500), true)
  returning id into note;
  update public.clients set loss_note_id = note where id = c.id;
  update public.messages set status = 'cancelled', error = 'Paused: they told us a pet has died'
   where client_id = c.id and direction = 'outgoing' and status = 'queued' and private.pauses_for_loss(template) and template <> 'helper_loss';
  delete from public.text_sessions where phone = p_phone;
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
        c public.clients; eo public.earlier_offers; nxt uuid; rx text; quoted text; staffing boolean := false; handled boolean := false; human boolean; via_alt boolean := false; pickup boolean := false; care text; t text; rest text; cre text;
        off_ boolean := false; talk boolean := false; last_tpl text; quick boolean; fact text;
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
  if via_alt and (word in ('STOP', 'STOPALL', 'UNSUBSCRIBE', 'CANCEL TEXTS', 'END', 'QUIT') or private.text_optout(p_body)) then
    update public.clients set text_alt_on = false where id = cid;
    update public.messages set status = 'cancelled', error = 'Second number replied STOP' where phone = v_phone and status = 'queued';
    return new_id;
  end if;
  -- A "texts only" second number: their replies come to Shauntra and Ellice, nothing automatic.
  if via_alt and coalesce(c.text_alt_access, 'full') = 'texts_only' then return new_id; end if;

  if cid is not null and (word in ('STOP', 'STOPALL', 'UNSUBSCRIBE', 'CANCEL TEXTS', 'END', 'QUIT') or private.text_optout(p_body)) then
    update public.clients set text_consent = false, text_stopped_at = now() where id = cid;
    update public.messages set status = 'cancelled', error = 'Client replied STOP' where client_id = cid and status = 'queued';
    return new_id;
  elsif cid is not null and word in ('START', 'UNSTOP') then
    update public.clients set text_consent = true, text_stopped_at = null where id = cid and text_stopped_at is not null;
    return new_id;
  end if;
  if c.text_stopped_at is not null then return new_id; end if;
  if not coalesce((private.texting() ->> 'enabled')::boolean, false) then return new_id; end if;
  -- Someone we don't know: no reply to codes, automated texts, STOP (or after it), or a plain "thanks".
  if cid is null and (private.text_robot(p_body) or private.text_optout(p_body) or word in ('STOP', 'STOPALL', 'UNSUBSCRIBE', 'CANCEL TEXTS', 'END', 'QUIT', 'START', 'UNSTOP')
       or private.text_ack(private.text_normalize(p_body))
       or coalesce((select upper(btrim(m.body)) not in ('START', 'UNSTOP') from public.messages m where m.phone = v_phone and m.direction = 'incoming' and m.id <> new_id
                     and (upper(btrim(m.body)) in ('STOP', 'STOPALL', 'UNSUBSCRIBE', 'CANCEL TEXTS', 'END', 'QUIT', 'START', 'UNSTOP') or private.text_optout(m.body))
                    order by m.created_at desc limit 1), false)) then return new_id; end if;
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
  t := private.text_normalize(p_body);
  nxt := null;
  -- HUMAN turns the helper off for this number, until they ask for it back (Ellice, Jan 1).
  off_ := private.helper_is_off(v_phone);
  if not off_ and private.text_human_only(t) then
    perform private.helper_reply('human_off', c, v_phone, '{}'::jsonb, false);
    insert into public.helper_off (phone, set_by) values (v_phone, 'client') on conflict (phone) do nothing;
    delete from public.text_sessions where phone = v_phone;
    insert into public.staff_notes (author_id, to_id, body, urgent)
    values (null, null, left('🙋 ' || coalesce(nullif(btrim(concat_ws(' ', c.first_name, c.last_name)), ''), 'Someone new') || ' (' || v_phone
      || ') wants a person, not the helper: "' || left(p_body, 200) || '"', 500), false);
    return new_id;
  elsif off_ and private.text_helper_back(t) then
    delete from public.helper_off where phone = v_phone;
    perform private.helper_reply('helper_back', c, v_phone);
    return new_id;
  end if;
  -- Shauntra or Ellice are in a conversation with them (their own text, and no quiet day since), or the helper is off:
  -- only answers to our own automatic texts (C, X, YES, NO) and, in a conversation, plain facts get a reply.
  -- Everything else waits for a person, unread in Texts.
  talk := private.in_talk(v_phone);
  if off_ or talk then
    select m.template into last_tpl from public.messages m
     where m.phone = v_phone and m.direction = 'outgoing' and m.status not in ('cancelled', 'skipped', 'draft', 'failed')
     order by m.created_at desc limit 1;
    quick := word in ('C', 'CONFIRM', 'CONFIRMED', 'X')
      or (word ~ '^(YES|Y|YEP|YEAH|YES PLEASE|YES PLS|OK|OKAY|SURE|APPROVED?|👍|NO|N|NOPE|NO THANKS|NO THANK YOU|CONFIRMING)[.!]*$'
          and coalesce(last_tpl, '') in ('reminder_3day', 'moved', 'approved', 'new_estimate', 'earlier', 'care_offer', 'care_confirm_nudge', 'year_booked', 'year_confirm_reminder', 'year_final_notice'))
      or (talk and not off_ and exists (select 1 from public.text_sessions z where z.phone = v_phone and z.kind not in ('staff', 'human')
            and z.updated_at > now() - interval '3 hours') and coalesce(last_tpl, '') like 'helper\_%');
    if off_ and word = 'X' then
      perform private.queue_reply('change', cid, v_phone, null, interval '1 hour');
      return new_id;
    end if;
    if not quick then
      if cid is not null and private.text_loss(t) then
        begin perform private.text_loss_told(c, v_phone, p_body, true); exception when others then null; end;   -- the note and the pause, no reply
      elsif t ~ '\m(seizures?|collapsed?|(can''?t|cannot|not|trouble|struggling to|hard time) breath(e|ing)|chok(ed|ing)|unconscious|unresponsive|poison\w*|hit by a car|bleeding)\M' then
        insert into public.staff_notes (author_id, to_id, body, urgent)
        values (null, null, left('🚨 ' || coalesce(nullif(btrim(concat_ws(' ', c.first_name, c.last_name)), ''), 'Someone new') || ' (' || v_phone
          || ') may need help now (no automatic reply was sent): "' || left(p_body, 250) || '"', 500), true);
      elsif not off_ then
        fact := private.text_fact(t);
        begin
          if fact = 'next_visit' then
            if cid is not null then perform private.text_helper_core(c, v_phone, 'when is my next appointment'); end if;
          elsif fact is not null then
            perform private.helper_reply(fact, c, v_phone, jsonb_build_object('post', coalesce(private.texting() ->> 'site', 'https://app.crzy4k9s.ca/') || '?post=' || substr(fact, 5)));
          end if;
        exception when others then null;   -- never lose a message: a person sees it
        end;
      end if;
      return new_id;
    end if;
  end if;
  -- Shauntra or Ellice replied in the last 3 hours (Quo app or staff screen): the helper still answers questions
  -- (address, hours, times…), but never adds a text of its own ("hello", "passed along") while they're talking.
  staffing := exists (select 1 from public.text_sessions where phone = v_phone and kind = 'staff' and updated_at > now() - interval '3 hours') or talk or off_;
  -- The client asked for a person (HUMAN): we've been told; the helper still answers what it can.
  human := exists (select 1 from public.text_sessions where phone = v_phone and kind = 'human' and updated_at > now() - interval '3 hours');

  select ap.id into nxt from public.appointments ap
   where ap.client_id = cid and ap.status = 'booked' and ap.starts_at > now() and ap.starts_at < now() + interval '14 days'
   order by ap.starts_at limit 1;

  if cid is not null then
    begin
      if private.text_loss(t) then handled := private.text_loss_told(c, v_phone, p_body); end if;
      -- X, as clients have always answered a reminder (Dec 30).
      if not handled and not exists (select 1 from public.text_sessions where phone = v_phone and kind in ('offer', 'move_offer') and updated_at > now() - interval '3 hours') then
        handled := private.text_x(c, v_phone, t, least(coalesce(p_at, now()), now()));
      end if;
    exception when others then
      handled := false;   -- never lose a message: the usual replies take over
    end;
    if handled then return new_id; end if;
    -- Serious illness or a goodbye coming: a gentle line, and a person answers (Ellice, Jan 1).
    if private.text_gentle(t) and private.helper_reply('gentle', c, v_phone, '{}'::jsonb, false) is not null then
      insert into public.staff_notes (author_id, to_id, body, urgent)
      values (null, null, left('💛 ' || btrim(concat_ws(' ', c.first_name, c.last_name)) || ' needs a personal reply: "' || left(p_body, 300) || '"', 500), true);
      return new_id;
    end if;
    -- C with something added: "C thank you!" is a C; "C can I drop him off early?" confirms and passes the question on.
    cre := '^((yes|yep|ok|okay|reply)[,. ]+)*(c|confirm|confirmed|confirming)(?![''a-z])';
    if nxt is not null and (t ~ cre or (t ~ '(^|[ .!])c[.! ]*$' and t !~ '\?' and length(t) < 80))
       and not exists (select 1 from public.text_sessions where phone = v_phone and kind in ('offer', 'move_offer', 'which_pet', 'ask_day') and updated_at > now() - interval '3 hours') then
      rest := btrim(case when t ~ cre then regexp_replace(t, cre, '') else regexp_replace(t, 'c[.! ]*$', '') end, ' .,!-:');
      if private.text_manners(cid, rest) then
        word := 'C';
      elsif rest ~ '\m(cancel|reschedul\w*|re-schedul\w*|can''?t|cannot|won''?t|unable|instead)\M' then
        p_body := rest;   -- not a yes: cancelling or moving, or a person
      elsif not exists (select 1 from public.schedule_year_clients yc join public.schedule_drafts d on d.id = yc.draft_id
                         where yc.client_id = cid and d.status in ('publishing', 'published') and yc.confirmed_at is null and yc.released_at is null and yc.visits > 0) then
        if private.helper_reply('confirmed_note', c, v_phone, (select jsonb_build_object('what', case when p_body like '%?%' then 'question' else 'note' end,
             'pet', (select string_agg(distinct p.name, ' & ') from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = a.id),
             'day', trim(to_char(a.starts_at at time zone 'America/Toronto', 'FMDay, FMMonth FMDD')), 'time', lower(trim(to_char(a.starts_at at time zone 'America/Toronto', 'FMHH12:MI AM'))))
             from public.appointments a where a.id = nxt)) is not null then
          update public.care_visits set confirmed_at = coalesce(confirmed_at, now()) where appointment_id = nxt;
          return new_id;
        end if;
      end if;
    end if;
  end if;

  -- Cancelling by text (Ellice, Dec 29): we name the visit and any fee, and only a YES cancels it.
  if cid is not null then
    begin
      handled := private.text_cancel(c, v_phone, regexp_replace(p_body, '\m(family|work|personal|dental|dentist)\s+emergency\M|\memergency\M(?=\s+(root canal|dentist|dental|meeting|at work|appointment with my))', 'something', 'gi'), least(coalesce(p_at, now()), now()));
    exception when others then
      handled := false;   -- never lose a message: the usual replies take over
    end;
    if handled then return new_id; end if;
    -- Moving by text (Ellice, Dec 29): any fee is said first, and only their pick (and a YES to a fee) moves it.
    begin
      handled := private.text_move(c, v_phone, regexp_replace(p_body, '\m(family|work|personal|dental|dentist)\s+emergency\M|\memergency\M(?=\s+(root canal|dentist|dental|meeting|at work|appointment with my))', 'something', 'gi'), least(coalesce(p_at, now()), now()));
    exception when others then
      handled := false;
    end;
    if handled then return new_id; end if;
  end if;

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
  -- "Ok, see you then" after a reminder that asked for C: the same as C, for that visit only.
  if cid is not null and not staffing then
    select ap.id into eo.appointment_id from public.appointments ap
     where ap.client_id = cid and ap.status = 'booked' and ap.starts_at > now()
       and exists (select 1 from public.messages r where r.appointment_id = ap.id and r.phone = v_phone and r.direction = 'outgoing'
                    and r.template in ('reminder_3day', 'care_confirm_nudge') and r.status in ('sending', 'sent', 'delivered') and r.created_at > now() - interval '5 days'
                    and not exists (select 1 from public.messages x where x.phone = v_phone and x.direction = 'outgoing' and x.created_at > r.created_at
                                     and x.status not in ('cancelled', 'skipped', 'draft', 'failed')
                                     and coalesce(x.template, '') not in ('reminder_3day', 'care_confirm_nudge', 'reminder_1hr', 'quo_auto')))
     order by private.text_confirms(cid, ap.starts_at, p_body) desc, ap.starts_at limit 1;
    if eo.appointment_id is not null and private.text_confirms(cid, (select starts_at from public.appointments where id = eo.appointment_id), p_body) then
      perform private.queue_reply('confirmed', cid, v_phone, eo.appointment_id, interval '1 hour');
      return new_id;
    elsif eo.appointment_id is not null and t ~ '\m(see (you|ya|u)|be there)\M' and t !~ '\?' and t ~ '\d|\m(mon|tues|wednes|thurs|fri|satur|sun)day\M|\m(today|tonight|tomorrow)\M' then
      -- "See you Tuesday" when it's Monday: say when the visit is, and put it on the staff list.
      insert into public.helper_missed (message_id) values (new_id) on conflict (message_id) do nothing;
      if private.text_helper_core(c, v_phone, 'when is my next appointment') then return new_id; end if;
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

  -- They're telling Shauntra or Ellice something, not asking Pawdrey: no automatic reply.
  if staffing and t !~ '\?' and not private.text_worry(t)
     and t !~ '\m(how|what|when|where|(can|could|may) (i|you|we)|do you|are you|is there|book|cancel|reschedule|move|price|prices|cost|hours|address|call me|human|menu|help)\M' then return new_id; end if;
  begin
    handled := private.text_helper(c, v_phone, p_body);
  exception when others then
    handled := false;   -- the helper must never lose a message
  end;
  if handled then return new_id; end if;
  if staffing then return new_id; end if;   -- they're talking with Shauntra or Ellice: no extra text

  -- Never leave a client hanging: the "hello" once in a while, otherwise a short "passed along" (max every 3 h).
  if cid is null then
    if private.queue_reply('new_number', null, v_phone, null, interval '30 days') is null then
      perform private.queue_reply('passed', null, v_phone, null, interval '3 hours');
    end if;
  elsif human then
    perform private.queue_reply('passed', cid, v_phone, null, interval '3 hours');
  elsif t !~ '^(hi|hello|hey|hi there|hey there|hello there|hi again|good (morning|afternoon|evening))( (ladies|pawdrey|ellice|shauntra|guys))?[.!?👋 ]*$' then
    -- Something Pawdrey doesn't know: say so, once in a while; it's on their list and in Texts (Dec 30).
    if exists (select 1 from public.messages m where m.phone = v_phone and m.direction = 'outgoing' and m.template = 'helper_unknown' and m.created_at > now() - interval '3 hours') then
      null;   -- people often text twice: we've just said it's passed on
    else
      perform private.helper_reply('unknown', c, v_phone);
    end if;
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

revoke all on function private.text_loss_told(public.clients, text, text, boolean) from public, anon, authenticated;

update public.app_settings set value = value || jsonb_build_object(
  'footer', ' - {name}. I''m an automated helper and can make mistakes. Text HUMAN to turn me off and wait for Shauntra or Ellice.',
  'footer_note', ' - {helper}.',
  'human_off', 'Got it{cf}. The automated helper is off for you, and Shauntra or Ellice will reply as soon as they can. You''ll still get appointment reminders. Want the helper back? Text HELPER.',
  'helper_back', 'I''m back{cf}! What can I help with?',
  'gentle', 'I''m so sorry{cf}. I''m an automated helper, so I''ve passed this to Shauntra and Ellice to answer personally.',
  'faq_who', 'This is Crzy4k9s & Cats 2 in Holland Landing. I''m Pawdrey, an automated helper, not a person, and I can make mistakes. Text HUMAN to turn me off and wait for Shauntra or Ellice.',
  'faq_signin', 'Go to app.crzy4k9s.ca, type the email we have on file, and we''ll email you a code. If you don''t see it in a few minutes, check your junk folder. Still stuck, or not sure which email? Reply here and Shauntra or Ellice will help as soon as they can.')
 where key = 'helper_templates';
update public.app_settings set value = value || jsonb_build_object(
  'busy', 'Hi {first}! I''m Pawdrey, the automated helper at Crzy4k9s & Cats 2. We''re in the salon with pets right now. Tell me what you need in your own words, like "book {pet} next week" or "what time is my visit?" I can make mistakes. Text HUMAN to turn me off and wait for Shauntra or Ellice.',
  'after_hours', 'Hi {first}! I''m Pawdrey, the automated helper at Crzy4k9s & Cats 2. We''re away from the salon right now. Tell me what you need in your own words, like "book {pet} next week" or "what time is my visit?" I can make mistakes. Text HUMAN to turn me off and wait for Shauntra or Ellice.',
  'new_number', 'Hi! I''m Pawdrey, the automated helper at Crzy4k9s & Cats 2. New to us? Start here: {site} Or tell me what you need. I can make mistakes. Text HUMAN to turn me off and wait for Shauntra or Ellice.',
  'missed_call', 'Hi {first}! I''m Pawdrey, the automated helper at Crzy4k9s & Cats 2. Sorry we missed your call. Text me what you need and I''ll help if I can, or Shauntra or Ellice will call you back as soon as they can. I can make mistakes. Text HUMAN to turn me off.')
 where key = 'text_templates';

-- Undo: re-create helper_text, helper_reply, queue_reply, text_loss_told (3 arguments) and texts_incoming as they were just before
-- this file (20270102120000 / 20261230110000 and later), put back the old template values, then:
--   drop function public.staff_helper_off(uuid, boolean); drop table public.helper_off;
