-- The old staff page on the client site is gone. It opened with only a staff code (no sign-in) and showed
-- staff notes, missed calls and the schedule. Staff, accountant and family pages have their own sign-ins and
-- do not use any of this.
--   1. site_get: a staff code opens nothing ('notfound', like any unknown code).
--   2. site_post: the code-only staff buttons (note, note done, done) always answer 'notstaff', and a staff
--      code can no longer send a booking request.
--   3. claim_my_client: staff who sign in on the client site get 'staff', and the page sends them to /staff/.
--      The accountant login can still open its own client file, if it has one.
--   4. The three helpers that only fed that page are removed.
-- Everything else in the three functions is unchanged. No data is changed. Safe to run twice.
--
-- To undo: re-run site_get (20261218043200), site_post (20261218047100), claim_my_client (20261218008000),
-- site_work (20261203001000), site_notes and site_alerts (20261203000900).

CREATE OR REPLACE FUNCTION public.site_get(p_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  code text := upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'));
  cl public.clients;
  today date := (now() at time zone 'America/Toronto')::date;
  next_id uuid;
  result jsonb;
begin
  if length(code) <> 10 then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;

  select * into cl from public.clients where link_code = code and status = 'active' and private.client_link_ok(id);
  if cl.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;

  -- Their next booked visit (an approved request for it is already shown there).
  select a.id into next_id from public.appointments a
   where a.client_id = cl.id and a.status = 'booked' and (a.starts_at at time zone 'America/Toronto')::date >= today
   order by a.starts_at limit 1;

  result := jsonb_build_object(
    'ok', true,
    'pet', coalesce((select string_agg(p.name, ', ' order by p.name) from public.pets p
                      where p.client_id = cl.id and p.status = 'active'), ''),
    'pets', coalesce((select jsonb_agg(jsonb_build_object('name', p.name, 'breed', coalesce(p.breed, ''),
                                                           'type', upper(p.species), 'gender', '') order by p.name)
                       from public.pets p where p.client_id = cl.id and p.status = 'active'), '[]'::jsonb),
    'appointments', coalesce((
      select jsonb_agg(x.j order by x.starts_at) from (
        select a.starts_at, jsonb_build_object(
          'ticket', a.id,
          'date', to_char(a.starts_at at time zone 'America/Toronto', 'YYYY-MM-DD'),
          'time', private.clock(a.starts_at),
          'service', coalesce((select string_agg(i.description, ' + ') from public.appointment_items i where i.appointment_id = a.id), ''),
          'pet', coalesce((select string_agg(distinct p.name, ' & ') from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = a.id), ''),
          'pets', coalesce((select jsonb_agg(distinct p.name) from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = a.id), '[]'::jsonb),
          'pickup', case when a.pickup_phone is not null then jsonb_build_object('name', a.pickup_name, 'phone', a.pickup_phone) end
        ) as j
          from public.appointments a
         where a.client_id = cl.id and a.status = 'booked'
           and (a.starts_at at time zone 'America/Toronto')::date >= today) x), '[]'::jsonb),
    'notifications', coalesce((
      select jsonb_agg(n.j order by n.sort_at desc) from (
        select coalesce(r.handled_at, r.created_at) as sort_at, jsonb_build_object(
          'label', case when r.kind = 'cancel' then 'Cancel request' else 'Appointment request' end,
          'date', to_char(r.created_at at time zone 'America/Toronto', 'YYYY-MM-DD'),
          'status', case r.status when 'approved' then 'Approved' when 'done' then 'Approved' when 'denied' then 'Denied' else 'Pending' end,
          'detail', case when r.kind = 'cancel' then coalesce(r.details ->> 'summary', '')
                         else concat_ws(' · ', nullif(r.details ->> 'pet', ''), nullif(r.details ->> 'service', '')) end,
          'message', coalesce(r.message_to_client, ''),
          -- What the warm card needs
          'kind', r.kind,
          'state', case r.status when 'done' then 'approved' else r.status end,
          'pet_names', coalesce(
             (select jsonb_agg(distinct p.name) from public.appointment_items i join public.pets p on p.id = i.pet_id
               where i.appointment_id = r.appointment_id and p.status = 'active'),
             case when nullif(r.details ->> 'pet', '') is not null then jsonb_build_array(r.details ->> 'pet') end,
             '[]'::jsonb),
          'pet_ids', coalesce(
             (select jsonb_agg(distinct i.pet_id) from public.appointment_items i
               where i.appointment_id = r.appointment_id and i.pet_id is not null), '[]'::jsonb),
          'when_date', case when a.id is not null then to_char(a.starts_at at time zone 'America/Toronto', 'YYYY-MM-DD') end,
          'when_time', case when a.id is not null then private.clock(a.starts_at) end,
          'fee', case when r.kind = 'cancel' then coalesce(fee.fee_amount, 0) else 0 end,
          'vip_pass', case when r.kind = 'cancel' then fee.vip_pass else false end
        ) as j
          from public.requests r
          left join public.appointments a on a.id = r.appointment_id
          left join lateral (
            -- the cancellation we wrote down for that visit (fee or VIP pass)
            select coalesce((d.details ->> 'fee_amount')::numeric, 0) as fee_amount, (d.details ->> 'vip_pass') is not null as vip_pass
              from public.requests d
             where r.kind = 'cancel' and d.kind = 'cancel' and d.status = 'done' and d.appointment_id = r.appointment_id
             order by d.created_at desc limit 1) fee on true
         where cl.id is not null and r.client_id = cl.id and r.kind in ('cancel', 'appointment')
           and (
             (r.status = 'pending' and not coalesce(r.done, false))
             or (r.status in ('approved', 'denied') and coalesce(r.handled_at, r.created_at) > now() - interval '72 hours')
             or (r.status = 'done' and r.kind = 'cancel' and (r.details ->> 'by_staff') = 'false'
                 and r.created_at > now() - interval '72 hours'))
           -- a "booked, can't wait to see you" card for a visit that has since been cancelled
           and not (r.kind = 'appointment' and r.status = 'approved' and a.id is not null and a.status = 'cancelled')
           -- every pet on the card has passed away or is no longer with the family: no cards about them at all
           and not (exists (select 1 from public.appointment_items i where i.appointment_id = r.appointment_id and i.pet_id is not null)
                    and not exists (select 1 from public.appointment_items i join public.pets p on p.id = i.pet_id
                                     where i.appointment_id = r.appointment_id and p.status = 'active'))
           -- an approved booking already shown as their Next visit
           and not (r.kind = 'appointment' and r.status = 'approved' and a.status = 'booked' and a.id = next_id)
           -- declined: they've since booked or asked for another time for that pet
           and not (r.status = 'denied' and r.kind = 'appointment' and (
                 exists (select 1 from public.requests r2
                          where r2.client_id = cl.id and r2.kind = 'appointment' and r2.id <> r.id
                            and r2.created_at > coalesce(r.handled_at, r.created_at)
                            and (r.appointment_id is null
                                 or exists (select 1 from public.appointment_items i1 join public.appointment_items i2 on i2.pet_id = i1.pet_id
                                             where i1.appointment_id = r.appointment_id and i2.appointment_id = r2.appointment_id)
                                 -- asked by form or text (no booking attached): same pet named, or no pet named
                                 or (r2.appointment_id is null and (nullif(r2.details ->> 'pet', '') is null
                                     or exists (select 1 from public.appointment_items i1 join public.pets p1 on p1.id = i1.pet_id
                                                 where i1.appointment_id = r.appointment_id
                                                   and position(lower(p1.name) in lower(r2.details ->> 'pet')) > 0)))))
              or exists (select 1 from public.appointments b
                          where b.client_id = cl.id and b.status in ('booked', 'requested')
                            and b.created_at > coalesce(r.handled_at, r.created_at)
                            and (r.appointment_id is null
                                 or exists (select 1 from public.appointment_items i1 join public.appointment_items i2 on i2.pet_id = i1.pet_id
                                             where i1.appointment_id = r.appointment_id and i2.appointment_id = b.id)))))
         order by coalesce(r.handled_at, r.created_at) desc limit 10) n), '[]'::jsonb));

  return result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.site_post(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  kind_text text := coalesce(private.site_clean(p ->> 'type'), 'callback');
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

  -- ---------- staff notes and DONE buttons: closed (staff use /staff/ with their own sign-in) ----------
  if kind_text in ('staff note', 'staff note done', 'staff done') then
    return jsonb_build_object('ok', false, 'error', 'notstaff');
  end if;

  -- ---------- returning clients: "+" requests (cancel is instant: site_cancel) ----------
  if kind_text in ('cancel', 'appointment') then
    select * into cl from public.clients
     where link_code = upper(regexp_replace(coalesce(p ->> 'code', ''), '[^A-Za-z0-9]', '', 'g')) and status = 'active'
       and private.client_link_ok(id);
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

CREATE OR REPLACE FUNCTION public.claim_my_client()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  uid uuid := (select auth.uid());
  mail text;
  c public.clients;
begin
  if uid is null then return jsonb_build_object('ok', false, 'error', 'signin'); end if;
  -- Staff never get a client file or a code here: the page sends them to /staff/. (The accountant may also be a client.)
  if exists (select 1 from public.staff where id = uid and active and role::text <> 'accountant') then
    return jsonb_build_object('ok', false, 'error', 'staff');
  end if;
  select * into c from public.clients where auth_user_id = uid and status in ('active', 'archived') and merged_into is null
   order by (status = 'active') desc limit 1;
  if c.id is null then
    select lower(btrim(email)) into mail from auth.users where id = uid;
    if mail is null or mail = '' then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
    select * into c from public.clients cl
     where lower(btrim(cl.email)) = mail and cl.status in ('active', 'archived') and cl.merged_into is null and cl.auth_user_id is null
     order by (cl.status = 'active') desc,
              (select max(a.starts_at) from public.appointments a where a.client_id = cl.id) desc nulls last, cl.created_at desc
     limit 1;
    if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
    update public.clients set auth_user_id = uid where id = c.id;
  end if;
  return jsonb_build_object('ok', true, 'code', c.link_code, 'name', btrim(c.first_name || ' ' || coalesce(c.last_name, '')),
                            'inactive', c.status <> 'active');
end;
$function$;

drop function if exists private.site_work(uuid);
drop function if exists private.site_notes();
drop function if exists private.site_alerts();
