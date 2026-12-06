-- Paste-in 75 (Dec 6, 2026): the helper keeps helping after HUMAN (Ellice).
--  * HUMAN (or "human" in a text) tells Shauntra and Ellice, and the helper STILL answers what it can
--    (open times, prices, next appointment, hours, address). Anything it can't answer just waits for them
--    (no second "hello" text).
--  * The helper only goes quiet when Shauntra or Ellice actually reply (in the Quo app OR typed on the
--    staff Texts screen): quiet for 3 hours, so it never talks over them.
--  * Understands a bare "Hours?" and common "tomorrow" typos (tomotrow, tommorow, tmrw...).

update public.app_settings
   set value = value || jsonb_build_object('human',
     'No problem, {first}! I''ve let Shauntra and Ellice know, and they''ll reply as soon as they can. In the meantime, I can still help with open times, prices, your next appointment, our hours and address.')
 where key = 'helper_templates';

-- A text typed by Shauntra or Ellice (staff screen) pauses the helper for 3 hours once Quo delivers it.
create or replace function private.staff_replied(p_msg uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare m public.messages;
begin
  select * into m from public.messages where id = p_msg;
  if m.id is null or m.direction <> 'outgoing' or m.template is distinct from 'typed' or m.phone is null then return; end if;
  insert into public.text_sessions (phone, client_id, kind, data, updated_at)
  values (m.phone, m.client_id, 'staff', '{}'::jsonb, now())
  on conflict (phone) do update set kind = 'staff', client_id = excluded.client_id, data = '{}'::jsonb, updated_at = now();
end;
$$;
revoke all on function private.staff_replied(uuid) from public;

create or replace function private.parse_day(p text) returns date
language plpgsql stable set search_path = '' as $$
declare t text := lower(coalesce(p, '')); today date := (now() at time zone 'America/Toronto')::date;
        m text[]; mon int; dd int; wd int; d date; names text[] := array['sun','mon','tue','wed','thu','fri','sat'];
begin
  if t ~ '\m(today|tonight|this afternoon|this morning)\M' then return today; end if;
  if t ~ '\m(tomorrow|tmrw|tmr|tmrrw|tomorow|tommorow|tommorrow|2morrow|2moro|tom[a-z]{0,3}r+[a-z]{0,3}w)\M' then return today + 1; end if;
  -- "Dec 8", "December 8th", "8 Dec", "the 8th of December"
  m := regexp_match(t, '\m(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\.?\s+(\d{1,2})(st|nd|rd|th)?\M');
  if m is null then
    m := regexp_match(t, '\m(\d{1,2})(st|nd|rd|th)?\s+(of\s+)?(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\M');
    if m is not null then m := array[m[4], m[1]]; end if;
  end if;
  if m is not null then
    mon := array_position(array['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'], left(m[1], 3));
    dd := m[2]::int;
    begin
      d := make_date(extract(year from today)::int, mon, dd);
      if d < today then d := make_date(extract(year from today)::int + 1, mon, dd); end if;
      return d;
    exception when others then return null;
    end;
  end if;
  -- "the 8th"
  m := regexp_match(t, '\mthe\s+(\d{1,2})(st|nd|rd|th)\M');
  if m is not null then
    dd := m[1]::int;
    begin
      d := make_date(extract(year from today)::int, extract(month from today)::int, dd);
      if d < today then d := (d + interval '1 month')::date; end if;
      return d;
    exception when others then return null;
    end;
  end if;
  -- weekday names: the next one (today counts)
  m := regexp_match(t, '\m(sun|mon|tue|tues|wed|thu|thur|thurs|fri|sat)(day|nesday|rsday|urday|sday)?\M');
  if m is not null then
    wd := array_position(names, left(m[1], 3)) - 1;
    d := today + ((wd - extract(dow from today)::int + 7) % 7);
    if t ~ '\mnext\s+(sun|mon|tue|wed|thu|fri|sat)' and d - today < 7 and d <> today then null; end if;
    return d;
  end if;
  return null;
end;
$$;

create or replace function private.text_helper(c public.clients, p_phone text, p_body text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare t text := lower(btrim(coalesce(p_body, ''))); s public.text_sessions; day date; pets record; npets int;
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
  if t ~ '\m(ready|done yet|finished|how is (she|he|it|my)|how''?s (she|he|it|my)|how are (they|we)|can i (come|pick)|pick (him|her|them|up)|pickup)' then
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
  if t ~ '\m(can you (see|take|fit|squeeze|get|do|groom|book)|could you (see|take|fit|squeeze|do)|do you have (any )?(room|space|openings?|availability|spots?|time)|any (openings?|availability|spots?|room|space)|available|availability|book|appointment|appt|come in|bring (him|her|them|my))'
     or (day is not null and t ~ '\m(groom|nails?|bath|trim|haircut|tidy|in)\M') then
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
  if human then return new_id; end if;   -- already passed along: no second "hello"

  if cid is null then
    perform private.queue_reply('new_number', null, v_phone, null, interval '30 days');
  elsif private.is_open_at(now()) then
    perform private.queue_reply('busy', cid, v_phone, null, interval '3 hours');
  else
    perform private.queue_reply('after_hours', cid, v_phone, null, interval '12 hours');
  end if;
  return new_id;
end;
$function$;

create or replace function public.texts_outgoing(p_to text, p_body text, p_quo_id text, p_at timestamptz default now())
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_phone text := private.e164(p_to); c public.clients; mid uuid; auto boolean; v_body text := coalesce(p_body, '');
begin
  if p_quo_id is null then return null; end if;
  -- Ours (sent by the system): just mark it delivered.
  update public.messages set status = 'delivered', error = null
   where quo_message_id = p_quo_id and direction = 'outgoing' returning id into mid;
  if mid is not null then
    perform private.staff_replied(mid);
    return mid;
  end if;
  if exists (select 1 from public.messages where quo_message_id = p_quo_id) then return null; end if;
  -- Ours, but Quo told us it was delivered before we saved its id.
  update public.messages set status = 'delivered', error = null, quo_message_id = p_quo_id
   where id = (select m.id from public.messages m
                where m.direction = 'outgoing' and m.phone = v_phone and m.quo_message_id is null
                  and m.status in ('sending', 'sent') and m.body = v_body
                  and coalesce(m.sent_at, m.send_after, m.created_at) > now() - interval '30 minutes'
                order by m.created_at desc limit 1)
  returning id into mid;
  if mid is not null then
    perform private.staff_replied(mid);
    return mid;
  end if;
  if v_phone is null then return null; end if;

  -- Typed in the Quo app (or a Quo auto-text): save it in the client's thread.
  select * into c from public.clients
   where private.e164(clients.phone) = v_phone or (clients.text_alt_on and private.e164(clients.text_alt_phone) = v_phone)
   order by (private.e164(clients.phone) = v_phone) desc, (status = 'active') desc, updated_at desc limit 1;
  auto := exists (select 1 from jsonb_array_elements_text(coalesce(private.texting() -> 'quo_auto_replies', '[]'::jsonb)) a(s)
                   where btrim(a.s) <> '' and v_body like btrim(a.s) || '%');
  insert into public.messages (client_id, direction, phone, body, template, status, quo_message_id, sent_at, created_at)
  values (c.id, 'outgoing', v_phone, v_body, case when auto then 'quo_auto' else 'quo_app' end, 'delivered',
          p_quo_id, coalesce(p_at, now()), coalesce(p_at, now()))
  returning id into mid;
  if not auto then
    -- A person answered: the helper stays quiet for 3 hours.
    insert into public.text_sessions (phone, client_id, kind, data, updated_at)
    values (v_phone, c.id, 'staff', '{}'::jsonb, now())
    on conflict (phone) do update set kind = 'staff', client_id = excluded.client_id, data = '{}'::jsonb, updated_at = now();
    -- They've seen the client's texts.
    update public.messages set read_at = now() where direction = 'incoming' and phone = v_phone and read_at is null;
  end if;
  return mid;
end;
$$;
