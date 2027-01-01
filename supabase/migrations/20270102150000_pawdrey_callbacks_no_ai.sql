-- Pawdrey: call-backs with a time, and honest "no AI" wording (Ellice, Jan 1: "B with adjustments.. brief, warm, to the point";
-- Dec 30: "whena call is requested ask for ideal call back time frames"; "were in the salon or were away from the salon").
--   1. "Call me" asks when's best, both groomers get a note, and nothing is lost if the client goes quiet.
--   2. The endings and hellos say "no AI, just my training" instead of "still learning".
--   3. The hello says "in the salon with pets" / "away from the salon" instead of open or closed.
-- Fixed wording and rules only: no AI, no new subscription. Safe to run twice.
-- To undo: re-create private.text_helper and private.pawdrey_followups from 20261230110000/20261230120000 and put back the old template values.

CREATE OR REPLACE FUNCTION private.text_helper(c clients, p_phone text, p_body text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t text := private.text_normalize(p_body); s public.text_sessions; q text; ok boolean; bad text; site text := coalesce(private.texting() ->> 'site', 'https://app.crzy4k9s.ca/');
        hello text := '^(hi|hello|hey|hi there|hey there|hello there|hi again|good (morning|afternoon|evening))( (ladies|pawdrey|ellice|shauntra|guys))?[.!?👋 ]*$';
        win text; nm text; timeish text := '\m(morn[a-z]*|afternoon|evening|tonight|today|tomorrow|weekend|noon|lunch|anytime|any time|whenever|asap|after|before|between|(mon|tues|wednes|thurs|fri|satur|sun)day)\M|\d';
begin
  if c.id is not null then
    select * into s from public.text_sessions where phone = p_phone and client_id = c.id and updated_at > now() - interval '3 hours';
    nm := coalesce(nullif(btrim(coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, '')), ''), 'A client');
    -- They told us when to call (we just asked). Whatever they say, the ask reaches Shauntra and Ellice.
    if s.kind = 'callback' then
      if t ~ timeish and t !~ '\?' and length(t) <= 70 then win := btrim(regexp_replace(t, '["”“]', '', 'g'), ' .,!'); end if;
      insert into public.staff_notes (author_id, to_id, body, urgent)
      values (null, null, left('📞 ' || nm || ' (' || p_phone || ') asked for a call' || coalesce(', best ' || win, '')
        || ': "' || left(coalesce(s.data ->> 'asked', p_body), 160) || '"', 500), false);
      delete from public.text_sessions where phone = p_phone;
      if win is not null then
        return private.helper_reply('callback_set', c, p_phone, jsonb_build_object('window', win)) is not null;
      end if;
      s.kind := null;   -- not an answer to "when": the note is saved, and this text gets its usual reply below
    end if;
    -- Which pet? "All of them" is every pet; a number can't be a pet, so we ask again.
    if s.kind = 'which_pet' and t ~ '^(both|all|all (of them|\d|three|four)|everyone|either( one| of them)?|any( one| of them)?|whichever|whatever|(i )?don''?t (mind|care)|doesn''?t matter)( is fine| works)?( please)?[ .?!]*$' then
      perform private.text_ask(p_phone, c.id, 'which_pet', s.data || jsonb_build_object('pets', to_jsonb(private.pet_list(c.id))));
      return private.text_helper_core(c, p_phone, case when s.data ->> 'want' = 'price' then 'how much' else 'book' end);
    elsif s.kind = 'which_pet' and t ~ '^\d{1,2}[ .!)]*$' then
      return private.helper_reply('which_pet', c, p_phone) is not null;
    end if;
    -- "Menu", or another "hi" soon after we introduced ourselves
    if t ~ '^(menu|main menu|options|start over|help)[.!? ]*$'
       or (t ~ hello and s.kind is distinct from 'staff' and exists (select 1 from public.messages m where m.phone = p_phone and m.status not in ('cancelled', 'skipped', 'draft')
             and (m.template in ('busy', 'after_hours') or m.template like 'helper\_%') and m.created_at > now() - interval '3 hours')) then
      delete from public.text_sessions z where z.phone = p_phone and z.kind not in ('human', 'staff');
      return private.helper_reply('menu', c, p_phone) is not null;
    end if;
    -- "Can you call me?"
    if t ~ '\m(call|phone|ring) me\M|\mgive (me|us) a (call|ring)\M|\mcall (me |us )?back\M' and t !~ '\m(don''?t|do not|no need|didn''?t)\M' and t !~ '\mhuman\M' and not private.text_worry(t) then
      if t ~ timeish then
        insert into public.staff_notes (author_id, to_id, body, urgent)
        values (null, null, left('📞 ' || nm || ' (' || p_phone || ') asked for a call: "' || left(p_body, 160) || '"', 500), false);
        return private.helper_reply('callback_got', c, p_phone) is not null;
      end if;
      insert into public.text_sessions (phone, client_id, kind, data, updated_at)
      values (p_phone, c.id, 'callback', jsonb_build_object('asked', left(p_body, 200)), now())
      on conflict (phone) do update set client_id = excluded.client_id, kind = 'callback', data = excluded.data, updated_at = now();
      return private.helper_reply('callback_when', c, p_phone) is not null;
    end if;
  end if;

  q := private.text_question(t);
  if q is not null and private.helper_text(q) is not null then
    return private.helper_reply(q, c, p_phone, jsonb_build_object('post', site || '?post=' || substr(q, 5))) is not null;
  end if;

  begin
    if private.text_ack(t) and (s.phone is null or s.kind in ('staff', 'human')) then
      return true;   -- nothing to answer
    elsif t ~ '\m(away|out of town|on (vacation|holidays?))\M' and t !~ '\?|\m(book|move|cancel|reschedule|change|switch|can|could|need|want)\M' then
      ok := false;   -- telling us something: a person reads it
    elsif t ~ '^(so |and |hi,? |hello,? )?(are|is) (my|our|the) ([a-z]+ )?(visits?|appointments?|appts?|bookings?)\M.{0,25}\m(still|same|there|ok|okay)\M' then
      ok := private.text_helper_core(c, p_phone, 'when is my next appointment');
    else
      ok := private.text_helper_core(c, p_phone, p_body);
    end if;
  exception when others then
    ok := false; bad := left(sqlerrm, 300);   -- never lose a message: it goes to the list below and to a person
  end;
  if ok or (bad is null and private.text_ack(t)) then return true; end if;
  -- A past client who wants to come back: passed on, with their own link.
  if c.status = 'archived' and c.blocked_at is null and c.merged_into is null and bad is null and s.kind is distinct from 'staff' and not private.text_worry(t)
     and t ~ '\m(book|booking|appointment|appt|openings?|available|availability|come in|bring|get (him|her|them) in|groom(ed|ing)?|nails?|bath)\M' then
    return private.helper_reply('needs_details', c, p_phone, jsonb_build_object('pet', 'a visit')) is not null;
  end if;
  -- Kind words: thank them, nothing to sort out. Anything that might be a complaint, a question or a request goes to a person.
  if c.id is not null and bad is null and s.kind is distinct from 'staff' and t !~ '\?|\d' and not private.text_worry(t)
     and t !~ '\m(but|not|n''t|didn''?t|unhappy|disappoint\w*|upset|wrong|short|uneven|book|need|needs|want|wants|can|could|would|cancel|move|late|if|when|instead|too|refund|money)\M'
     and t ~ '\m(merry christmas|happy (new year|holidays?|easter|thanksgiving|birthday|valentine\w*|mother''?s day)|(you|you''?re|you are|you guys are|you both are) (the best|amazing|awesome|wonderful|great)|great job|(looks?|looked|smells?) (so |absolutely |really |just |very )?(great|amazing|beautiful|good|fantastic|cute|adorable|handsome|gorgeous|lovely|wonderful)|(love|loves|loved) (her|his|the|their|it|how)|so happy)\M' then
    return true;   -- kind words: no automatic reply
  end if;
  -- Not understood: on the staff list, unless it's only a hello or a yes/no, or Shauntra or Ellice are already talking with them.
  if (bad is not null or (t ~ '[a-z]{3}' and t !~ hello and t !~ '^(yes|no|nope|yep|yeah|confirm(ed)?)[.! ]*$'
       and not exists (select 1 from public.text_sessions z where z.phone = p_phone and z.kind in ('staff', 'human') and z.updated_at > now() - interval '3 hours'))) then
    insert into public.helper_missed (message_id, problem)
    select m.id, bad from public.messages m where m.phone = p_phone and m.direction = 'incoming' and m.body = p_body order by m.created_at desc limit 1
    on conflict (message_id) do nothing;
  end if;
  -- A bare "no", "lol", or a "yes" to the invite (it asked nothing): no automatic reply.
  if c.id is not null and bad is null and (t ~ '^(no|nope|nah|n|lol|haha+)[.! ]*$' or (t ~ '^(yes|yep|yeah|y)[.! ]*$' and (select m.template from public.messages m
       where m.phone = p_phone and m.direction = 'outgoing' and m.status not in ('cancelled', 'skipped', 'draft', 'failed') order by m.created_at desc limit 1) = 'heads_up')) then return true; end if;
  return false;
end;
$function$
;

CREATE OR REPLACE FUNCTION private.pawdrey_followups()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r record; n int := 0;
begin
  for r in select z.phone, z.kind, cl.first_name, cl.last_name, a.starts_at,
                  (select string_agg(distinct p.name, ' & ') from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = a.id) pets
             from public.text_sessions z join public.clients cl on cl.id = z.client_id
             join public.appointments a on a.id = coalesce(z.data ->> 'appt', z.data -> 'appts' ->> 0)::uuid
            where z.kind in ('cancel', 'cancel_which') and z.updated_at < now() - interval '3 hours' and a.status = 'booked' and a.starts_at > now()
            for update of z skip locked loop
    insert into public.staff_notes (author_id, to_id, body, urgent)
    values (null, null, left('Asked to cancel but didn''t answer Pawdrey: ' || btrim(r.first_name || ' ' || coalesce(r.last_name, '')) || ' · ' || coalesce(r.pets, 'pet') || ' · '
      || private.say_time(r.starts_at) || case when r.kind = 'cancel_which' then ' (or another visit)' else '' end || '. Still booked: please check with them.', 500), r.starts_at < now() + interval '48 hours');
    delete from public.text_sessions where phone = r.phone;
    n := n + 1;
  end loop;
  -- Asked for a call but never said when: the ask still reaches Shauntra and Ellice.
  for r in select z.phone, z.data ->> 'asked' as asked, cl.first_name, cl.last_name
             from public.text_sessions z join public.clients cl on cl.id = z.client_id
            where z.kind = 'callback' and z.updated_at < now() - interval '3 hours'
            for update of z skip locked loop
    insert into public.staff_notes (author_id, to_id, body, urgent)
    values (null, null, left('📞 ' || coalesce(nullif(btrim(coalesce(r.first_name, '') || ' ' || coalesce(r.last_name, '')), ''), 'A client') || ' (' || r.phone || ') asked for a call: "'
      || left(coalesce(r.asked, ''), 160) || '"', 500), false);
    delete from public.text_sessions where phone = r.phone;
    n := n + 1;
  end loop;
  return n;
end;
$function$
;

-- The wording (her pick Jan 1: B, made brief and warm; salon hello from Dec 30)
update public.app_settings set value = value || jsonb_build_object(
  'footer', ' - {helper} (no AI, just my training). If I miss something, ask for Shauntra or Ellice and they''ll reply as soon as they can.',
  'footer_note', ' - {helper} (no AI, just my training).',
  'callback_when', '{sure}When''s the best time to reach you? You can say "after 3 today" or "any morning".',
  'callback_set', 'Got it{cf}! Shauntra and Ellice will call you {window} if they can. If it''s faster, you can also text your question here.',
  'callback_got', 'Got it{cf}! I''ve passed this to Shauntra and Ellice, and they''ll call you when they''re free between pets. If it''s faster, you can also text your question here.')
where key = 'helper_templates';

update public.app_settings set value = value || jsonb_build_object(
  'busy', 'Hi {first}! I''m Pawdrey, the automated helper at Crzy4k9s & Cats 2. We''re in the salon with pets right now. Tell me what you need in your own words, like "book {pet} next week" or "what time is my visit?" If I can''t help, Shauntra or Ellice will reply as soon as they can. (I''m not AI, just trained, so I may miss something.)',
  'after_hours', 'Hi {first}! I''m Pawdrey, the automated helper at Crzy4k9s & Cats 2. We''re away from the salon right now. Tell me what you need in your own words, like "book {pet} next week" or "what time is my visit?" If I can''t help, Shauntra or Ellice will reply as soon as they can. (I''m not AI, just trained, so I may miss something.)',
  'new_number', 'Hi! I''m Pawdrey, the automated helper at Crzy4k9s & Cats 2. New to us? Start here: {site} Or tell us what you need, and Shauntra and Ellice will reply as soon as they can. (I''m not AI, just trained, so I may miss something.)')
where key = 'text_templates';
