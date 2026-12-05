-- =====================================================================
-- The text helper: answers simple, predictable questions by text
--
-- Plain English:
--   * When a client texts, the helper looks for questions it can answer
--     from the system's own information, never from guesses:
--       - "Can you see Pickles Tuesday?"  -> real open times that pass every
--         booking rule; they reply 1, 2 or 3 and it becomes a REQUEST that
--         waits for your OK (nothing is confirmed without you)
--       - "When is my appointment?"       -> their next booked visit
--       - "Is she ready?"                 -> still with us, booked until …
--       - "Running late"                  -> thanks + the late policy, and the
--         groomer gets a note on the staff screen
--       - hours, address, how to pay, do you do cats, how much
--   * Every helper reply says it's automated, still being tested, may make
--     mistakes, and that they can reply HUMAN to reach you. HUMAN pauses
--     the helper for that client for a day.
--   * Anything it doesn't understand, or anything about health, goes to
--     you on the Texts tab, and the client is told it's been passed on.
--   * Everything they send still shows on the Texts tab.
-- =====================================================================

-- Short conversations (e.g. "which day?", then "1, 2 or 3").
create table if not exists public.text_sessions (
  phone      text primary key,
  client_id  uuid references public.clients (id) on delete cascade,
  kind       text not null,          -- ask_day, which_pet, offer, human
  data       jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
alter table public.text_sessions enable row level security;
drop policy if exists "staff: full access" on public.text_sessions;
create policy "staff: full access" on public.text_sessions for all to authenticated
  using ((select private.is_staff())) with check ((select private.is_staff()));
revoke all on table public.text_sessions from anon;

insert into public.app_settings (key, value) values ('helper_templates', jsonb_build_object(
  'footer',       ' (Automated text helper: still being tested, so it may make mistakes. Reply HUMAN anytime to reach Ellice or Shauntra.)',
  'times',        'Hi {first}! {pet} can come in on {day}. Open times: {options}. Reply {pick} to request one (we''ll confirm it with you), or see more times: {link}',
  'times_other',  'Hi {first}, we''re full on {day}, sorry! The closest openings for {pet}: {options}. Reply {pick} to request one (we''ll confirm it with you), or see more times: {link}',
  'no_times',     'Hi {first}, I couldn''t find an open time for {pet} in the next two weeks, so I''ve passed this to Ellice and Shauntra. They''ll reply as soon as they can to find something.',
  'ask_day',      'Hi {first}! Happy to check. Which day were you hoping for {pet}? (e.g. "Tuesday" or "Dec 8")',
  'which_pet',    'Hi {first}! Happy to check. Which pet is this for: {petlist}? Reply with their name.',
  'needs_details','Hi {first}! To book {pet} by text we need a few details first. You can finish them here: {link}, or reply HUMAN and we''ll help.',
  'requested',    'Got it, {first}! I''ve requested {pet} on {day} at {time}. Ellice or Shauntra will confirm it with you as soon as they can.',
  'taken',        'Sorry, {first}, that time was just taken! Here are the latest open times for {pet}: {options}. Reply {pick}, or see more: {link}',
  'next_appt',    'Hi {first}! {pet}''s next appointment is {day} at {time} with {groomer}. Need to change it? {link}',
  'pending_appt', 'Hi {first}! {pet}''s request for {day} at {time} is waiting for Ellice or Shauntra to confirm. They''ll be in touch as soon as they can. {link}',
  'no_appt',      'Hi {first}! You don''t have anything booked right now. Tell me which day you''d like (e.g. "Can you see {pet} Tuesday?") or see open times: {link}',
  'in_care',      'Hi {first}! {pet} is still with us, booked until about {end}. We''ll text you as soon as {pet} is ready!',
  'late',         'Thanks for letting us know, {first}! We''ve told your groomer. Just a heads-up from our policy: arrivals more than 10 minutes late have a late fee, and more than 20 minutes late may be treated as a missed appointment if the schedule can''t fit it. Drive safe!',
  'hours',        'We''re open by appointment, and we answer messages Monday to Friday, 9 am to 6 pm (plus some Saturdays for nail trims). You can book or change anytime: {link}',
  'address',      'We''re at 45 Grist Mill Rd, Unit 11 (Grist Mill Plaza), East Gwillimbury (Holland Landing). See you soon!',
  'payment',      'We take e-Transfer (to crzy4k9s@gmail.com), cash, credit and debit. Sorry, no American Express or Discover.',
  'cats',         'Yes! Shauntra grooms cats, with a gentle, force-free approach. {booklink}',
  'price',        'Hi {first}! The estimate for {pet}''s {service} is {price} + HST. The final price depends on {pet}''s coat and skin on the day.',
  'price_unknown','Hi {first}! For an estimate we''d love to meet {pet} first, at a free consultation. You can request one here: {link}',
  'handoff',      'Thanks, {first}! I''ve passed your message to Ellice and Shauntra, and they''ll reply as soon as they can{when}.',
  'human',        'No problem, {first}! I''ve let Ellice and Shauntra know, and they''ll reply as soon as they can{when}. The automated helper will stay quiet for today.'
)) on conflict (key) do nothing;

create or replace function private.helper_text(p_key text) returns text
language sql stable security definer set search_path = '' as $$
  select value ->> p_key from public.app_settings where key = 'helper_templates'
$$;

-- ---------- reading a day out of a text ----------
create or replace function private.parse_day(p text) returns date
language plpgsql stable set search_path = '' as $$
declare t text := lower(coalesce(p, '')); today date := (now() at time zone 'America/Toronto')::date;
        m text[]; mon int; dd int; wd int; d date; names text[] := array['sun','mon','tue','wed','thu','fri','sat'];
begin
  if t ~ '\m(today|tonight|this afternoon|this morning)\M' then return today; end if;
  if t ~ '\m(tomorrow|tmrw|tmr|tmrrw|tomorow)\M' then return today + 1; end if;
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

-- "Tue Dec 8 at 10:30 am"
create or replace function private.say_time(t timestamptz) returns text
language sql stable set search_path = '' as $$
  select trim(to_char(t at time zone 'America/Toronto', 'FMDy FMMon FMDD')) || ' at '
      || lower(trim(to_char(t at time zone 'America/Toronto', 'FMHH12:MI AM')))
$$;

-- Fill a helper reply and send it (with the "automated helper" line).
create or replace function private.helper_reply(p_key text, c public.clients, p_phone text, p_vars jsonb default '{}'::jsonb,
                                                p_footer boolean default true)
returns uuid language plpgsql security definer set search_path = '' as $$
declare body text := private.helper_text(p_key); k text; s jsonb := private.texting(); new_id uuid;
begin
  if body is null then return null; end if;
  if not coalesce((s ->> 'enabled')::boolean, false) or p_phone is null or not private.text_allowed(p_phone) then return null; end if;
  for k in select jsonb_object_keys(p_vars) loop
    body := replace(body, '{' || k || '}', coalesce(p_vars ->> k, ''));
  end loop;
  body := replace(body, '{first}', coalesce(nullif(regexp_replace(coalesce(c.first_name, ''), '^TEST\s+', ''), ''), 'there'));
  body := replace(body, '{link}', coalesce(s ->> 'site', '') || case when c.link_code is not null then '?c=' || c.link_code else '' end);
  body := replace(body, '{booklink}', case when c.id is not null then 'Book anytime: ' || coalesce(s ->> 'site', '') || '?c=' || coalesce(c.link_code, '')
                                           else 'To get started: ' || coalesce(s ->> 'site', '') end);
  body := replace(body, '{when}', case when private.is_open_at(now()) then '' else ', ' || private.next_open_words(now()) end);
  if p_footer then body := body || coalesce(private.helper_text('footer'), ''); end if;
  insert into public.messages (client_id, direction, phone, body, template, status, send_after)
  values (c.id, 'outgoing', p_phone, body, 'helper_' || p_key, 'queued', now())
  returning id into new_id;
  perform private.kick_sender();
  return new_id;
end;
$$;

-- The pet's usual service (last visit), if it can be booked online.
create or replace function private.usual_service(p_pet uuid) returns uuid
language sql stable security definer set search_path = '' as $$
  select s.id from public.appointments a join public.appointment_items i on i.appointment_id = a.id
    join public.services s on s.id = i.service_id
   where i.pet_id = p_pet and a.status in ('done', 'booked') and s.active and s.online_bookable and not s.needs_consult
     and s.category in ('groom', 'bath_tidy', 'nails', 'program')
   order by (a.status = 'done') desc, a.starts_at desc limit 1
$$;

-- Offer up to 3 times on the day, or the closest ones after it.
create or replace function private.helper_offer(c public.clients, p_phone text, p_pet uuid, p_day date, p_key text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare petname text; svc uuid; r jsonb; times text[] := '{}'; d jsonb; tt text; opts text := ''; i int := 0;
        on_day boolean := false; picks text[];
begin
  select name into petname from public.pets where id = p_pet;
  svc := private.usual_service(p_pet);
  if svc is null or not private.client_ready(c) then
    perform private.helper_reply('needs_details', c, p_phone, jsonb_build_object('pet', petname));
    return;
  end if;
  r := public.site_available(c.link_code, p_pet, svc, p_day, 1);
  if coalesce((r ->> 'ok')::boolean, false) then
    select array_agg(x) into times from jsonb_array_elements_text(r -> 'days' -> 0 -> 'times') x;
  end if;
  if coalesce(cardinality(times), 0) > 0 then
    on_day := true;
  else
    r := public.site_available(c.link_code, p_pet, svc, p_day + 1, 14);
    if coalesce((r ->> 'ok')::boolean, false) then
      for d in select * from jsonb_array_elements(r -> 'days') loop
        for tt in select * from jsonb_array_elements_text(d -> 'times') loop
          if coalesce(cardinality(times), 0) < 3 and not exists (select 1 from unnest(times) z where left(z, 10) = left(tt, 10)) then
            times := times || tt;   -- one per day, so they get a real choice
          end if;
        end loop;
      end loop;
    end if;
  end if;
  if coalesce(cardinality(times), 0) = 0 then
    perform private.helper_reply('no_times', c, p_phone, jsonb_build_object('pet', petname));
    delete from public.text_sessions where phone = p_phone;
    return;
  end if;
  -- On the day: first, middle and last open time
  if on_day and cardinality(times) > 3 then
    picks := array[times[1], times[(cardinality(times) + 1) / 2], times[cardinality(times)]];
  else
    picks := times[1:3];
  end if;
  foreach tt in array picks loop
    i := i + 1;
    opts := opts || case when i > 1 then ', ' else '' end || i || ') ' ||
            case when on_day then lower(trim(to_char(tt::timestamp, 'FMHH12:MI AM'))) else private.say_time(tt::timestamp at time zone 'America/Toronto') end;
  end loop;
  insert into public.text_sessions (phone, client_id, kind, data, updated_at)
  values (p_phone, c.id, 'offer', jsonb_build_object('pet', p_pet, 'service', svc, 'times', to_jsonb(picks)), now())
  on conflict (phone) do update set client_id = excluded.client_id, kind = 'offer', data = excluded.data, updated_at = now();
  perform private.helper_reply(coalesce(p_key, case when on_day then 'times' else 'times_other' end), c, p_phone,
    jsonb_build_object('pet', petname, 'day', trim(to_char(p_day, 'FMDay, FMMonth FMDD')), 'options', opts,
      'pick', case cardinality(picks) when 1 then '1' when 2 then '1 or 2' else '1, 2 or 3' end));
end;
$$;

-- Book the picked time as a request waiting for staff OK.
create or replace function private.helper_book(c public.clients, p_phone text, s public.text_sessions, p_pick int)
returns void language plpgsql security definer set search_path = '' as $$
declare start_txt text := s.data -> 'times' ->> (p_pick - 1); r jsonb; appt uuid; petname text;
begin
  select name into petname from public.pets where id = (s.data ->> 'pet')::uuid;
  if start_txt is null then
    perform private.helper_reply('handoff', c, p_phone);
    return;
  end if;
  r := public.site_book(jsonb_build_object('code', c.link_code, 'pet', s.data ->> 'pet', 'service', s.data ->> 'service',
                                           'start', start_txt, 'notes', 'Requested by text'));
  if not coalesce((r ->> 'ok')::boolean, false) then
    if r ->> 'error' = 'taken' then
      perform private.helper_offer(c, p_phone, (s.data ->> 'pet')::uuid, left(start_txt, 10)::date, 'taken');
    else
      perform private.helper_reply('needs_details', c, p_phone, jsonb_build_object('pet', petname));
    end if;
    return;
  end if;
  -- Always a request for staff OK (even where online booking would be instant).
  select a.id into appt from public.appointments a
   where a.client_id = c.id and a.starts_at = (start_txt::timestamp at time zone 'America/Toronto') and a.source = 'client'
   order by a.created_at desc limit 1;
  if r ->> 'status' = 'booked' then
    update public.appointments set status = 'requested' where id = appt;
    update public.requests set status = 'pending', details = details || jsonb_build_object('booked', 'Requested by text (waiting for approval)')
     where appointment_id = appt and kind = 'appointment';
  else
    update public.requests set details = details || jsonb_build_object('booked', 'Requested by text (waiting for approval)')
     where appointment_id = appt and kind = 'appointment';
  end if;
  -- The helper's own "requested" reply replaces the automatic booking texts for this one.
  update public.messages set status = 'cancelled', error = 'Replaced by the text helper reply'
   where appointment_id = appt and status = 'queued' and template in ('approved', 'request_received');
  delete from public.text_sessions where phone = p_phone;
  perform private.helper_reply('requested', c, p_phone, jsonb_build_object('pet', petname,
    'day', trim(to_char(start_txt::timestamp, 'FMDay, FMMonth FMDD')),
    'time', lower(trim(to_char(start_txt::timestamp, 'FMHH12:MI AM')))));
end;
$$;

-- The helper itself. Returns true when it answered (or deliberately stayed quiet).
create or replace function private.text_helper(c public.clients, p_phone text, p_body text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare t text := lower(btrim(coalesce(p_body, ''))); s public.text_sessions; day date; pets record; npets int;
        pet_id uuid; petname text; petlist text; a public.appointments; svc public.services; price numeric; g text;
begin
  select * into s from public.text_sessions where phone = p_phone and updated_at > now() - interval '3 hours';
  if s.kind = 'human' then return true; end if;   -- they asked for a person: stay quiet

  -- "HUMAN" (or asking for a person) pauses the helper for a day
  if t ~ '^(human|person|real person|staff)[.! ]*$' or t ~ '\m(talk|speak) to (a |someone|somebody|a real|ellice|shauntra|a person|a human)' then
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
    select * into svc from public.services where id = private.usual_service(pet_id);
    if svc.id is null then
      perform private.helper_reply('price_unknown', c, p_phone, jsonb_build_object('pet', petname));
    else
      price := private.price_for(pet_id, svc.id, 0);
      perform private.helper_reply('price', c, p_phone, jsonb_build_object('pet', petname, 'service', svc.name, 'price', private.money_text(price)));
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

-- When the helper can't answer: tell them it's been passed on (once in a while, not every message).
update public.app_settings set value = value || jsonb_build_object(
  'busy',        'Thanks for your message! We''re with pets right now, so I''ve passed it to Ellice and Shauntra and they''ll reply as soon as they can. (Automated text helper: still being tested, so it may make mistakes. Reply HUMAN anytime to reach us.)',
  'after_hours', 'Thanks for your message! We''re closed right now, so I''ve passed it to Ellice and Shauntra and they''ll reply as soon as they can, {next_open}. To book or change an appointment anytime: {link} (Automated text helper: still being tested, so it may make mistakes. Reply HUMAN anytime to reach us.)'
) where key = 'text_templates';

-- texts_incoming: STOP/START, then C / X, then the helper, then "passed to us".
create or replace function public.texts_incoming(p_from text, p_body text, p_quo_id text, p_at timestamptz default now())
returns uuid language plpgsql security definer set search_path = '' as $$
declare cid uuid; v_phone text := private.e164(p_from); new_id uuid; word text := upper(btrim(coalesce(p_body, '')));
        c public.clients; nxt uuid; handled boolean := false; human boolean;
begin
  if p_quo_id is not null and exists (select 1 from public.messages where quo_message_id = p_quo_id) then return null; end if;
  select * into c from public.clients
   where v_phone is not null and private.e164(clients.phone) = v_phone
   order by (status = 'active') desc, updated_at desc limit 1;
  cid := c.id;
  insert into public.messages (client_id, direction, phone, body, status, quo_message_id, created_at)
  values (cid, 'incoming', coalesce(v_phone, p_from), coalesce(p_body, ''), 'received', p_quo_id, coalesce(p_at, now()))
  returning id into new_id;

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
  human := exists (select 1 from public.text_sessions where phone = v_phone and kind = 'human' and updated_at > now() - interval '3 hours');
  if human then return new_id; end if;

  select ap.id into nxt from public.appointments ap
   where ap.client_id = cid and ap.status = 'booked' and ap.starts_at > now() and ap.starts_at < now() + interval '14 days'
   order by ap.starts_at limit 1;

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

  if cid is null then
    perform private.queue_reply('new_number', null, v_phone, null, interval '30 days');
  elsif private.is_open_at(now()) then
    perform private.queue_reply('busy', cid, v_phone, null, interval '3 hours');
  else
    perform private.queue_reply('after_hours', cid, v_phone, null, interval '12 hours');
  end if;
  return new_id;
end;
$$;

revoke all on function private.helper_text(text), private.parse_day(text), private.say_time(timestamptz),
  private.helper_reply(text, public.clients, text, jsonb, boolean), private.usual_service(uuid),
  private.helper_offer(public.clients, text, uuid, date, text), private.helper_book(public.clients, text, public.text_sessions, integer),
  private.text_helper(public.clients, text, text) from public;
