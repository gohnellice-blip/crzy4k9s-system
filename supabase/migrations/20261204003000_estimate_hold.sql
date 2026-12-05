-- =====================================================================
-- Estimate pending, and estimates that are honest about timing (Ellice, Dec 4)
--
-- Plain English:
--   * A pet can be put on "estimate pending" (pets.estimate_hold, with a short
--     reason). While it's on: the client never sees a price for that pet
--     (online times, Plan the year, texts), the text helper passes price
--     questions to Shauntra and Ellice, and every booking waits for an OK.
--     Staff set or clear it from the pet's 💲 box on an appointment.
--   * Text helper "how much?": the estimate now says when it's good until
--     ("if Harry comes in by Jan 8; after that, catch-up pricing applies"),
--     includes catch-up / reset if the pet is already overdue, and uses the
--     booked visit's estimate if one is booked. Every price text ends with
--     "Estimates are subject to change based on condition."
--   * Online booking now reports the pet's kept price (it showed the menu
--     price on the confirmation, though the visit itself was saved right).
-- =====================================================================

alter table public.pets add column if not exists estimate_hold text
  check (estimate_hold is null or length(btrim(estimate_hold)) between 1 and 200);
comment on column public.pets.estimate_hold is 'Estimate pending: no price shown to the client, bookings wait for OK. Text = reason (staff only).';

create or replace function private.estimate_held(p_pet uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select estimate_hold is not null from public.pets where id = p_pet), false)
$$;
revoke all on function private.estimate_held(uuid) from public;

update public.app_settings set value = value || jsonb_build_object(
  'price',        'Hi {first}! The estimate for {pet}''s {service} is {price} + HST if {pet} comes in by {by}. After that, catch-up pricing applies. Estimates are subject to change based on condition.',
  'price_late',   'Hi {first}! The estimate for {pet}''s {service} is {price} + HST. That includes {timing} pricing, as it''s been a while since {pet}''s last visit. Estimates are subject to change based on condition.',
  'price_plain',  'Hi {first}! The estimate for {pet}''s {service} is {price} + HST. Estimates are subject to change based on condition.',
  'price_booked', 'Hi {first}! The estimate for {pet}''s visit on {day} is {price} + HST. Estimates are subject to change based on condition.')
 where key = 'helper_templates';

create or replace function public.site_book(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  pet public.pets; svc public.services;
  starts timestamptz; d date; late integer; mode text; instant boolean; first_visit boolean;
  who uuid[]; appt uuid; price numeric; x uuid;
  today date := (now() at time zone 'America/Toronto')::date;
  answers text := left(private.site_clean(p ->> 'answers'), 800);
  client_notes text := nullif(left(btrim(coalesce(p ->> 'notes', '')), 500), '');
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  begin
    select * into pet from public.pets where id = (p ->> 'pet')::uuid and client_id = c.id and status = 'active';
    select * into svc from public.services where id = (p ->> 'service')::uuid and active and online_bookable and not needs_consult;
    starts := ((p ->> 'start')::timestamp) at time zone 'America/Toronto';
  exception when others then return jsonb_build_object('ok', false, 'error', 'bad');
  end;
  if pet.id is null or svc.id is null or starts is null then return jsonb_build_object('ok', false, 'error', 'bad'); end if;
  if exists (select 1 from public.pet_health h where h.pet_id = pet.id and h.rabies_status = 'not_vaccinated') then
    return jsonb_build_object('ok', false, 'error', 'rabies');
  end if;
  if svc.species <> 'any' and svc.species <> pet.species then return jsonb_build_object('ok', false, 'error', 'service'); end if;
  if (p ->> 'flagged') = 'true' and (p ->> 'acknowledged') is distinct from 'true' then
    return jsonb_build_object('ok', false, 'error', 'acknowledge');
  end if;
  d := private.local_date(starts);
  if d < today or d > today + 60 then return jsonb_build_object('ok', false, 'error', 'date'); end if;
  perform set_config('crzy.skip_rules', '', true);
  if not exists (select 1 from private.client_starts(pet.id, svc.id, d) t where t = starts) then
    return jsonb_build_object('ok', false, 'error', 'taken');
  end if;
  if svc.groomers_needed = 2 then
    select array_agg(staff_id) into who from private.groomers_for(svc.id, pet.species);
  else
    select array[staff_id] into who from private.groomers_for(svc.id, pet.species) where role = 'lead' limit 1;
  end if;

  late := private.days_late_for(pet.id, d);
  price := private.price_for(pet.id, svc.id, late);  -- kept price if the pet has one
  first_visit := not exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                              where i.pet_id = pet.id and a.status = 'done');
  mode := coalesce((select value #>> '{}' from public.app_settings where key = 'client_booking'), 'approve');
  instant := not first_visit and pet.estimate_hold is null and (p ->> 'flagged') is distinct from 'true' and (mode = 'instant'
          or (mode = 'instant_on_plan' and exists (
                select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                 where i.pet_id = pet.id and a.status = 'done' and a.starts_at > starts - interval '56 days')));

  insert into public.appointments (client_id, starts_at, ends_at, status, source, notes)
  values (c.id, starts, starts + make_interval(mins => svc.planned_minutes),
          case when instant then 'booked' else 'requested' end, 'client',
          nullif(concat_ws(E'\n', client_notes, case when answers is not null then 'Online answers: ' || answers end,
                           case when (p ->> 'earlier') = 'true' then 'Wants an earlier time if one opens up' end), ''))
  returning id into appt;
  insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, planned_minutes, notes)
  values (appt, pet.id, svc.id, svc.name, price, svc.planned_minutes,
          case when late between 8 and 28 then 'Catch-up' when late > 28 then 'Reset' end);
  foreach x in array who loop
    insert into public.appointment_staff (appointment_id, staff_id) values (appt, x);
  end loop;

  -- "Anything you don't want?" goes on the pet's staff notes too.
  if private.site_clean(p ->> 'dontWant') is not null then
    insert into public.pet_care_notes (pet_id, appointment_id, kind, body)
    values (pet.id, appt, 'owner_does_not_want', left(private.site_clean(p ->> 'dontWant'), 500));
  end if;

  -- A new client's first visit: tell the groomer(s) straight away, on the staff screen.
  if first_visit then
    foreach x in array who loop
      insert into public.staff_notes (author_id, to_id, body)
      values (null, x, left('🆕 New client booked online: ' || btrim(c.first_name || ' ' || coalesce(c.last_name, '')) || ' · '
        || pet.name || ' · ' || svc.name || ' · ' || to_char(starts at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM')
        || case when instant then '' else ' (waiting for approval)' end, 500));
    end loop;
  end if;

  insert into public.requests (kind, client_id, appointment_id, status, details)
  values ('appointment', c.id, appt, case when instant then 'approved' else 'pending' end, jsonb_build_object(
    'pet', pet.name, 'service', svc.name,
    'summary', to_char(starts at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM'),
    'estimate', price, 'online', true,
    'notes', client_notes, 'answers', answers,
    'earlier', case when (p ->> 'earlier') = 'true' then 'Yes: tell them if an earlier time opens up' end, 'dontWant', left(private.site_clean(p ->> 'dontWant'), 500),
    'flags', nullif(left(private.site_clean(p ->> 'flagText'), 500), ''),
    'booked', case when instant then 'Booked instantly online'
                   when pet.estimate_hold is not null then 'Waiting for approval (estimate pending: ' || pet.estimate_hold || ')'
                   when (p ->> 'flagged') = 'true' then 'Waiting for approval (flagged: see their answers)'
                   when first_visit then 'Waiting for approval (first visit)'
                   else 'Waiting for approval' end));

  return jsonb_build_object('ok', true, 'status', case when instant then 'booked' else 'requested' end,
    'when', to_char(starts at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'estimate', case when pet.estimate_hold is null then price end, 'service', svc.name, 'pet', pet.name);
end;
$$;

create or replace function public.site_available(p_code text, p_pet uuid, p_service uuid, p_from date, p_days integer default 7)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p_code);
  today date := (now() at time zone 'America/Toronto')::date;
  d date; result jsonb := '[]'::jsonb; times jsonb; late integer;
  svc public.services;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  if not exists (select 1 from public.pets where id = p_pet and client_id = c.id and status = 'active') then
    return jsonb_build_object('ok', false, 'error', 'pet');
  end if;
  select * into svc from public.services where id = p_service and active and online_bookable and not needs_consult;
  if svc.id is null then return jsonb_build_object('ok', false, 'error', 'service'); end if;
  perform set_config('crzy.skip_rules', '', true);  -- clients never skip rules
  for d in select generate_series(greatest(coalesce(p_from, today), today),
                                  least(greatest(coalesce(p_from, today), today) + least(greatest(coalesce(p_days, 7), 1), 14) - 1, today + 60),
                                  interval '1 day')::date loop
    select coalesce(jsonb_agg(to_char(t at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI') order by t), '[]'::jsonb)
      into times from private.client_starts(p_pet, p_service, d) t;
    late := private.days_late_for(p_pet, d);
    result := result || jsonb_build_object('date', d, 'times', times,
      'estimate', case when not private.estimate_held(p_pet) then private.price_for(p_pet, p_service, late) end,
      'timing', case when late between 8 and 28 then 'Catch-up' when late > 28 then 'Reset' else '' end);
  end loop;
  return jsonb_build_object('ok', true, 'days', result, 'last_day', today + 60);
end;
$$;

create or replace function public.site_plans(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  return jsonb_build_object('ok', true, 'plans', coalesce((select jsonb_agg(jsonb_build_object(
      'id', pl.id, 'pet', p.name, 'species', p.species, 'service', s.name, 'weeks', pl.interval_weeks,
      'groomer', coalesce(st.display_name, ''),
      'estimate', case when not private.estimate_held(pl.pet_id) then private.price_for(pl.pet_id, s.id, 0) end,
      'visits', (select jsonb_agg(to_char(i.starts_at at time zone 'America/Toronto', 'FMDy Mon FMDD, YYYY "at" FMHH12:MI AM') order by i.starts_at)
                   from public.schedule_plan_items i where i.plan_id = pl.id)) order by pl.created_at)
    from public.schedule_plans pl join public.pets p on p.id = pl.pet_id join public.services s on s.id = pl.service_id
    left join public.staff st on st.id = pl.staff_id
   where pl.client_id = c.id and pl.status = 'sent'), '[]'::jsonb));
end;
$$;

create or replace function private.text_helper(c public.clients, p_phone text, p_body text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare t text := lower(btrim(coalesce(p_body, ''))); s public.text_sessions; day date; pets record; npets int;
        pet_id uuid; petname text; petlist text; a public.appointments; svc public.services; price numeric; g text;
        late integer; last_visit date; booked_at timestamptz; pp uuid;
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
