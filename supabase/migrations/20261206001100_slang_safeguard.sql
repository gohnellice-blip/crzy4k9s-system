-- Paste-in 76 (Dec 6, 2026): typo/slang safeguard + nobody left hanging (Ellice).
--  * Texts are tidied before the helper reads them: shorthand, slang and common typos become plain words
--    (u -> you, ur -> your, pls -> please, tmrw/tmw/2moro/tomotrow -> tomorrow, 2day/tdy -> today, weds -> wednesday,
--    avail -> available, appt variants, nxt -> next...). The client's text is saved exactly as they sent it.
--  * "Can I come tmrw?" is a booking question (it was being read as "can I come pick up my pet?").
--    More ways of asking to come in are understood ("can we bring her Tuesday", "drop him off friday"...).
--  * Nobody is left hanging: when the helper can't answer and the "hello" was already sent (or they texted HUMAN),
--    they get a short "passed along" text (at most every 3 hours) instead of silence.

update public.app_settings
   set value = value || jsonb_build_object('passed',
     'Thanks, {first}! I''ve passed this along to Shauntra and Ellice, and they''ll reply as soon as they can. (I can also help with things like "Can you see my pup Tuesday?", prices, your next appointment, our hours or address.)')
 where key = 'text_templates';

create or replace function private.text_normalize(p text) returns text
language plpgsql immutable set search_path = '' as $$
declare t text := lower(btrim(coalesce(p, '')));
begin
  t := replace(replace(t, '’', ''''), '‘', '''');
  t := regexp_replace(t, '\s+', ' ', 'g');
  -- days
  t := regexp_replace(t, '\m(tmrw|tmrow|tmrrw|tmw|tmr|tmro|tmoro|tomoz|tomo|2morrow|2morow|2moro|2mrw|2mro|tomorow|tommorow|tommorrow|tomorro|tomrrow|tomrow|tomarrow|tommorrow|tom[a-z]{0,3}r+[a-z]{0,3}w)\M', 'tomorrow', 'g');
  t := regexp_replace(t, '\m(2day|tdy|tday|todya|toady)\M', 'today', 'g');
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
revoke all on function private.text_normalize(text) from public;

create or replace function private.text_helper(c public.clients, p_phone text, p_body text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare t text := private.text_normalize(p_body); s public.text_sessions; day date; pets record; npets int;
        pet_id uuid; petname text; petlist text; a public.appointments; svc public.services; price numeric; g text;
        late integer; last_visit date; booked_at timestamptz; pp uuid;
begin
  select * into s from public.text_sessions where phone = p_phone and updated_at > now() - interval '3 hours';

  -- "HUMAN" anywhere in the text (or asking for a person) pauses the helper for a day
  if t ~ '^(human|person|real person|staff)[.! ]*$' or t ~ '\mhuman\M' or t ~ '\m(talk|speak) to (a |someone|somebody|a real|ellice|shauntra|a person|a human)' then
    insert into public.text_sessions (phone, client_id, kind, updated_at) values (p_phone, c.id, 'human', now() + interval '21 hours')
    on conflict (phone) do update set kind = 'human', updated_at = now() + interval '21 hours';
    perform private.helper_reply('human', c, p_phone, '{}'::jsonb, false);
    return true;
  end if;

  -- Thanks / ok: no reply needed
  if t ~ '^(thanks|thank you|thx|ty|ok|okay|k|kk|great|perfect|sounds good|awesome|cool|see you|see ya)[.!😊🙂👍❤️💜 ]*$' or t ~ '^[👍❤️💜😊🙂🙏 ]+$' then
    return true;
  end if;

  -- Running late
  if c.id is not null and t ~ '\m(running late|run late|be late|i''?m late|im late|running behind|stuck in traffic|be there in|few min(ute)?s late|bit late|little late|late today|on (my|our) way)' then
    select * into a from public.appointments ap where ap.client_id = c.id and ap.status = 'booked'
       and ap.starts_at between now() - interval '2 hours' and now() + interval '3 hours' order by ap.starts_at limit 1;
    if a.id is not null then
      insert into public.staff_notes (author_id, to_id, body, urgent)
      select null, x.staff_id, left('🚗 ' || btrim(c.first_name || ' ' || coalesce(c.last_name, '')) || ' texted: "' || left(p_body, 200) || '" (booked ' ||
             lower(trim(to_char(a.starts_at at time zone 'America/Toronto', 'FMHH12:MI AM'))) || ')', 500), false
        from public.appointment_staff x where x.appointment_id = a.id;
      perform private.helper_reply('late', c, p_phone);
      return true;
    end if;
    return false;
  end if;

  -- Health or behaviour worries always go to a person
  if t ~ '\m(sick|vomit|throw(ing)? up|bleed|blood|cut|nick|injur|hurt|limp|rash|infection|itch|scratch|vet|lump|bite|bit|aggress|seizure|allerg|pain)' then
    return false;
  end if;

  -- Facts anyone can ask (new numbers too)
  if t ~ '^(your |what |ur )?(hours|open hours|opening hours)\??[.!?]*$' or t ~ '\m(what (are )?(your )?hours|are you open|when do you (open|close)|what time do you (open|close)|open (on|today|tomorrow|saturday|sunday))' then
    perform private.helper_reply('hours', c, p_phone); return true;
  end if;
  if t ~ '\m(where are you|your address|the address|located|location|directions|parking|where is the (salon|shop))' then
    perform private.helper_reply('address', c, p_phone); return true;
  end if;
  if t ~ '\m(how (can|do|should) i pay|do you (take|accept)|e-?transfer|payment)' then
    perform private.helper_reply('payment', c, p_phone); return true;
  end if;
  if t ~ '\mdo you (do|groom|take|see) cats\M' or t ~ '\mcat groom' then
    perform private.helper_reply('cats', c, p_phone); return true;
  end if;
  if c.id is null then return false; end if;

  -- Their pets
  select count(*) into npets from public.pets p where p.client_id = c.id and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat');
  select string_agg(p.name, ', ' order by p.name) into petlist from public.pets p where p.client_id = c.id and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat');
  select p.id, p.name into pet_id, petname from public.pets p
   where p.client_id = c.id and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat')
     and t ~ ('\m' || regexp_replace(lower(p.name), '([^a-z0-9 ])', '\\\1', 'g') || '\M')
   order by length(p.name) desc limit 1;
  if pet_id is null and npets = 1 then
    select p.id, p.name into pet_id, petname from public.pets p where p.client_id = c.id and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat');
  end if;

  -- Replying to an offer: "1", "2", "3"
  if s.kind = 'offer' and t ~ '^(#|option |number )?[1-3][.!)]*$' then
    perform private.helper_book(c, p_phone, s, substring(t from '[1-3]')::int);
    return true;
  end if;
  -- Answering "which pet?"
  if s.kind = 'which_pet' and pet_id is not null then
    day := nullif(s.data ->> 'day', '')::date;
    if day is null then
      insert into public.text_sessions (phone, client_id, kind, data, updated_at) values (p_phone, c.id, 'ask_day', jsonb_build_object('pet', pet_id), now())
      on conflict (phone) do update set kind = 'ask_day', data = excluded.data, updated_at = now();
      perform private.helper_reply('ask_day', c, p_phone, jsonb_build_object('pet', petname));
    else
      perform private.helper_offer(c, p_phone, pet_id, day);
    end if;
    return true;
  end if;
  -- Answering "which day?"
  if s.kind = 'ask_day' and private.parse_day(t) is not null then
    perform private.helper_offer(c, p_phone, coalesce(pet_id, (s.data ->> 'pet')::uuid), private.parse_day(t));
    return true;
  end if;

  -- Is my pet ready? / how's it going?
  -- (Not when they name another day: "can I come tomorrow?" is a booking question.)
  if t ~ '\m(ready|done yet|finished|how is (she|he|it|my)|how''?s (she|he|it|my)|how are (they|we)|can i (come|pick)|pick (him|her|them|up)|pickup)'
     and coalesce(private.parse_day(t), (now() at time zone 'America/Toronto')::date) = (now() at time zone 'America/Toronto')::date
     and not (t ~ '\mcan i come\M' and not exists (select 1 from public.appointments ap where ap.client_id = c.id and ap.status = 'booked'
              and (ap.starts_at at time zone 'America/Toronto')::date = (now() at time zone 'America/Toronto')::date)) then
    select * into a from public.appointments ap where ap.client_id = c.id and ap.status in ('booked', 'done')
       and (ap.starts_at at time zone 'America/Toronto')::date = (now() at time zone 'America/Toronto')::date and ap.starts_at <= now() + interval '30 minutes'
     order by ap.starts_at desc limit 1;
    if a.id is not null and a.status = 'booked' then
      select string_agg(distinct p.name, ' & ') into petname from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = a.id;
      perform private.helper_reply('in_care', c, p_phone, jsonb_build_object('pet', petname,
        'end', lower(trim(to_char(a.ends_at at time zone 'America/Toronto', 'FMHH12:MI AM')))));
      return true;
    end if;
    return false;   -- done / unclear: a person answers
  end if;

  -- When is my appointment?
  if t ~ '\m(when is my|when''?s my|what time is my|what time.{0,20}(appointment|appt)|my next|next (appointment|appt|visit|groom)|do i have an? (appointment|appt)|am i booked)' then
    select * into a from public.appointments ap where ap.client_id = c.id and ap.status in ('booked', 'requested') and ap.starts_at > now()
     order by ap.starts_at limit 1;
    if a.id is not null and a.status = 'requested' then
      select string_agg(distinct p.name, ' & ') into petname from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = a.id;
      perform private.helper_reply('pending_appt', c, p_phone, jsonb_build_object('pet', petname,
        'day', trim(to_char(a.starts_at at time zone 'America/Toronto', 'FMDay, FMMonth FMDD')),
        'time', lower(trim(to_char(a.starts_at at time zone 'America/Toronto', 'FMHH12:MI AM')))));
    elsif a.id is null then
      perform private.helper_reply('no_appt', c, p_phone, jsonb_build_object('pet', coalesce(petname, 'your pet')));
    else
      select string_agg(distinct p.name, ' & ') into petname from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = a.id;
      select string_agg(distinct st.display_name, ' & ') into g from public.appointment_staff x join public.staff st on st.id = x.staff_id where x.appointment_id = a.id;
      perform private.helper_reply('next_appt', c, p_phone, jsonb_build_object('pet', petname,
        'day', trim(to_char(a.starts_at at time zone 'America/Toronto', 'FMDay, FMMonth FMDD')),
        'time', lower(trim(to_char(a.starts_at at time zone 'America/Toronto', 'FMHH12:MI AM'))), 'groomer', coalesce(g, 'us')));
    end if;
    return true;
  end if;

  -- How much?
  if t ~ '\m(how much|price|cost|charge|what do you charge|rates?)\M' then
    if pet_id is null then return false; end if;
    pp := pet_id;
    if private.estimate_held(pp) then return false; end if;   -- estimate pending: Shauntra or Ellice answer
    -- Already booked: the estimate on that visit.
    select a2.starts_at, i.quoted_price into booked_at, price
      from public.appointments a2 join public.appointment_items i on i.appointment_id = a2.id
     where i.pet_id = pp and a2.status = 'booked' and a2.starts_at > now()
     order by a2.starts_at limit 1;
    if booked_at is not null then
      perform private.helper_reply('price_booked', c, p_phone, jsonb_build_object('pet', petname, 'price', private.money_text(price),
        'day', trim(to_char(booked_at at time zone 'America/Toronto', 'FMDay, FMMonth FMDD'))));
      return true;
    end if;
    select * into svc from public.services where id = private.usual_service(pet_id);
    if svc.id is null then
      perform private.helper_reply('price_unknown', c, p_phone, jsonb_build_object('pet', petname));
      return true;
    end if;
    late := private.days_late_for(pet_id, private.local_date(now()));
    price := private.price_for(pet_id, svc.id, late);
    select max(private.local_date(a2.starts_at)) into last_visit
      from public.appointments a2 join public.appointment_items i on i.appointment_id = a2.id
     where i.pet_id = pp and a2.status = 'done';
    if svc.category not in ('groom', 'bath_tidy') or last_visit is null then
      perform private.helper_reply('price_plain', c, p_phone, jsonb_build_object('pet', petname, 'service', svc.name, 'price', private.money_text(price)));
    elsif late >= 8 then
      perform private.helper_reply('price_late', c, p_phone, jsonb_build_object('pet', petname, 'service', svc.name, 'price', private.money_text(price),
        'timing', case when late > 28 then 'reset' else 'catch-up' end));
    else
      perform private.helper_reply('price', c, p_phone, jsonb_build_object('pet', petname, 'service', svc.name, 'price', private.money_text(price),
        'by', trim(to_char(last_visit + 42 + 7, 'FMMonth FMDD'))));
    end if;
    return true;
  end if;

  -- Can you see my pet (that day)?
  day := private.parse_day(t);
  if t ~ '\m(can you (see|take|fit|squeeze|get|do|groom|book)|could you (see|take|fit|squeeze|do)|do you have (any )?(room|space|openings?|availability|spots?|time)|any (openings?|availability|spots?|room|space)|available|availability|book|appointment|appt|come in|coming in|bring (him|her|them|my)|can (i|we) (come|bring|book|get|drop)|drop (him|her|them) off)'
     or (day is not null and t ~ '\m(come|coming|bring|drop|see|fit|squeeze|spots?|space|room|openings?|free|groom|grooming|nails?|bath|trim|haircut|tidy|in)\M') then
    if pet_id is null and npets = 0 then return false; end if;
    if pet_id is null then
      insert into public.text_sessions (phone, client_id, kind, data, updated_at)
      values (p_phone, c.id, 'which_pet', jsonb_build_object('day', day), now())
      on conflict (phone) do update set kind = 'which_pet', data = excluded.data, updated_at = now();
      perform private.helper_reply('which_pet', c, p_phone, jsonb_build_object('petlist', petlist));
      return true;
    end if;
    if day is null then
      insert into public.text_sessions (phone, client_id, kind, data, updated_at) values (p_phone, c.id, 'ask_day', jsonb_build_object('pet', pet_id), now())
      on conflict (phone) do update set kind = 'ask_day', data = excluded.data, updated_at = now();
      perform private.helper_reply('ask_day', c, p_phone, jsonb_build_object('pet', petname));
      return true;
    end if;
    perform private.helper_offer(c, p_phone, pet_id, day);
    return true;
  end if;
  return false;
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
