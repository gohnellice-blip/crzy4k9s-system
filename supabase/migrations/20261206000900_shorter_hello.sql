-- Paste-in 74 (Dec 6, 2026): shorter "hello" auto-replies (Ellice's wording), and "human" anywhere in a text
-- reaches a person (e.g. "human, can you call me about Tuesday?"), as the new wording promises.
-- Quiet hours stay as they are (Ellice's rule, already how it works): replies to a client's text go out right away,
-- any time; texts the system starts itself (reminders, confirmations...) wait for 8 am - 8 pm.

update public.app_settings
   set value = value || jsonb_build_object(
     'after_hours', 'Hi, I''m an automated helper Ellice designed to help 24/7! We''re closed right now, but I may still be able to help, so ask away! If I can''t, I''ll pass it along. Or text HUMAN with your question and Shauntra and Ellice will reply as soon as they can. (I''m still being tested, so please bear with me!)',
     'busy',        'Hi, I''m an automated helper Ellice designed to help 24/7! We''re with pets right now, but I may still be able to help, so ask away! If I can''t, I''ll pass it along. Or text HUMAN with your question and Shauntra and Ellice will reply as soon as they can. (I''m still being tested, so please bear with me!)')
 where key = 'text_templates';

create or replace function private.text_helper(c public.clients, p_phone text, p_body text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare t text := lower(btrim(coalesce(p_body, ''))); s public.text_sessions; day date; pets record; npets int;
        pet_id uuid; petname text; petlist text; a public.appointments; svc public.services; price numeric; g text;
        late integer; last_visit date; booked_at timestamptz; pp uuid;
begin
  select * into s from public.text_sessions where phone = p_phone and updated_at > now() - interval '3 hours';
  if s.kind = 'human' then return true; end if;   -- they asked for a person: stay quiet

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
  if t ~ '\m(what (are )?(your )?hours|are you open|when do you (open|close)|what time do you (open|close)|open (on|today|tomorrow|saturday|sunday))' then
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
revoke all on function private.text_helper(public.clients, text, text) from public;
