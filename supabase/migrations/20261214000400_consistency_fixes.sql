-- 114: consistency fixes from the Dec 14 audit (claude/audit/08), with Ellice's answers (Dec 14).
-- 1. Text wording: no "force-free"; one address; Saturdays every 4 weeks; text picks book instantly when rules allow;
--    "Reply STOP to opt out." on every automated appointment text we start.
-- 2. site_post can no longer make a cancel REQUEST (cancelling is instant through site_cancel).
-- 3. helper_book: a time picked by text is booked instantly when the online rules allow (Catch-up/Reset = request).

update public.app_settings set value = value || jsonb_build_object(
  'cats',        'Yes! Shauntra grooms cats, one-on-one and gently. Cats like to do their own thing, so we go at their pace. {booklink}',
  'address',     '45 Grist Mill Rd, Unit 11 (Grist Mill Plaza), Holland Landing, ON.',
  'hours',       'We''re by appointment only, usually weekdays, plus one Saturday every 4 weeks for nail trims, puppies and kittens. Book or change anytime: {link}',
  'times',       'Hi {first}! Open times for {pet} on {day}: {options}. Reply {pick} to book one, or see more: {link}',
  'times_other', 'Sorry {first}, {day} is full! Closest openings for {pet}: {options}. Reply {pick} to book one, or see more: {link}',
  'booked',      'You''re booked, {first}! {pet} is booked {day} at {time}. Need a change? {link}')
 where key = 'helper_templates';

update public.app_settings set value = value || jsonb_build_object(
  'moved',        'Hi {first}! {pets} is now booked {day} at {time} with {groomer}. Reply C to confirm. {link} - Crzy4k9s & Cats 2. Reply STOP to opt out.',
  'cancelled',    'Hi {first}, {pets}''s appointment {day} at {time} is cancelled. {fee_line}Rebook anytime: {link} - Crzy4k9s & Cats 2. Reply STOP to opt out.',
  'closed',       'Hi {first}, so sorry, we have to close today ({message}). {pets}''s {time} appointment is cancelled, no fee. Pick a new time: {link} - Crzy4k9s & Cats 2 ({calls}). Reply STOP to opt out.',
  'earlier',      'Hi {first}! An earlier time opened for {pets}: {message}. Want it? Reply YES and we''ll move you. - Crzy4k9s & Cats 2. Reply STOP to opt out.',
  'no_show',      'Hi {first}, we missed {pets} today at {time} and hope all is okay. Per our policy, missed visits are charged 100% ({fee} + HST), and the fee is paid before booking again: e-Transfer to {pay_email}, or in person. - Crzy4k9s & Cats 2. Reply STOP to opt out.',
  'ready',        'Hi {first}! {pets} is ready for pickup! Total: {total} (incl. HST). e-Transfer to {pay_email}, or cash, credit or debit here (no Amex or Discover). - Crzy4k9s & Cats 2. Reply STOP to opt out.',
  'ready_pickup', 'Hi {name}! {pets} is ready for pickup at 45 Grist Mill Rd, Unit 11. - Crzy4k9s & Cats 2. Reply STOP to opt out.',
  'reminder_1hr', 'See you and {pets} at {time}, {first}! 45 Grist Mill Rd, Unit 11. Running late? Text us before {time}. - Crzy4k9s & Cats 2. Reply STOP to opt out.',
  'visit_notes',  'Hi {first}! {pets}''s visit notes are ready: {link}#screen-visits - Crzy4k9s & Cats 2. Reply STOP to opt out.')
 where key = 'text_templates';

CREATE OR REPLACE FUNCTION public.site_post(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  kind_text text := coalesce(private.site_clean(p ->> 'type'), 'callback');
  st public.staff;
  cl public.clients;
  appt public.appointments;
  pet jsonb;
  new_client uuid;
  new_pet uuid;
  intake text;
  name_text text;
  hrs numeric;
  summary text;
  ticked text[];
  pet_lc text;
  digits text;
  strong text[];
  possible text[];
  rec record;
  n integer;
  req public.requests;
begin
  -- Spam trap: only bots fill in the hidden "website" box.
  if private.site_clean(p ->> 'website') is not null then return jsonb_build_object('ok', true); end if;

  -- ---------- new client intake ----------
  if kind_text = 'intake' then
    name_text := private.site_clean(p ->> 'name');
    if name_text is null or private.site_clean(p ->> 'phone') is null then
      return jsonb_build_object('ok', false, 'error', 'missing');
    end if;
    if jsonb_typeof(p -> 'pets') <> 'array' or not exists (
         select 1 from jsonb_array_elements(p -> 'pets') e where private.site_clean(e ->> 'name') is not null) then
      return jsonb_build_object('ok', false, 'error', 'nopets');
    end if;
    select coalesce(array_agg(x), '{}') into ticked from jsonb_array_elements_text(coalesce(p -> 'policies', '[]')) x;
    if not (ticked @> array['Cancellation', 'Late arrival', 'Grooming and handling', 'Disclosure of concerns', 'Emergency veterinary care'])
       or private.site_clean(p ->> 'signedAs') is null or (p ->> 'privacyConsent') is distinct from 'true' then
      return jsonb_build_object('ok', false, 'error', 'policies');
    end if;

    intake := 'IN-' || to_char(now() at time zone 'America/Toronto', 'YYMMDD-HH24MISS') || '-' || (10 + floor(random() * 90))::integer;
    insert into public.clients (first_name, last_name, phone, email, address, alternate_contact, is_test)
    values (case when private.test_mode() and name_text not like 'TEST%' then 'TEST ' else '' end || split_part(name_text, ' ', 1),
            nullif(btrim(substr(name_text, length(split_part(name_text, ' ', 1)) + 1)), ''),
            private.site_clean(p ->> 'phone'), private.site_clean(p ->> 'email'),
            private.site_clean(p ->> 'address'), private.site_clean(p ->> 'altContact'), private.test_mode())
    returning id into new_client;

    for pet in select * from jsonb_array_elements(p -> 'pets') limit 20 loop
      continue when private.site_clean(pet ->> 'name') is null;
      insert into public.pets (client_id, name, species, breed, age_note, weight_lbs, coat_type)
      values (new_client, private.site_clean(pet ->> 'name'),
              case upper(coalesce(pet ->> 'type', '')) when 'CAT' then 'cat' when 'DOG' then 'dog' else 'other' end,
              private.site_clean(pet ->> 'breed'), private.site_clean(pet ->> 'age'),
              nullif(substring(coalesce(pet ->> 'weight', '') from '(\d+(?:\.\d+)?)'), '')::numeric
                + case when coalesce(pet ->> 'weight', '') ~* 'over' then 1 else 0 end,
              private.site_clean(pet ->> 'coat'))
      returning id into new_pet;
      insert into public.pet_health (pet_id, vet_clinic, rabies_status)
      values (new_pet, private.site_clean(pet ->> 'vetClinic'),
              case when upper(coalesce(pet ->> 'rabies', '')) like 'YES%' then 'vaccinated'
                   when upper(coalesce(pet ->> 'rabies', '')) like '%NOTE%' then 'vet_note'
                   when upper(coalesce(pet ->> 'rabies', '')) like 'NO%' then 'not_vaccinated' else 'unknown' end);
      insert into public.pet_care_notes (pet_id, kind, body)
      select new_pet, 'groomer_note', concat_ws(E'\n',
               'From the intake (' || intake || ')',
               'Grooming history: ' || private.site_clean(pet ->> 'history'),
               'Temperament: ' || private.site_clean(pet ->> 'temperament'),
               'Service wanted: ' || private.site_clean(pet ->> 'service'),
               'Concerns to address: ' || private.site_clean(pet ->> 'concerns'),
               'Does not want: ' || private.site_clean(pet ->> 'dontWant'),
               'Recommendation: ' || private.site_clean(pet ->> 'recommendation'));
    end loop;

    insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
    values (new_client, coalesce(private.site_clean(p ->> 'policyVersion'), 'unknown'), ticked,
            private.site_clean(p ->> 'signedAs'), true);

    insert into public.requests (kind, client_id, intake_no, details)
    values ('intake', new_client, intake, jsonb_build_object(
      'name', name_text, 'phone', private.site_clean(p ->> 'phone'),
      'pet', (select string_agg(private.site_clean(e ->> 'name') || ' (' || coalesce(private.site_clean(e ->> 'type'), '?') || ')', ', ')
                from jsonb_array_elements(p -> 'pets') e where private.site_clean(e ->> 'name') is not null),
      'callbackTime', private.site_clean(p ->> 'callbackTime'),
      'bookingWorks', private.site_clean(p ->> 'bookingWorks'),
      'bookingNot', private.site_clean(p ->> 'bookingNot'),
      'emergencyNotes', private.site_clean(p ->> 'emergencyNotes'),
      'pets', p -> 'pets'));
    return jsonb_build_object('ok', true, 'intakeNo', intake);
  end if;

  -- ---------- "forgot to mention something" after an intake ----------
  if kind_text = 'intake note' then
    select * into req from public.requests where intake_no = private.site_clean(p ->> 'intakeNo') and kind = 'intake';
    if req.id is null or private.site_clean(p ->> 'note') is null then
      return jsonb_build_object('ok', false, 'error', 'notfound');
    end if;
    if right(regexp_replace(coalesce(req.details ->> 'phone', ''), '\D', '', 'g'), 10)
       <> right(regexp_replace(coalesce(p ->> 'phone', ''), '\D', '', 'g'), 10) then
      return jsonb_build_object('ok', false, 'error', 'nomatch');
    end if;
    update public.requests
       set details = jsonb_set(details, '{addedNotes}', coalesce(details -> 'addedNotes', '[]'::jsonb) || to_jsonb(private.site_clean(p ->> 'note')))
     where id = req.id;
    return jsonb_build_object('ok', true);
  end if;

  -- ---------- staff: notes and DONE buttons ----------
  if kind_text in ('staff note', 'staff note done', 'staff done') then
    select * into st from public.staff
     where link_code = upper(regexp_replace(coalesce(p ->> 'code', ''), '[^A-Za-z0-9]', '', 'g')) and active;
    if st.id is null then return jsonb_build_object('ok', false, 'error', 'notstaff'); end if;

    if kind_text = 'staff note' then
      if private.site_clean(p ->> 'message') is null then return jsonb_build_object('ok', false, 'error', 'empty'); end if;
      insert into public.staff_notes (author_id, body) values (st.id, private.site_clean(p ->> 'message'));
      return jsonb_build_object('ok', true, 'notes', private.site_notes());
    end if;

    if kind_text = 'staff note done' then
      update public.staff_notes set done = true where id::text = p ->> 'row' and not done;
      get diagnostics n = row_count;
      return jsonb_build_object('ok', n = 1, 'error', case when n = 1 then null else 'moved' end, 'notes', private.site_notes());
    end if;

    -- staff done (Ellice's NOTIFICATIONS page)
    if not st.receives_requests then return jsonb_build_object('ok', false, 'error', 'notstaff'); end if;
    if p ->> 'kind' = 'task' then
      update public.tasks set last_done = (now() at time zone 'America/Toronto')::date where id::text = p ->> 'row';
    elsif p ->> 'kind' = 'request' then
      update public.requests set done = true, handled_at = now(), handled_by = st.id where id::text = p ->> 'row';
    else
      return jsonb_build_object('ok', false, 'error', 'kind');
    end if;
    get diagnostics n = row_count;
    return jsonb_build_object('ok', n = 1, 'error', case when n = 1 then null else 'moved' end, 'alerts', private.site_alerts());
  end if;

  -- ---------- returning clients: "+" requests (cancel is instant: site_cancel) ----------
  if kind_text in ('cancel', 'appointment') then
    select * into cl from public.clients
     where link_code = upper(regexp_replace(coalesce(p ->> 'code', ''), '[^A-Za-z0-9]', '', 'g')) and status = 'active'
       and private.client_link_ok(id);
    if cl.id is null then
      select c.* into cl from public.clients c join public.staff s on s.personal_client_id = c.id
       where s.link_code = upper(regexp_replace(coalesce(p ->> 'code', ''), '[^A-Za-z0-9]', '', 'g'));
    end if;
    if cl.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;

    if kind_text = 'cancel' then
      -- 114: cancelling is instant (site_cancel). This old path made a cancel REQUEST waiting for approval; it is closed.
      return jsonb_build_object('ok', false, 'error', 'use_cancel');
    else
      insert into public.requests (kind, client_id, details)
      values ('appointment', cl.id, jsonb_build_object(
        'pet', private.site_clean(p ->> 'pet'), 'service', private.site_clean(p ->> 'service'),
        'bookingWorks', private.site_clean(p ->> 'bookingWorks'), 'bookingNot', private.site_clean(p ->> 'bookingNot'),
        'notes', private.site_clean(p ->> 'notes')));
    end if;
    return jsonb_build_object('ok', true);
  end if;

  -- ---------- call back, feedback, lost link ----------
  if private.site_clean(p ->> 'name') is null or private.site_clean(p ->> 'phone') is null then
    return jsonb_build_object('ok', false, 'error', 'missing');
  end if;

  summary := null;
  if kind_text = 'lost link' then
    -- Match the pet's name, then the last 4 digits of the phone. The result is for staff only.
    pet_lc := lower(btrim(p ->> 'name'));
    digits := right(regexp_replace(coalesce(p ->> 'phone', ''), '\D', '', 'g'), 4);
    strong := '{}'; possible := '{}';
    for rec in
      select distinct c.id, concat_ws(' ', c.first_name, c.last_name) as who, c.link_code, c.phone
        from public.clients c join public.pets pp on pp.client_id = c.id
       where c.status = 'active' and lower(pp.name) = pet_lc
    loop
      if digits <> '' and right(regexp_replace(coalesce(rec.phone, ''), '\D', '', 'g'), 4) = digits then
        strong := strong || (rec.who || ' → code ' || rec.link_code);
      else
        possible := possible || (rec.who || ' → code ' || rec.link_code);
      end if;
    end loop;
    summary := case when cardinality(strong) = 1 then 'MATCH (pet name + phone): ' || strong[1]
                    when cardinality(strong) > 1 then 'MORE THAN ONE MATCH: check before sending: ' || array_to_string(strong, '; ')
                    when cardinality(possible) > 0 then 'POSSIBLE MATCH (pet name only): ' || array_to_string(possible[1:5], '; ')
                    else 'No match found' end;
  end if;

  insert into public.requests (kind, details)
  values (case kind_text when 'callback' then 'callback' when 'feedback' then 'feedback'
                         when 'lost link' then 'lost_link' else 'other' end,
          jsonb_build_object(
            'name', case when kind_text = 'lost link' then 'Pet: ' || private.site_clean(p ->> 'name') else private.site_clean(p ->> 'name') end,
            'phone', private.site_clean(p ->> 'phone'),
            'callbackTime', private.site_clean(p ->> 'callbackTime'),
            'notes', private.site_clean(p ->> 'notes'),
            'match', summary));
  return jsonb_build_object('ok', true);
end;
$function$;

CREATE OR REPLACE FUNCTION private.helper_book(c clients, p_phone text, s text_sessions, p_pick integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare start_txt text := s.data -> 'times' ->> (p_pick - 1); r jsonb; appt uuid; petname text; hold boolean := false;
begin
  select name into petname from public.pets where id = (s.data ->> 'pet')::uuid;
  if start_txt is null then
    perform private.helper_reply('handoff', c, p_phone);
    return;
  end if;
  -- 114 (Ellice, Dec 14): a time picked by text books instantly when the online rules allow it.
  -- Catch-up / Reset pricing can't be agreed by text, so those (and anything the rules hold) stay a request staff go over.
  r := public.site_book(jsonb_build_object('code', c.link_code, 'pet', s.data ->> 'pet', 'service', s.data ->> 'service',
                                           'start', start_txt, 'notes', 'Booked by text'));
  if r ->> 'error' = 'timing' then
    hold := true;
    r := public.site_book(jsonb_build_object('code', c.link_code, 'pet', s.data ->> 'pet', 'service', s.data ->> 'service',
                                             'start', start_txt, 'notes', 'Requested by text', 'timingOk', 'true'));
  end if;
  if not coalesce((r ->> 'ok')::boolean, false) then
    if r ->> 'error' = 'taken' then
      perform private.helper_offer(c, p_phone, (s.data ->> 'pet')::uuid, left(start_txt, 10)::date, 'taken');
    elsif r ->> 'error' in ('blocked', 'noshow_fee', 'fees') then   -- blocked, no-show fee to pay, or fees to agree to (103)
      delete from public.text_sessions where phone = p_phone;
      perform private.helper_reply('handoff', c, p_phone);
    else
      perform private.helper_reply('needs_details', c, p_phone, jsonb_build_object('pet', petname));
    end if;
    return;
  end if;
  select a.id into appt from public.appointments a
   where a.client_id = c.id and a.starts_at = (start_txt::timestamp at time zone 'America/Toronto') and a.source = 'client'
   order by a.created_at desc limit 1;
  if r ->> 'status' = 'booked' and hold then   -- booked only because staff must still go over a Catch-up/Reset price
    update public.appointments set status = 'requested' where id = appt;
    update public.requests set status = 'pending', details = details || jsonb_build_object('booked', 'Requested by text (waiting for approval)')
     where appointment_id = appt and kind = 'appointment';
  elsif r ->> 'status' = 'booked' then
    update public.requests set details = details || jsonb_build_object('booked', 'Booked by text')
     where appointment_id = appt and kind = 'appointment';
  else
    update public.requests set details = details || jsonb_build_object('booked', 'Requested by text (waiting for approval)')
     where appointment_id = appt and kind = 'appointment';
  end if;
  -- The helper's own reply replaces the automatic booking texts for this one.
  update public.messages set status = 'cancelled', error = 'Replaced by the text helper reply'
   where appointment_id = appt and status = 'queued' and template in ('approved', 'request_received');
  delete from public.text_sessions where phone = p_phone;
  perform private.helper_reply(case when r ->> 'status' = 'booked' and not hold then 'booked' else 'requested' end, c, p_phone,
    jsonb_build_object('pet', petname,
    'day', trim(to_char(start_txt::timestamp, 'FMDay, FMMonth FMDD')),
    'time', lower(trim(to_char(start_txt::timestamp, 'FMHH12:MI AM')))));
end;
$function$;
