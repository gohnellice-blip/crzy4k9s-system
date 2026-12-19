-- Break-it testing (Dec 18): the visitor form step (site_post) had a hidden-box spam trap and length
-- caps, but a script that skips the hidden box could flood staff Notifications with fake call-back
-- and new-client requests, with any text as the phone number.
--   1. A new-client or call-back request with no personal link needs a real phone number (10 or 11 digits).
--   2. More than 40 requests in 10 minutes, or 5 from one phone number in an hour: the site answers
--      "busy" and the page shows its usual "please try again, or call us" line. Nothing is saved.
-- Same function as before otherwise.
--
-- To undo: re-run site_post from the migration that last defined it.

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

  -- Flood guard (break-it testing, Dec 18). Requests from a personal link are not held to the phone rule.
  if kind_text in ('intake', 'callback') and (private.client_by_code(p ->> 'code')).id is null then
    digits := regexp_replace(coalesce(p ->> 'phone', ''), '\D', '', 'g');
    if length(digits) not between 10 and 11 then
      return jsonb_build_object('ok', false, 'error', 'phone');
    end if;
    if (select count(*) from public.requests r where r.created_at > now() - interval '1 hour'
           and regexp_replace(coalesce(r.details ->> 'phone', ''), '\D', '', 'g') = digits) >= 5 then
      return jsonb_build_object('ok', false, 'error', 'busy');
    end if;
  end if;
  if (select count(*) from public.requests r where r.created_at > now() - interval '10 minutes') >= 40 then
    return jsonb_build_object('ok', false, 'error', 'busy');
  end if;
  digits := null;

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
$function$

;
