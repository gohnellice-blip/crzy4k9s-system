-- Paste-in 79 (Dec 6, 2026), Ellice:
--  1. Photos and files clients text us are saved and show on the staff Texts screen (not only in Quo).
--  2. Health worries get a reply that points to their vet in case it's urgent (no advice, no diagnosing),
--     and Shauntra and Ellice answer. Vet name/number to be added once Ellice picks.
--  3. Monthly Saturdays open for booking (10 am - 4 pm), following the DaySmart pattern: every 4 weeks
--     (Dec 19, Jan 16, Feb 13 are already booked in DaySmart), through Feb 2028. Edit the list anytime.
--  4. Closed on Ontario's public holidays (Feb 15, 2027 - Feb 21, 2028) for both groomers.
--     Christmas/New Year 2026 is already blocked (from DaySmart). Easter Monday, Civic Holiday and
--     Christmas week 2027: not added (Ellice to decide).

-- 1. Photos
alter table public.messages add column if not exists media jsonb;
create or replace function public.texts_media(p_quo_id text, p_media jsonb) returns void
language sql security definer set search_path = '' as $$
  update public.messages set media = p_media
   where quo_message_id = p_quo_id and direction = 'incoming'
     and jsonb_typeof(p_media) = 'array' and jsonb_array_length(p_media) > 0;
$$;
revoke all on function public.texts_media(text, jsonb) from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.texts_media(text, jsonb) to service_role;
  end if;
end $$;

-- 2. Health worries
update public.app_settings
   set value = value || jsonb_build_object('health',
     'Thanks for letting us know, {first}. I''ve passed this to Shauntra and Ellice, and they''ll get back to you as soon as they can. If this is an emergency, please call your vet or the nearest emergency vet right away.')
 where key = 'helper_templates';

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
  if t ~ '\m(sick|vomit|throw(ing)? up|bleed|blood|got cut|cut (him|her|them|it|his|her|their|my)self|nick|injur|hurt|limp|rash|infection|itch|scratch|lump|bite|bitten|bit (him|her|me|someone|my|a)|aggress|seizure|allerg|pain|emergenc|swell|swollen|breathing|collapse)' then
    -- A person answers; the client is pointed to their vet in case it's urgent (no advice, no diagnosing).
    perform private.helper_reply('health', c, p_phone, '{}'::jsonb, false);
    return true;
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

-- 3. Monthly Saturdays (every 4 weeks)
update public.app_settings
   set value = jsonb_build_array(
     jsonb_build_object('date', '2026-12-19', 'from', '10:00', 'to', '16:00'),
     jsonb_build_object('date', '2027-01-16', 'from', '10:00', 'to', '16:00'),
     jsonb_build_object('date', '2027-02-13', 'from', '10:00', 'to', '16:00'),
     jsonb_build_object('date', '2027-03-13', 'from', '10:00', 'to', '16:00'),
     jsonb_build_object('date', '2027-04-10', 'from', '10:00', 'to', '16:00'),
     jsonb_build_object('date', '2027-05-08', 'from', '10:00', 'to', '16:00'),
     jsonb_build_object('date', '2027-06-05', 'from', '10:00', 'to', '16:00'),
     jsonb_build_object('date', '2027-07-03', 'from', '10:00', 'to', '16:00'),
     jsonb_build_object('date', '2027-07-31', 'from', '10:00', 'to', '16:00'),
     jsonb_build_object('date', '2027-08-28', 'from', '10:00', 'to', '16:00'),
     jsonb_build_object('date', '2027-09-25', 'from', '10:00', 'to', '16:00'),
     jsonb_build_object('date', '2027-10-23', 'from', '10:00', 'to', '16:00'),
     jsonb_build_object('date', '2027-11-20', 'from', '10:00', 'to', '16:00'),
     jsonb_build_object('date', '2027-12-18', 'from', '10:00', 'to', '16:00'),
     jsonb_build_object('date', '2028-01-15', 'from', '10:00', 'to', '16:00'),
     jsonb_build_object('date', '2028-02-12', 'from', '10:00', 'to', '16:00'))
 where key = 'open_saturdays';

-- 4. Public holidays: closed (both groomers, 9 am - 7 pm like the other closed days)
insert into public.time_off (staff_id, starts_at, ends_at, reason)
select s.id, (h.d + time '09:00') at time zone 'America/Toronto', (h.d + time '19:00') at time zone 'America/Toronto', h.why
  from public.staff s
 cross join (values
  ('2027-02-15'::date, 'Holiday: Family Day'),
  ('2027-03-26'::date, 'Holiday: Good Friday'),
  ('2027-05-24'::date, 'Holiday: Victoria Day'),
  ('2027-07-01'::date, 'Holiday: Canada Day'),
  ('2027-09-06'::date, 'Holiday: Labour Day'),
  ('2027-10-11'::date, 'Holiday: Thanksgiving'),
  ('2028-02-21'::date, 'Holiday: Family Day')) h(d, why)
 where s.active and s.display_name in ('Ellice', 'Shauntra')
   and not exists (select 1 from public.time_off t where t.staff_id = s.id and t.reason = h.why
                     and (t.starts_at at time zone 'America/Toronto')::date = h.d);
