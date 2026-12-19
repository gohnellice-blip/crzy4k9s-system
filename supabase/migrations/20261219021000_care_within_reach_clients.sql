-- Care Within Reach, part 2 (SH-18 step 3, Dec 19). Ellice's asks, Dec 18 evening:
--   * A YES to an offered spot books the visit right then (the pet's visit type is chosen when it joins the list).
--     If it can't be booked by itself (no visit type chosen, or the time no longer fits), the spot is held for staff.
--   * The offer text says when the offer runs out; a NO gets a reply too.
--   * Staff can offer any open time to the next pet on the list, not only a cancelled program visit.
--   * Clients can apply online: pick the pet, say what it needs, choose what they pay, sign the program form.
--     Switched OFF here (care_program.applications = 'off'); nothing shows on the client site until it is on.
-- No price, fee or booking rule changes. Safe to run twice.

-- 1. Columns
alter table public.care_members add column if not exists service_id uuid references public.services (id) on delete set null;
alter table public.care_members add column if not exists needs text[] not null default '{}';
alter table public.care_members add column if not exists client_note text check (client_note is null or length(client_note) <= 1000);
alter table public.care_members add column if not exists source text not null default 'staff' check (source in ('staff', 'client'));
alter table public.care_members add column if not exists consent_version text;
alter table public.care_members drop constraint if exists care_members_status_check;
alter table public.care_members add constraint care_members_status_check
  check (status in ('applied', 'waiting', 'served', 'ongoing', 'ended', 'declined'));
alter table public.care_offers add column if not exists species text;
alter table public.care_offers add column if not exists booked_appointment uuid references public.appointments (id) on delete set null;
create index if not exists care_offers_slot_idx on public.care_offers (staff_id, slot_start);

-- 2. Settings and wording (added only if missing, so edits made later are kept).
update public.app_settings set value = jsonb_build_object('applications', 'off') || value where key = 'care_program';
insert into public.app_settings (key, value) values ('care_form', jsonb_build_object(
  'version', 'Care Within Reach form v1 - 2026-12-18',
  'title', 'Care Within Reach, by Crzy4k9s & Cats 2',
  'intro', 'Care Within Reach offers grooming at a reduced cost you choose, for pets who need care that is out of reach right now. Spots are limited each month.',
  'points', jsonb_build_array(
    jsonb_build_array('Comfort grooming, in your pet''s best interest', 'Every visit is about your pet''s comfort and the health of their skin and coat, not a particular look. By signing, you give us permission to make the grooming decisions we believe are in your pet''s best interest once we see them. That may be a short clip, or no haircut at all. We can''t promise a style or a length.'),
    jsonb_build_array('What a visit covers', 'A bath, brush-out, mat removal, nails, eyes, ears and a hygiene tidy. A haircut is included when we feel the coat needs one.'),
    jsonb_build_array('Matted coats', 'Skin under matting is often red, dry or irritated, and we can only see it once the coat comes off. Clipping a matted coat carries a higher chance of nicks and irritation. We work at your pet''s pace and will pause or stop if a visit becomes unsafe or too stressful for them.'),
    jsonb_build_array('Health', 'We are groomers, not veterinarians, and we don''t diagnose. If we see something that should be checked, we will tell you, and we may ask that your pet sees a vet before we continue. Our vaccination and vet-clinic requirements are the same as for every client.'),
    jsonb_build_array('What you pay', 'You pay the amount you chose, plus HST, at each visit. You can change your choice at any time, no questions asked. Monthly nails, eyes and ears visits are $10 plus HST.'),
    jsonb_build_array('Keeping your spot', 'We text a reminder before your visit. Please reply YES at least 48 hours before. If you can''t come, tell us at least 48 hours ahead. That is not counted as a missed visit, and we will book you into the next spot that opens.'),
    jsonb_build_array('Missed visits', 'Spots are few and another pet is always waiting. A missed visit, or a cancellation with less than 48 hours'' notice, moves you to the bottom of the waiting list and your spot is offered to the next pet. If it happens a second time, your pet''s place in the program ends.'),
    jsonb_build_array('Monthly care is a commitment', 'After the first visit we may offer your pet a monthly nails, eyes and ears visit, every 4 weeks. It is for pets who need it and come every month. It is not an occasional or drop-in visit: if the monthly visits aren''t kept, the place goes to the next pet waiting. If your pet''s coat needs a full groom again, we''ll let you know and book it with you. You can say no. If the coat becomes uncomfortable for your pet, we may need to pause the monthly visits until it has been cared for.'),
    jsonb_build_array('Photos', 'The photos you send are used only to understand what your pet needs. We will not share them, or your pet''s story, without asking you first.'),
    jsonb_build_array('Limited spots', 'Because spots are limited, we choose which pets are offered one, when, and what care is given, and a place may be paused or ended. We will always tell you kindly and clearly. Our regular salon policies also apply.'))))
on conflict (key) do nothing;

-- Offer texts: the first wording (20261219020000) is replaced only where nobody has edited it.
update public.app_settings set value = value
  || case when value ->> 'care_offer' is null or value ->> 'care_offer' like 'Hi {first}! A Care Within Reach spot has opened for {message}Want it?%'
       then jsonb_build_object('care_offer', 'Hi {first}! A Care Within Reach spot has opened for {message}After that it goes to the next pet waiting. Can''t make that day? Reply NO and you keep your place on the list. - Crzy4k9s & Cats 2')
       else '{}'::jsonb end
  || case when value ->> 'care_offer_yes' is null or value ->> 'care_offer_yes' like 'Wonderful, {first}! We''re holding that spot for you and will confirm the details shortly.%'
       then jsonb_build_object('care_offer_yes', 'Wonderful, {first}! That spot is yours. We''re setting up the visit now and will text you the details today. - Crzy4k9s & Cats 2')
       else '{}'::jsonb end
  || case when value ->> 'care_offer_gone' is null or value ->> 'care_offer_gone' like 'Thanks {first}! That spot has already gone%'
       then jsonb_build_object('care_offer_gone', 'Sorry {first}, that spot has already gone to the next pet on the list. You keep your place, and we''ll text when another opens. Thank you for getting back to us! - Crzy4k9s & Cats 2')
       else '{}'::jsonb end
  || case when value ? 'care_offer_no' then '{}'::jsonb
       else jsonb_build_object('care_offer_no', 'No problem, {first}. You keep your place on the list and we''ll text when the next spot opens. - Crzy4k9s & Cats 2') end
 where key = 'text_templates';

-- 3. Offering a time to the next pet on the list (a freed program visit, or any open time staff pick).
create or replace function private.care_offer_slot(p_staff uuid, p_start timestamptz, p_end timestamptz, p_species text,
                                                   p_appointment uuid default null, p_skip_member uuid default null, p_skip_client uuid default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare s jsonb := private.care_settings(); nxt public.care_members; hrs numeric; stop_h numeric; by_t timestamptz; new_id uuid;
        words text; loc timestamp; by_loc timestamp; today date := (now() at time zone 'America/Toronto')::date; pet_name text;
begin
  if p_staff is null or p_start is null or p_end is null or p_end <= p_start then return null; end if;
  stop_h := coalesce((s ->> 'offer_stop_hours')::numeric, 12);
  if p_start <= now() + make_interval(mins => (stop_h * 60)::int) then return null; end if;
  if exists (select 1 from public.care_offers o where o.staff_id = p_staff and o.slot_start = p_start and o.status in ('offered', 'accepted')) then return null; end if;
  if (select count(*) from public.care_offers o where o.staff_id = p_staff and o.slot_start = p_start) >= coalesce((s ->> 'offer_max')::int, 5) then return null; end if;
  -- The time must still be free for that groomer.
  if exists (select 1 from public.appointments b join public.appointment_staff x on x.appointment_id = b.id
              where x.staff_id = p_staff and b.status = 'booked' and b.starts_at < p_end and b.ends_at > p_start) then return null; end if;
  select m.* into nxt from public.care_members m join public.pets p on p.id = m.pet_id join public.clients c on c.id = m.client_id
   where m.status = 'waiting' and m.id is distinct from p_skip_member and m.client_id is distinct from p_skip_client
     and (p_species is null or p.species = p_species) and p.status = 'active'
     and c.status = 'active' and c.blocked_at is null and c.text_consent
     and not exists (select 1 from public.care_offers o where o.member_id = m.id
                      and ((o.staff_id = p_staff and o.slot_start = p_start) or o.status in ('offered', 'accepted')))
     and not exists (select 1 from public.care_visits cv join public.appointments b on b.id = cv.appointment_id
                      where cv.member_id = m.id and b.status = 'booked' and b.starts_at > now())
   order by private.care_need_rank(m.need), m.listed_at limit 1;
  if nxt.id is null then return null; end if;
  hrs := coalesce((s ->> 'offer_reply_hours')::numeric, 3);
  by_t := least(private.text_time(now()) + make_interval(mins => (hrs * 60)::int),
                p_start - make_interval(mins => (stop_h * 60)::int));
  insert into public.care_offers (member_id, appointment_id, staff_id, slot_start, slot_end, reply_by, species)
  values (nxt.id, p_appointment, p_staff, p_start, p_end, by_t, p_species) returning id into new_id;
  select name into pet_name from public.pets where id = nxt.pet_id;
  loc := p_start at time zone 'America/Toronto';
  by_loc := by_t at time zone 'America/Toronto';
  words := pet_name || ' on ' || trim(to_char(loc, 'FMDay, FMMonth FMDD')) || ' at ' || lower(trim(to_char(loc, 'FMHH12:MI AM')))
        || '. Reply YES by ' || lower(trim(to_char(by_loc, 'FMHH12:MI AM')))
        || case when by_loc::date = today then ' today' when by_loc::date = today + 1 then ' tomorrow'
                else ' on ' || trim(to_char(by_loc, 'FMDay')) end || ' to take it.';
  perform private.queue_text('care_offer', null, nxt.client_id, now(), words);
  return new_id;
end;
$$;
revoke all on function private.care_offer_slot(uuid, timestamptz, timestamptz, text, uuid, uuid, uuid) from public, anon, authenticated;

-- A late-cancelled program visit: offer its time (only while automatic offers are on).
create or replace function private.care_offer_next(p_appointment uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare a public.appointments; v public.care_visits; sp text;
begin
  if not coalesce((private.care_settings() ->> 'auto_offer')::boolean, false) then return null; end if;
  select * into a from public.appointments where id = p_appointment;
  select * into v from public.care_visits where appointment_id = p_appointment;
  if a.id is null or v.appointment_id is null or a.status <> 'cancelled' or v.kind = 'maintenance' then return null; end if;
  select p.species into sp from public.care_members m join public.pets p on p.id = m.pet_id where m.id = v.member_id;
  return private.care_offer_slot(v.staff_id, a.starts_at, a.ends_at, sp, a.id, v.member_id, a.client_id);
end;
$$;
revoke all on function private.care_offer_next(uuid) from public, anon, authenticated;

-- Pass an offer's time to the next pet (after a NO, or no answer in time).
create or replace function private.care_offer_pass(p_offer uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare o public.care_offers;
begin
  if not coalesce((private.care_settings() ->> 'auto_offer')::boolean, false) then return null; end if;
  select * into o from public.care_offers where id = p_offer;
  if o.id is null then return null; end if;
  return private.care_offer_slot(o.staff_id, o.slot_start, o.slot_end, o.species, o.appointment_id, null, null);
end;
$$;
revoke all on function private.care_offer_pass(uuid) from public, anon, authenticated;

-- Book the offered time for the pet. With a visit type chosen for the pet it books that; with none it books a
-- "Care Within Reach visit" for the whole offered time (her instruction, Dec 18: these are basic care, automate it).
-- Null = it couldn't be booked by itself (the time no longer fits, a rabies stop): the spot is then held for staff.
create or replace function private.care_book(p_offer uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare o public.care_offers; m public.care_members; pet public.pets; svc public.services; ends timestamptz; appt uuid; mins int;
begin
  select * into o from public.care_offers where id = p_offer;
  select * into m from public.care_members where id = o.member_id;
  select * into pet from public.pets where id = m.pet_id and status = 'active';
  select * into svc from public.services where id = m.service_id and active;
  if o.id is null or o.staff_id is null or pet.id is null then return null; end if;
  if svc.id is not null and svc.species <> 'any' and svc.species <> pet.species then svc := null; end if;
  if private.rabies_stop_on() and private.rabies_state(pet.id, private.local_date(o.slot_start)) in ('missing', 'not_vaccinated') then return null; end if;
  mins := case when svc.id is null then greatest(15, (extract(epoch from (o.slot_end - o.slot_start)) / 60)::int) else svc.planned_minutes end;
  ends := o.slot_start + make_interval(mins => mins);
  -- Staff offered this exact time (or it was a booked program visit), so the day-shape rules were theirs to pass,
  -- as with "Book anyway". Time off and two visits at once for one groomer are still refused.
  if exists (select 1 from public.time_off t where t.staff_id = o.staff_id and t.starts_at < ends and t.ends_at > o.slot_start) then
    return null;
  end if;
  begin
    insert into public.appointments (client_id, starts_at, ends_at, status, source, notes)
    values (pet.client_id, o.slot_start, ends, 'booked', 'client', 'Care Within Reach: took an offered spot by text')
    returning id into appt;
    insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, planned_minutes)
    values (appt, pet.id, svc.id, coalesce(svc.name, 'Care Within Reach visit'),
            case when svc.id is null then 0 else public.quote_price(svc.id, 0, 0) end, mins);
    insert into public.appointment_staff (appointment_id, staff_id) values (appt, o.staff_id);
    insert into public.care_visits (appointment_id, member_id, kind, staff_id) values (appt, m.id, 'reset', o.staff_id);
  exception when others then
    return null;
  end;
  update public.care_offers set booked_appointment = appt where id = o.id;
  return appt;
end;
$$;
revoke all on function private.care_book(uuid) from public, anon, authenticated;

-- An answer to an offer: 'booked', 'accepted' (held for staff), 'declined', 'gone' (too late), or null (no offer).
create or replace function private.care_offer_answer(p_client uuid, p_yes boolean)
returns text language plpgsql security definer set search_path = '' as $$
declare o public.care_offers;
begin
  select o2.* into o from public.care_offers o2 join public.care_members m on m.id = o2.member_id
   where m.client_id = p_client and o2.status in ('offered', 'expired') and o2.offered_at > now() - interval '2 days'
   order by (o2.status = 'offered') desc, o2.offered_at desc limit 1 for update of o2;
  if o.id is null then return null; end if;
  if o.status = 'expired' or o.reply_by < now() or o.slot_start <= now() then
    if not p_yes then return null; end if;
    update public.care_offers set status = 'expired', answered_at = coalesce(answered_at, now()) where id = o.id and status = 'offered';
    return 'gone';
  end if;
  if p_yes then
    update public.care_offers set status = 'accepted', answered_at = now() where id = o.id;
    if private.care_book(o.id) is not null then return 'booked'; end if;
    return 'accepted';
  end if;
  update public.care_offers set status = 'declined', answered_at = now() where id = o.id;
  perform private.care_offer_pass(o.id);
  return 'declined';
end;
$$;
revoke all on function private.care_offer_answer(uuid, boolean) from public, anon, authenticated;

create or replace function private.care_offers_tick()
returns int language plpgsql security definer set search_path = '' as $$
declare o record; n int := 0;
begin
  for o in select id from public.care_offers where status = 'offered' and reply_by < now() for update skip locked loop
    update public.care_offers set status = 'expired', answered_at = now() where id = o.id;
    perform private.care_offer_pass(o.id);
    n := n + 1;
  end loop;
  return n;
end;
$$;
revoke all on function private.care_offers_tick() from public, anon, authenticated;

-- Staff: offer an open time to the next pet on the list. Uses one of the month's spots (a warning staff can pass).
create or replace function public.staff_care_offer_time(p_staff uuid, p_start timestamptz, p_minutes int, p_species text default null, p_override boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s jsonb := private.care_settings(); cap int; n int; new_id uuid; d date;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if not coalesce((s ->> 'auto_offer')::boolean, false) then
    raise exception 'care_offers_off' using hint = 'Offer texts are switched off. Switch on automatic offers first.';
  end if;
  if p_species is not null and p_species not in ('dog', 'cat') then raise exception 'care_species'; end if;
  if p_minutes is null or p_minutes < 15 or p_minutes > 480 then raise exception 'care_minutes' using hint = 'Give the length in minutes (15 to 480).'; end if;
  if p_start <= now() + make_interval(mins => (coalesce((s ->> 'offer_stop_hours')::numeric, 12) * 60)::int) then
    raise exception 'care_too_soon' using hint = 'That time is too soon to offer by text. Call them instead.';
  end if;
  if exists (select 1 from public.appointments b join public.appointment_staff x on x.appointment_id = b.id
              where x.staff_id = p_staff and b.status = 'booked' and b.starts_at < p_start + make_interval(mins => p_minutes) and b.ends_at > p_start) then
    raise exception 'care_time_taken' using hint = 'That groomer already has a visit at that time.';
  end if;
  d := (p_start at time zone 'America/Toronto')::date;
  cap := coalesce((s ->> 'spots_per_groomer')::int, 2);
  n := private.care_spots_used(p_staff, d);
  if n >= cap and not p_override then
    raise exception 'care_spots_full' using hint = 'That groomer''s ' || cap || ' spots for ' || trim(to_char(d, 'FMMonth')) || ' are taken.';
  end if;
  new_id := private.care_offer_slot(p_staff, p_start, p_start + make_interval(mins => p_minutes), p_species);
  return jsonb_build_object('offered', new_id is not null, 'offer', new_id,
    'to', (select p.name from public.care_offers o join public.care_members m on m.id = o.member_id join public.pets p on p.id = m.pet_id where o.id = new_id));
end;
$$;
revoke all on function public.staff_care_offer_time(uuid, timestamptz, int, text, boolean) from public, anon;
grant execute on function public.staff_care_offer_time(uuid, timestamptz, int, text, boolean) to authenticated;

-- 4. Staff: save details (now with the visit type to book), and the board (now with applications).
create or replace function public.staff_care_save(p jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare mid uuid := nullif(p ->> 'id', '')::uuid; v_client uuid; v_pet uuid := nullif(p ->> 'pet', '')::uuid;
        v_need text := coalesce(nullif(p ->> 'need', ''), 'overdue'); v_pick numeric := round(coalesce(nullif(p ->> 'pick', '')::numeric, 0), 2);
        v_svc uuid := nullif(p ->> 'service', '')::uuid;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if v_need not in ('urgent', 'overdue', 'maintenance') then raise exception 'care_need' using hint = 'Pick how urgent the pet''s need is.'; end if;
  if v_pick < 0 or v_pick > 500 then raise exception 'care_pick' using hint = 'Their pick must be $0 or more.'; end if;
  if v_svc is not null and not exists (select 1 from public.services where id = v_svc and active) then
    raise exception 'care_service' using hint = 'Pick a service from the menu.';
  end if;
  if mid is null then
    select client_id into v_client from public.pets where id = v_pet and merged_into is null;
    if v_client is null then raise exception 'care_pet' using hint = 'Pick the pet.'; end if;
    if exists (select 1 from public.care_members where pet_id = v_pet and status not in ('ended', 'declined')) then
      raise exception 'care_already' using hint = 'This pet is already in the program.';
    end if;
    insert into public.care_members (client_id, pet_id, need, pick, staff_id, service_id, referred_by, note, created_by)
    values (v_client, v_pet, v_need, v_pick, nullif(p ->> 'staff', '')::uuid, v_svc, nullif(btrim(coalesce(p ->> 'referred_by', '')), ''),
            nullif(btrim(coalesce(p ->> 'note', '')), ''), (select auth.uid()))
    returning id into mid;
  else
    update public.care_members set need = v_need, pick = v_pick, staff_id = nullif(p ->> 'staff', '')::uuid, service_id = v_svc,
           referred_by = nullif(btrim(coalesce(p ->> 'referred_by', '')), ''), note = nullif(btrim(coalesce(p ->> 'note', '')), ''),
           updated_at = now()
     where id = mid;
    if not found then raise exception 'care_member' using hint = 'That pet isn''t in the program.'; end if;
  end if;
  return mid;
end;
$$;

create or replace function public.staff_care_board()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s jsonb := private.care_settings(); today date := (now() at time zone 'America/Toronto')::date;
        d1 date; d2 date; res jsonb;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  d1 := private.care_day(today);
  if d1 < today then d1 := private.care_day((date_trunc('month', today) + interval '1 month')::date); end if;
  d2 := private.care_day((date_trunc('month', d1) + interval '1 month')::date);
  with m as (
    select cm.*, btrim(c.first_name || ' ' || coalesce(c.last_name, '')) as client, p.name as pet, p.species, p.weight_lbs,
           st.display_name as groomer, sv.name as service,
           (select count(*) from public.pet_uploads u where u.pet_id = cm.pet_id and u.kind = 'photo') as photos,
           (select jsonb_build_object('id', a.id, 'starts_at', a.starts_at, 'kind', v.kind)
              from public.care_visits v join public.appointments a on a.id = v.appointment_id
             where v.member_id = cm.id and a.status = 'booked' and a.starts_at > now() - interval '12 hours'
             order by a.starts_at limit 1) as next_visit,
           (select max(a.starts_at) from public.care_visits v join public.appointments a on a.id = v.appointment_id
             where v.member_id = cm.id and a.status = 'done') as last_visit,
           (select count(*) from public.care_visits v join public.appointments a on a.id = v.appointment_id
             where v.member_id = cm.id and v.kind = 'full' and a.status in ('booked', 'done')
               and a.starts_at > now() - interval '12 months') as fulls
      from public.care_members cm join public.clients c on c.id = cm.client_id join public.pets p on p.id = cm.pet_id
      left join public.staff st on st.id = cm.staff_id left join public.services sv on sv.id = cm.service_id
  ), j as (
    select m.status, m.need, m.listed_at, m.ended_at, m.created_at, jsonb_build_object('id', m.id, 'client_id', m.client_id, 'client', m.client,
      'pet_id', m.pet_id, 'pet', m.pet, 'species', m.species, 'weight_lbs', m.weight_lbs, 'need', m.need, 'status', m.status,
      'pick', m.pick, 'staff_id', m.staff_id, 'groomer', m.groomer, 'service_id', m.service_id, 'service', m.service,
      'referred_by', m.referred_by, 'note', m.note, 'needs', to_jsonb(m.needs), 'client_note', m.client_note, 'source', m.source,
      'misses', m.misses, 'listed_at', m.listed_at, 'review_on', m.review_on, 'review_due', m.review_on <= today,
      'consent_at', m.consent_at, 'consent_name', m.consent_name, 'photos', m.photos, 'next_visit', m.next_visit,
      'last_visit', m.last_visit, 'fulls', m.fulls, 'ended_reason', m.ended_reason, 'ended_at', m.ended_at) as row
      from m
  )
  select jsonb_build_object(
    'settings', s,
    'care_days', jsonb_build_array(d1, d2),
    'spots', coalesce((select jsonb_agg(jsonb_build_object('staff_id', st.id, 'name', st.display_name,
                 'this', private.care_spots_used(st.id, d1), 'next', private.care_spots_used(st.id, d2),
                 'ongoing', (select count(*) from public.care_members x where x.status = 'ongoing' and x.staff_id = st.id))
                 order by st.display_name desc)
               from public.staff st where st.active and st.role not in ('reviewer', 'accountant')
                 and exists (select 1 from public.appointment_staff x where x.staff_id = st.id)), '[]'::jsonb),
    'applied', coalesce((select jsonb_agg(row order by created_at) from j where status = 'applied'), '[]'::jsonb),
    'waiting', coalesce((select jsonb_agg(row order by private.care_need_rank(need), listed_at) from j where status = 'waiting'), '[]'::jsonb),
    'ongoing', coalesce((select jsonb_agg(row order by row ->> 'client') from j where status = 'ongoing'), '[]'::jsonb),
    'served', coalesce((select jsonb_agg(row order by listed_at desc) from j where status = 'served'), '[]'::jsonb),
    'closed', coalesce((select jsonb_agg(row order by ended_at desc nulls last) from
                 (select * from j where status in ('ended', 'declined') order by ended_at desc nulls last limit 30) z), '[]'::jsonb),
    'offers', coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'member_id', o.member_id, 'status', o.status,
                 'slot_start', o.slot_start, 'slot_end', o.slot_end, 'reply_by', o.reply_by, 'staff_id', o.staff_id,
                 'booked', o.booked_appointment is not null,
                 'client_id', cm.client_id, 'pet_id', cm.pet_id, 'pet', p.name,
                 'client', btrim(c.first_name || ' ' || coalesce(c.last_name, ''))) order by o.slot_start)
               from public.care_offers o join public.care_members cm on cm.id = o.member_id
               join public.clients c on c.id = cm.client_id join public.pets p on p.id = cm.pet_id
              where o.status in ('offered', 'accepted') and o.slot_start > now()), '[]'::jsonb))
    into res;
  return res;
end;
$$;

-- "Put on the waiting list" from an application starts their place in line now.
create or replace function private.care_list_from_application()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if old.status = 'applied' and new.status = 'waiting' then new.listed_at := now(); end if;
  return new;
end;
$$;
revoke all on function private.care_list_from_application() from public, anon, authenticated;
drop trigger if exists care_members_from_application on public.care_members;
create trigger care_members_from_application before update of status on public.care_members
  for each row execute function private.care_list_from_application();

-- 5. Client site. Everything answers "off" unless care_program.applications is 'on' (or 'paused').
create or replace function public.site_care(p_code text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s jsonb := private.care_settings(); mode text; c public.clients;
begin
  mode := coalesce(s ->> 'applications', 'off');
  if mode not in ('on', 'paused') then return jsonb_build_object('on', false); end if;
  c := private.client_by_code(p_code);
  return jsonb_build_object('on', true, 'paused', mode = 'paused', 'name', coalesce(s ->> 'name', 'Care Within Reach'),
    'picks', s -> 'picks', 'maintenance_fee', s -> 'maintenance_fee',
    'form', (select value from public.app_settings where key = 'care_form'),
    'known', c.id is not null,
    'signed_in', c.id is not null and c.auth_user_id is not null and c.auth_user_id = (select auth.uid()),
    'pets', case when c.id is null then '[]'::jsonb else coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name,
                 'species', p.species, 'weight_lbs', p.weight_lbs,
                 'photos', (select count(*) from public.pet_uploads u where u.pet_id = p.id and u.kind = 'photo'),
                 'status', (select m.status from public.care_members m where m.pet_id = p.id and m.status not in ('ended', 'declined') limit 1))
                 order by p.name)
               from public.pets p where p.client_id = c.id and p.status = 'active' and p.merged_into is null), '[]'::jsonb) end);
end;
$$;
revoke all on function public.site_care(text) from public;
grant execute on function public.site_care(text) to anon, authenticated;

create or replace function public.site_care_apply(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s jsonb := private.care_settings(); c public.clients := private.client_by_code(p ->> 'code'); pet public.pets;
        v_pick numeric; v_needs text[]; v_name text := left(private.site_clean(p ->> 'signed_as'), 120); form jsonb;
begin
  if private.site_clean(p ->> 'website') is not null then return jsonb_build_object('ok', true); end if;   -- spam trap
  if coalesce(s ->> 'applications', 'off') <> 'on' then
    return jsonb_build_object('ok', false, 'why', case when s ->> 'applications' = 'paused' then 'paused' else 'off' end);
  end if;
  if c.id is null then return jsonb_build_object('ok', false, 'why', 'notfound'); end if;
  if c.blocked_at is not null or c.status <> 'active' then return jsonb_build_object('ok', false, 'why', 'call'); end if;
  begin
    select * into pet from public.pets where id = (p ->> 'pet')::uuid and client_id = c.id and status = 'active' and merged_into is null;
    v_pick := round((p ->> 'pick')::numeric, 2);
  exception when others then return jsonb_build_object('ok', false, 'why', 'pet');
  end;
  if pet.id is null then return jsonb_build_object('ok', false, 'why', 'pet'); end if;
  if v_pick is null or v_pick < 0 or v_pick > 500 then return jsonb_build_object('ok', false, 'why', 'pick'); end if;
  if coalesce((p ->> 'honour')::boolean, false) is not true then return jsonb_build_object('ok', false, 'why', 'honour'); end if;
  if coalesce((p ->> 'agree')::boolean, false) is not true or v_name is null then return jsonb_build_object('ok', false, 'why', 'sign'); end if;
  if exists (select 1 from public.care_members where pet_id = pet.id and status not in ('ended', 'declined')) then
    return jsonb_build_object('ok', false, 'why', 'already');
  end if;
  if (select count(*) from public.care_members where client_id = c.id and source = 'client' and created_at > now() - interval '1 day') >= 6
     or (select count(*) from public.care_members where source = 'client' and created_at > now() - interval '10 minutes') >= 30 then
    return jsonb_build_object('ok', false, 'why', 'busy');
  end if;
  select coalesce(array_agg(x), '{}') into v_needs from jsonb_array_elements_text(case when jsonb_typeof(p -> 'needs') = 'array' then p -> 'needs' else '[]'::jsonb end) x
   where x in ('matting', 'nails', 'bath', 'skin', 'eyes', 'senior', 'other');
  select value into form from public.app_settings where key = 'care_form';
  insert into public.care_members (client_id, pet_id, status, need, pick, referred_by, needs, client_note, source,
                                   consent_at, consent_name, consent_version)
  values (c.id, pet.id, 'applied',
          -- A starting suggestion only, from what they ticked. Staff set the real level from the photos.
          case when v_needs && array['matting', 'eyes'] then 'urgent' when v_needs && array['nails', 'bath', 'skin', 'senior'] then 'overdue' else 'maintenance' end,
          v_pick, left(private.site_clean(p ->> 'referred_by'), 120), v_needs,
          left(private.site_clean(p ->> 'note'), 1000), 'client', now(), v_name, form ->> 'version');
  return jsonb_build_object('ok', true);
end;
$$;
revoke all on function public.site_care_apply(jsonb) from public;
grant execute on function public.site_care_apply(jsonb) to anon, authenticated;

-- 6. Replies to an offer: same function as 20261219020000, with the booked case and a reply to NO.
create or replace function public.texts_incoming(p_from text, p_body text, p_quo_id text, p_at timestamp with time zone DEFAULT now())
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cid uuid; v_phone text := private.e164(p_from); new_id uuid; word text := upper(btrim(coalesce(p_body, '')));
        c public.clients; eo public.earlier_offers; nxt uuid; rx text; quoted text; staffing boolean := false; handled boolean := false; human boolean; via_alt boolean := false; pickup boolean := false; care text;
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
  -- Shauntra or Ellice replied in the last 3 hours (Quo app or staff screen): the helper still answers questions
  -- (address, hours, times…), but never adds a text of its own ("hello", "passed along") while they're talking.
  staffing := exists (select 1 from public.text_sessions where phone = v_phone and kind = 'staff' and updated_at > now() - interval '3 hours');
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
  if staffing then return new_id; end if;   -- they're talking with Shauntra or Ellice: no extra text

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
