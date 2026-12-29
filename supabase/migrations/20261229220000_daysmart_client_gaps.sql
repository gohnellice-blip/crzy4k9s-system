-- Clients from DaySmart get the same service as clients booked here (Dec 29).
-- Visits brought over from DaySmart have no menu service on their line, so rules that looked for one saw "never groomed".
-- Rules only: this migration changes no visit, price, length or text.
--   1. booking_rule: a DaySmart groom counts as a groom, so regulars see every open time, not only the last spot of the day.
--   2. vip_visit_status, touch_up_status: a DaySmart groom counts, so VIPs can book their complimentary Touch-Up Visit.
--   3. site_history: past DaySmart visits never closed there are shown too (still not closed or marked paid here).
--      Typed-in DaySmart lines (staff reminders, names) show to clients as "Visit".
--   4. usual_service, text_helper, site_booking_options, site_recommend: the text helper and "Same as last time" work
--      from DaySmart visits. The helper quotes monthly services at the price a booking would get.
--   5. site_add_ons, site_add_on: add-ons that need a bath are offered on DaySmart grooms.
--   6. change_item_service: a DaySmart line keeps the pet's kept price for monthly services.

-- Did this visit happen? Done, or a DaySmart visit from an earlier day that was never closed there.
create or replace function private.visit_happened(a public.appointments)
 returns boolean
 language sql
 stable
 set search_path to ''
as $function$
  select a.status = 'done'
      or (a.status = 'booked' and a.source = 'daysmart' and private.local_date(a.starts_at) < private.local_date(now()))
$function$;
revoke all on function private.visit_happened(public.appointments) from public;

-- What a client reads for a DaySmart line: the service as it was written, or "Visit" if anything but service words was typed in.
create or replace function private.daysmart_words(p_description text)
 returns text
 language sql
 immutable
 set search_path to ''
as $function$
  select case when d <> '' and not exists (
      select 1 from regexp_split_to_table(lower(regexp_replace(d, '[^A-Za-z]+', ' ', 'g')), ' ') w
       where w <> '' and w <> all (array['nail','nails','trim','trimming','program','feline','extraordinaire','full','service','grooming','groom',
         'small','medium','large','x','long','short','hair','haired','hairless','dog','shedding','bath','and','tidy','hand','stripping','partial',
         'then','some','frequent','flyer','complimentary','free','ear','eye','cleaning','combing','session','consultation','spa','package','premium',
         'show','ring','line','caviar','upgrade','hydro','ozone','therapy','add','on','buffing','sanitary','belly','shave','matting','removal',
         'area','spot','lion','cut','haircut','puppy','kitten','up','to','months','of','age','paw','triple','oil','application','themed','photo',
         'first','medicated','quick','workshop']))
      and d !~* '(no show|\$)' then d else 'Visit' end
    from (select btrim(regexp_replace(coalesce(p_description, ''), '\s+', ' ', 'g')) d) x
$function$;
revoke all on function private.daysmart_words(text) from public;

CREATE OR REPLACE FUNCTION private.booking_rule(p_pet uuid, p_svc uuid, p_day date, p_last text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s public.services; seen boolean; last_groom date;
begin
  select * into s from public.services where id = p_svc;
  if s.id is null then return jsonb_build_object('mode', 'request', 'why', 'service'); end if;
  if s.category = 'consult' then return jsonb_build_object('mode', 'instant', 'why', 'consult'); end if;
  if s.category = 'program' then return jsonb_build_object('mode', 'instant', 'why', 'puppy'); end if;
  -- 109: À la carte (brushing / combing, small area matting): pets we know = instant;
  -- new-to-us dog = last spot of the day; new-to-us cat = a request (cats instant only if known).
  if s.visit_type = 'alacarte' then
    if exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                where i.pet_id = p_pet and a.status = 'done') then
      return jsonb_build_object('mode', 'instant', 'why', 'alacarte_known');
    end if;
    return case when (select species from public.pets where id = p_pet) = 'cat'
                then jsonb_build_object('mode', 'request', 'why', 'new_cat')
                else jsonb_build_object('mode', 'end_of_day', 'why', 'new') end;
  end if;
  if s.category not in ('groom', 'bath_tidy') then return jsonb_build_object('mode', 'instant', 'why', 'not_groom'); end if;
  seen := exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                   where i.pet_id = p_pet and private.visit_happened(a));
  if seen then
    select max(private.local_date(a.starts_at)) into last_groom
      from public.appointments a join public.appointment_items i on i.appointment_id = a.id
     where i.pet_id = p_pet and (a.status = 'done' or (a.status = 'booked' and a.ends_at < now()))
       and private.is_groom_line(i.service_id, i.description)
       and private.local_date(a.starts_at) <= p_day;
    if last_groom is null then return jsonb_build_object('mode', 'end_of_day', 'why', 'first_groom'); end if;
    if p_day - last_groom <= 84 then return jsonb_build_object('mode', 'instant', 'why', 'on_plan', 'days', p_day - last_groom); end if;
    return jsonb_build_object('mode', 'end_of_day', 'why', 'over12', 'days', p_day - last_groom);
  end if;
  if coalesce(p_last, '') in ('within8', 'within12', 'under2', '8to10') then
    return jsonb_build_object('mode', 'end_of_day', 'why', 'new');
  end if;
  return jsonb_build_object('mode', 'request', 'why', 'new_long');
end;
$function$;

CREATE OR REPLACE FUNCTION private.days_since_groom(p_pet uuid)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select (current_date - max(private.local_date(a.starts_at)))::integer
    from public.appointments a
    join public.appointment_items i on i.appointment_id = a.id
   where i.pet_id = p_pet and private.visit_happened(a) and private.is_groom_line(i.service_id, i.description)
$function$;

CREATE OR REPLACE FUNCTION private.vip_visit_status(p_pet uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare pet public.pets; last_groom timestamptz;
begin
  select * into pet from public.pets where id = p_pet and status = 'active';
  if pet.id is null then return 'not_member'; end if;
  if not (private.client_rewards(pet.client_id) ->> 'member')::boolean then return 'not_member'; end if;
  select max(a.starts_at) into last_groom
    from public.appointment_items i join public.appointments a on a.id = i.appointment_id
    left join public.services s on s.id = i.service_id
   where i.pet_id = p_pet and (s.category in ('groom', 'bath_tidy') or (i.service_id is null and private.is_groom_line(null, i.description)))
     and (a.status = 'done' or (a.status = 'booked' and a.ends_at < now()));
  if last_groom is null then return 'no_groom'; end if;
  if exists (select 1 from public.appointment_items i join public.appointments a on a.id = i.appointment_id
              where i.pet_id = p_pet and i.perk = 'vip_visit' and a.status in ('requested', 'booked', 'done')
                and a.starts_at > last_groom) then
    return 'used';
  end if;
  return 'ok';
end;
$function$;

CREATE OR REPLACE FUNCTION private.touch_up_status(p_pet uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare pet public.pets; last_groom timestamptz; today date := (now() at time zone 'America/Toronto')::date;
begin
  select * into pet from public.pets where id = p_pet and status = 'active';
  if pet.id is null then return 'no_schedule'; end if;
  if not exists (
    select 1 from public.schedule_plans pl join public.services s on s.id = pl.service_id
     where pl.pet_id = p_pet and pl.status in ('approved', 'booked') and pl.interval_weeks <= 6
       and s.category in ('groom', 'bath_tidy', 'specialist')
       and exists (select 1 from public.schedule_plan_items it where it.plan_id = pl.id
                    and private.local_date(it.starts_at) >= today - 63)) then
    return 'no_schedule';
  end if;
  select max(a.starts_at) into last_groom
    from public.appointment_items i join public.appointments a on a.id = i.appointment_id
    left join public.services s on s.id = i.service_id
   where i.pet_id = p_pet and (s.category in ('groom', 'bath_tidy', 'specialist') or (i.service_id is null and private.is_groom_line(null, i.description)))
     and (a.status = 'done' or (a.status = 'booked' and a.ends_at < now()));
  if last_groom is null then return 'no_groom'; end if;
  -- Counted by the menu item, so a Touch-Up booked by staff counts too.
  if exists (select 1 from public.appointment_items i join public.appointments a on a.id = i.appointment_id
              where i.pet_id = p_pet and i.service_id = private.touch_up_service()
                and a.status in ('requested', 'booked', 'done') and a.starts_at > last_groom) then
    return 'used';
  end if;
  return 'ok';
end;
$function$;

CREATE OR REPLACE FUNCTION private.usual_service(p_pet uuid)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select s.id from public.appointments a join public.appointment_items i on i.appointment_id = a.id
    join public.services s on s.id = coalesce(i.service_id, private.daysmart_service(i.pet_id, i.description))
   where i.pet_id = p_pet and a.status in ('done', 'booked') and s.active and s.online_bookable and not s.needs_consult
     and s.category in ('groom', 'bath_tidy', 'nails', 'program')
     -- A DaySmart line: only when its price is certain (the pet's own kept price, or a monthly service) and the size still fits.
     and (i.service_id is not null or (
           (s.program_family is not null or exists (select 1 from public.pet_kept_prices k where k.pet_id = p_pet and k.kind = s.category))
           and not exists (select 1 from public.pets p where p.id = p_pet and p.weight_lbs > s.max_lbs)))
   order by private.visit_happened(a) desc, a.starts_at desc limit 1
$function$;

CREATE OR REPLACE FUNCTION private.text_helper(c clients, p_phone text, p_body text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
    price := private.service_price(pet_id, svc.id, private.local_date(now()), late);
    select max(private.local_date(a2.starts_at)) into last_visit
      from public.appointments a2 join public.appointment_items i on i.appointment_id = a2.id
     where i.pet_id = pp and private.visit_happened(a2);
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
$function$;

CREATE OR REPLACE FUNCTION public.site_booking_options(p_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.clients := private.client_by_code(p_code); g jsonb;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  g := private.booking_gate(c.id);
  if g is not null then return g; end if;
  return jsonb_build_object('ok', true,
    'fees', private.open_fees(c.id),
    'mode', coalesce((select value #>> '{}' from public.app_settings where key = 'client_booking'), 'approve'),
    'pets', coalesce((select jsonb_agg(jsonb_build_object(
        'id', p.id, 'name', p.name, 'species', p.species, 'breed', coalesce(p.breed, ''),
        'coat', coalesce(p.coat_type, ''), 'weight', p.weight_lbs,
        'rabies', coalesce((select h.rabies_status from public.pet_health h where h.pet_id = p.id), 'unknown'),
        'months', private.pet_age_months(p.id),
        'groomDays', private.days_since_groom(p.id),
        'seen', exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                         where i.pet_id = p.id and private.visit_happened(a)),
        'suggested', (select s.id from public.appointment_items i join public.appointments a on a.id = i.appointment_id
                       join public.services s on s.id = coalesce(i.service_id, private.daysmart_service(i.pet_id, i.description))
                      where i.pet_id = p.id and a.status in ('done', 'booked') and s.online_bookable and s.active and not s.needs_consult
                      order by a.starts_at desc limit 1),
        'lastService', (select s.name from public.appointment_items i join public.appointments a on a.id = i.appointment_id
                         join public.services s on s.id = coalesce(i.service_id, private.daysmart_service(i.pet_id, i.description))
                        where i.pet_id = p.id and a.status in ('done', 'booked') and s.active and s.online_bookable and not s.needs_consult
                          and (s.category in ('groom', 'bath_tidy', 'nails') or s.visit_type = 'alacarte')
                        order by a.starts_at desc limit 1),
        -- "Same as last time" for a dog whose last groom came from DaySmart: we still need the coat type.
        'sameNeedsCoat', p.species = 'dog' and coalesce(p.coat_type, '') = '' and coalesce((
             select i.service_id is null and s.category in ('groom', 'bath_tidy')
               from public.appointment_items i join public.appointments a on a.id = i.appointment_id
               join public.services s on s.id = coalesce(i.service_id, private.daysmart_service(i.pet_id, i.description))
              where i.pet_id = p.id and a.status in ('done', 'booked') and s.active and s.online_bookable and not s.needs_consult
                and (s.category in ('groom', 'bath_tidy', 'nails') or s.visit_type = 'alacarte')
              order by a.starts_at desc limit 1), false),
        'services', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'price', private.service_price(p.id, s.id, private.local_date(now()), 0),
                                 'minutes', s.planned_minutes, 'category', s.category) order by s.sort_order)
                                from public.services s
                               where s.active and s.online_bookable and not s.needs_consult
                                 and (s.species = 'any' or s.species = p.species)
                                 and (p.weight_lbs is null or s.max_lbs is null or s.max_lbs >= p.weight_lbs)), '[]'::jsonb))
        order by p.name)
      from public.pets p where p.client_id = c.id and p.status = 'active' and p.merged_into is null
                          and p.species in ('dog', 'cat')), '[]'::jsonb));
end;
$function$;

CREATE OR REPLACE FUNCTION public.site_recommend(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  pet public.pets;
  want text := coalesce(p ->> 'want', '');
  coat text := nullif(p ->> 'coat', '');
  concerns text[];
  reasons text[] := '{}';
  months numeric; gdays integer; last_nails integer;
  svc public.services; consult public.services;
  grooming boolean;
  linked boolean;   -- was the last visit booked from this menu? (a DaySmart line only names the service)
  last_svc public.services;
  flags text[] := '{}';
  seen boolean;   -- a pet we already groom (104)
  rule jsonb;
  pick jsonb;   -- program price (107)
  suggest_full boolean := false;   -- 109
  full_svc public.services; full_price numeric; svc_price numeric;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  begin
    select * into pet from public.pets where id = (p ->> 'pet')::uuid and client_id = c.id and status = 'active' and species in ('dog', 'cat');
  exception when others then return jsonb_build_object('ok', false, 'error', 'pet');
  end;
  if pet.id is null then return jsonb_build_object('ok', false, 'error', 'pet'); end if;
  if exists (select 1 from public.pet_health h where h.pet_id = pet.id and h.rabies_status = 'not_vaccinated') then
    return jsonb_build_object('ok', false, 'error', 'rabies');
  end if;
  select coalesce(array_agg(x), '{}') into concerns
    from jsonb_array_elements_text(case when jsonb_typeof(p -> 'concerns') = 'array' then p -> 'concerns' else '[]'::jsonb end) x;

  -- "Same as last time": the last online service, re-picked for today's weight and coat.
  if want = 'same' then
    select s.* into last_svc from public.appointment_items i
      join public.appointments a on a.id = i.appointment_id
      join public.services s on s.id = coalesce(i.service_id, private.daysmart_service(i.pet_id, i.description))
     where i.pet_id = pet.id and a.status in ('done', 'booked') and s.active and s.online_bookable and not s.needs_consult
       and (s.category in ('groom', 'bath_tidy', 'nails', 'program') or s.visit_type = 'alacarte')
     order by a.starts_at desc limit 1;
    if last_svc.id is null then return jsonb_build_object('ok', false, 'error', 'nosame'); end if;
    -- A dog's DaySmart line names the size, not the coat: never save a guess, use what the client or the pet's file says.
    linked := exists (select 1 from public.appointment_items i join public.appointments a on a.id = i.appointment_id
                       where i.pet_id = pet.id and a.status in ('done', 'booked') and i.service_id = last_svc.id);
    if pet.species = 'dog' and not linked then last_svc.coat_type := null; end if;
    want := case
      when last_svc.category = 'bath_tidy' then 'bath'
      when last_svc.category in ('groom', 'program') then 'full'
      when last_svc.name ilike 'Nail Trim +%' then 'nails_plus'
      when last_svc.name ilike '%Extraordinaire%' or last_svc.name ilike '%Everything but the bath%' then 'ebb'
      when private.single_want(last_svc.name) is not null then private.single_want(last_svc.name)
      when last_svc.visit_type = 'alacarte' and last_svc.name ilike '%Matting%' then 'spot'   -- 109: à la carte
      when last_svc.visit_type = 'alacarte' then 'brush'
      else 'nails' end;
    coat := coalesce(coat, last_svc.coat_type, nullif(pet.coat_type, ''));
  end if;

  -- "Not sure" becomes one of the others.
  if want = 'unsure' then
    want := case p ->> 'help' when 'coat' then 'full' when 'fresh' then 'bath' when 'nails' then 'nails_plus' else 'talk' end;
  end if;
  if want = 'bath' and pet.species = 'cat' then want := 'full'; end if;  -- cats: full service
  if want not in ('full', 'bath', 'nails', 'nails_plus', 'ebb', 'brush', 'spot', 'talk') and private.single_name(want) is null then
    return jsonb_build_object('ok', false, 'error', 'want');
  end if;

  -- Remember the coat answer (staff can always correct it).
  if coat is not null then
    if (pet.species = 'dog' and coat in ('full', 'short', 'shedding', 'curly_dense'))
       or (pet.species = 'cat' and coat in ('short_hair', 'long_hair', 'hairless')) then
      update public.pets set coat_type = coat where id = pet.id;
    else
      coat := null;
    end if;
  end if;

  months := private.pet_age_months(pet.id);
  gdays := private.days_since_groom(pet.id);
  grooming := want in ('full', 'bath');
  -- Pet rules (104): pets we already know skip the size / age / long-time checks (we know them).
  seen := exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                   where i.pet_id = pet.id and private.visit_happened(a));

  -- Puppies and kittens up to 8 months start with the program (nails-only stays nails).
  if months is not null and months <= 8 and want in ('full', 'bath', 'ebb') then
    want := 'program';
    grooming := false;
  end if;

  -- Any doubt → a look first.
  if want = 'talk' then reasons := reasons || 'talk'::text; end if;
  if 'skin' = any (concerns) then reasons := reasons || 'skin'::text; end if;
  if 'health' = any (concerns) then reasons := reasons || 'health'::text; end if;
  if 'nervous' = any (concerns) and want <> 'program' then reasons := reasons || 'nervous'::text; end if;
  -- Clearer questions (paste-in 98): the old ticks are split up; each part is its own flag (same rules as before).
  if 'lump' = any (concerns) then reasons := reasons || 'lump'::text; end if;
  if 'bite' = any (concerns) then reasons := reasons || 'bite'::text; end if;
  if 'meds' = any (concerns) then reasons := reasons || 'meds'::text; end if;
  if 'different' = any (concerns) then reasons := reasons || 'different'::text; end if;
  -- 109: À la carte + "More than a small area is tangled or matted": suggest Full service (never blocks, not a flag).
  suggest_full := 'matting' = any (concerns) and (want in ('brush', 'spot') or private.single_name(want) is not null);
  if 'matting' = any (concerns) and want in ('full', 'bath', 'ebb') then
    -- A matted cat: a look first (104). A matted dog: a flag, as before.
    reasons := reasons || case when pet.species = 'cat' then 'matted_cat' else 'matting' end;
  end if;
  if not seen then
    if grooming and months is not null and months > 156 then reasons := reasons || 'senior'::text; end if;
    if grooming and pet.species = 'dog' and pet.weight_lbs > 60 then reasons := reasons || 'big'::text; end if;  -- over 60 lb, new to us: consult first
    -- New to us and more than 12 weeks / never groomed (or an old answer that means the same): consult first (104).
    if grooming and coalesce(p ->> 'lastGroom', '') not in ('within8', 'within12', 'under2', '8to10') then
      reasons := reasons || 'long_new'::text;
    end if;
  end if;
  if grooming and coat is null then reasons := reasons || 'coat'::text; end if;

  -- Ellice, Dec 3: let them book; the concerns go to us as flags instead of forcing a consult.
  flags := array(select r from unnest(reasons) r where r not in ('talk', 'big', 'matted_cat', 'long_new'));
  reasons := array(select r from unnest(reasons) r where r in ('talk', 'big', 'matted_cat', 'long_new'));
  if cardinality(reasons) = 0 and 'coat' = any (flags) then
    -- No coat answer: we can't pick the service, so a look first after all.
    reasons := array['coat'];
  end if;
  if cardinality(reasons) = 0 then
    if want = 'program' then
      select * into svc from public.services where active and online_bookable and category = 'program'
         and name ilike case when months <= 5 then '%up to 5 months%' else '%up to 8 months%' end limit 1;
    elsif want = 'full' then
      select * into svc from public.services where active and online_bookable and not needs_consult and category = 'groom'
         and species = pet.species and coat_type = coat
         and (max_lbs is null or pet.weight_lbs is null or max_lbs >= pet.weight_lbs)
       order by max_lbs nulls last limit 1;
    elsif want = 'bath' then
      select * into svc from public.services where active and online_bookable and not needs_consult and category = 'bath_tidy'
         and species = 'dog' and (max_lbs is null or pet.weight_lbs is null or max_lbs >= pet.weight_lbs)
       order by max_lbs nulls last limit 1;
    elsif want = 'nails' then
      -- 107: the year-plan rule picks the nail price row (4-week / up to 8-week program, or single).
      select * into svc from public.services where active and online_bookable and category = 'nails' and name = 'Nail Trim, single';
      pick := private.program_pick(pet.id, svc.id, current_date);
      if pick is not null then select * into svc from public.services where id = (pick ->> 'service')::uuid; end if;
    elsif want = 'nails_plus' then
      select * into svc from public.services where active and online_bookable and name ilike 'Nail Trim +%' limit 1;
    elsif want = 'ebb' then
      select * into svc from public.services where active and online_bookable and category = 'nails'
         and name = case
           when pet.species = 'cat' and coalesce(pet.weight_lbs, 0) > 15 then 'Feline Everything but the bath, large cat'
           when pet.species = 'cat' then 'Feline Everything but the bath'
           when coalesce(pet.weight_lbs, 0) > 40 then 'Everything but the bath, dog over 40 lb'
           else 'Everything but the bath, dog up to 40 lb' end;
    elsif private.single_name(want) is not null then
      select * into svc from public.services where active and online_bookable and visit_type = 'alacarte'
         and name = private.single_name(want);
    elsif want in ('brush', 'spot') then
      -- 109: À la carte (the starting tier; staff set the condition tier at check-in).
      select * into svc from public.services where active and online_bookable and visit_type = 'alacarte'
         and species = pet.species and (case when want = 'spot' then name ilike '%Matting%' else name not ilike '%Matting%' end)
       order by sort_order limit 1;
    end if;
    if svc.id is null then reasons := reasons || 'talk'::text; end if;
  end if;

  if cardinality(reasons) > 0 then
    select * into consult from public.services where active and online_bookable and category = 'consult' and base_price = 0
     order by sort_order limit 1;
    return jsonb_build_object('ok', true, 'outcome', 'look', 'reasons', to_jsonb(reasons), 'flags', to_jsonb(flags),
      'consult', case when consult.id is null then null
                      else jsonb_build_object('id', consult.id, 'name', consult.name, 'price', consult.base_price) end,
      -- The in-depth Specialist Consultation (paid, its own service): offered alongside the free meet & greet.
      'paidConsultPrice', (select base_price from public.services where active and category = 'consult' and base_price > 0
                            order by sort_order limit 1),
      'specialist', (select jsonb_build_object('id', s.id, 'name', s.name, 'price', s.base_price, 'minutes', s.planned_minutes)
                       from public.services s where s.active and s.online_bookable and s.category = 'consult' and s.base_price > 0
                      order by s.sort_order limit 1));
  end if;
  select * into consult from public.services where active and online_bookable and category = 'consult' and base_price = 0
   order by sort_order limit 1;
  -- What happens when they book (104): instant, end-of-day slot (a request until step 7), or a request.
  rule := private.booking_rule(pet.id, svc.id, current_date, p ->> 'lastGroom');
  pick := private.program_pick(pet.id, svc.id, current_date);
  svc_price := case when pick is not null then (pick ->> 'price')::numeric else svc.base_price end;
  -- 109: small short-coat dogs etc.: when a full service would cost less than this maintenance visit, say so (price not lowered).
  if want in ('bath', 'ebb') and pet.species = 'dog' and coalesce(coat, nullif(pet.coat_type, '')) is not null then
    select * into full_svc from public.services where active and online_bookable and not needs_consult and category = 'groom'
       and species = 'dog' and coat_type = coalesce(coat, nullif(pet.coat_type, ''))
       and (max_lbs is null or pet.weight_lbs is null or max_lbs >= pet.weight_lbs)
     order by max_lbs nulls last limit 1;
    if full_svc.id is not null then
      full_price := private.service_price(pet.id, full_svc.id, current_date, 0);
      if full_price >= svc_price then full_svc := null; end if;
    end if;
  end if;
  return jsonb_build_object('ok', true, 'outcome', 'book', 'flags', to_jsonb(flags),
    'suggestFull', suggest_full,
    'cheaperFull', case when full_svc.id is not null then jsonb_build_object('name', full_svc.name, 'price', full_price) end,
    'newToUs', not seen, 'rule', rule ->> 'mode',
    'instant', rule ->> 'mode' in ('instant', 'end_of_day') and cardinality(flags) = 0,   -- end-of-day books instantly (105)
    'consult', case when consult.id is null or (cardinality(flags) = 0 and (seen or not grooming)) then null
                    else jsonb_build_object('id', consult.id, 'name', consult.name, 'price', consult.base_price) end,
    'service', jsonb_build_object('id', svc.id, 'name', svc.name, 'minutes', svc.planned_minutes,
      'price', case when pick is not null then (pick ->> 'price')::numeric else svc.base_price end,
      -- 107: monthly services: program price on a year plan, à la carte otherwise ("starting at", plus HST).
      'priceRule', case when pick is null then null when pick ->> 'rule' = 'regular' then 'regular' else 'program' end,
      'programPrice', (pick ->> 'programPrice')::numeric, 'regularPrice', (pick ->> 'regularPrice')::numeric));
end;
$function$;

CREATE OR REPLACE FUNCTION public.site_add_ons(p_code text, p_ticket uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.clients := private.client_by_code(p_code); a public.appointments;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_add_ons_on() then return jsonb_build_object('ok', false, 'error', 'off'); end if;
  select * into a from public.appointments where id = p_ticket and client_id = c.id;
  if a.id is null or a.status <> 'booked' or a.starts_at <= now() then return jsonb_build_object('ok', false, 'error', 'visit'); end if;
  return jsonb_build_object('ok', true,
    'when', to_char(a.starts_at at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'can_ask', a.starts_at > now() + interval '48 hours',
    'waiting_ok', exists (select 1 from public.estimate_approvals e where e.appointment_id = a.id and e.status = 'pending'),
    'pets', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name,
        'on', (select coalesce(jsonb_agg(i.description order by i.created_at), '[]'::jsonb) from public.appointment_items i
                where i.appointment_id = a.id and i.pet_id = p.id),
        'items', coalesce((select jsonb_agg(jsonb_build_object('service', s.id, 'name', s.name, 'price', s.base_price, 'mode', s.add_on_mode,
              'row', v.id, 'state', case when v.status in ('added', 'asked', 'declined') then v.status
                                         when exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.pet_id = p.id and i.service_id = s.id) then 'on' end,
              'note', case when v.status = 'declined' then v.staff_note end) order by s.add_on_mode desc, s.sort_order, s.name)
            from public.services s
            left join lateral (select * from public.visit_add_ons v0 where v0.appointment_id = a.id and v0.pet_id = p.id and v0.service_id = s.id
                                and v0.status in ('added', 'asked', 'declined') order by v0.asked_at desc limit 1) v on true
           where s.active and s.add_on_mode is not null and (s.species = 'any' or s.species = p.species)
             and (not s.add_on_needs_bath or exists (select 1 from public.appointment_items i left join public.services bs on bs.id = i.service_id
                    where i.appointment_id = a.id and i.pet_id = p.id and (bs.category in ('groom', 'bath_tidy') or (i.service_id is null and private.is_groom_line(null, i.description)))))
             and (s.name not like 'Spa Upgrade%' or not exists (select 1 from public.appointment_items i join public.services sp on sp.id = i.service_id
                    where i.appointment_id = a.id and i.pet_id = p.id and sp.name like 'Spa Upgrade%' and sp.id <> s.id))
             and (not s.add_on_in_spa or not exists (select 1 from public.appointment_items i join public.services sp on sp.id = i.service_id
                    where i.appointment_id = a.id and i.pet_id = p.id and sp.name like 'Spa Upgrade%'))), '[]'::jsonb)) order by p.name)
      from public.pets p where p.client_id = c.id
       and exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.pet_id = p.id)), '[]'::jsonb));
end;
$function$;

CREATE OR REPLACE FUNCTION public.site_add_on(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.clients := private.client_by_code(p ->> 'code'); a public.appointments; pet public.pets; s public.services;
        it public.appointment_items; r record; rid uuid;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_add_ons_on() then return jsonb_build_object('ok', false, 'error', 'off'); end if;
  begin
    select * into a from public.appointments where id = (p ->> 'ticket')::uuid and client_id = c.id for update;
    select * into pet from public.pets where id = (p ->> 'pet')::uuid and client_id = c.id;
    select * into s from public.services where id = (p ->> 'service')::uuid and active and add_on_mode is not null;
  exception when others then return jsonb_build_object('ok', false, 'error', 'bad');
  end;
  if a.id is null or a.status <> 'booked' or a.starts_at <= now() then return jsonb_build_object('ok', false, 'error', 'visit'); end if;
  if pet.id is null or s.id is null or (s.species <> 'any' and s.species <> pet.species)
     or not exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.pet_id = pet.id) then
    return jsonb_build_object('ok', false, 'error', 'bad');
  end if;
  if exists (select 1 from public.estimate_approvals e where e.appointment_id = a.id and e.status = 'pending') then
    return jsonb_build_object('ok', false, 'error', 'estimate');   -- answer the estimate we sent first
  end if;
  if exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.pet_id = pet.id and i.service_id = s.id) then
    return jsonb_build_object('ok', false, 'error', 'already');
  end if;
  if s.add_on_needs_bath and not exists (select 1 from public.appointment_items i left join public.services bs on bs.id = i.service_id
       where i.appointment_id = a.id and i.pet_id = pet.id and (bs.category in ('groom', 'bath_tidy') or (i.service_id is null and private.is_groom_line(null, i.description)))) then
    return jsonb_build_object('ok', false, 'error', 'needs_bath');
  end if;
  if s.name like 'Spa Upgrade%' and exists (select 1 from public.appointment_items i join public.services sp on sp.id = i.service_id
       where i.appointment_id = a.id and i.pet_id = pet.id and sp.name like 'Spa Upgrade%') then
    return jsonb_build_object('ok', false, 'error', 'already');   -- one spa per pet
  end if;
  if s.add_on_in_spa and exists (select 1 from public.appointment_items i join public.services sp on sp.id = i.service_id
       where i.appointment_id = a.id and i.pet_id = pet.id and sp.name like 'Spa Upgrade%') then
    return jsonb_build_object('ok', false, 'error', 'in_spa');
  end if;

  if s.add_on_mode = 'ask' then
    if a.starts_at <= now() + interval '48 hours' then return jsonb_build_object('ok', false, 'error', 'too_late'); end if;
    if exists (select 1 from public.visit_add_ons v where v.appointment_id = a.id and v.pet_id = pet.id and v.service_id = s.id and v.status = 'asked') then
      return jsonb_build_object('ok', false, 'error', 'already');
    end if;
    insert into public.visit_add_ons (appointment_id, client_id, pet_id, service_id, mode, status, price)
    values (a.id, c.id, pet.id, s.id, 'ask', 'asked', s.base_price) returning id into rid;
    return jsonb_build_object('ok', true, 'state', 'asked', 'row', rid);
  end if;

  -- Add now. Spa Upgrade swallows the pieces it already includes (only ones the client added themselves).
  if s.name like 'Spa Upgrade%' then
    for r in select v.id from public.visit_add_ons v join public.services x on x.id = v.service_id
              where v.appointment_id = a.id and v.pet_id = pet.id and v.status = 'added' and x.add_on_in_spa loop
      perform private.add_on_take(r.id, 'removed');
    end loop;
  end if;
  it := private.add_on_put(a.id, pet.id, s.id);
  insert into public.visit_add_ons (appointment_id, client_id, pet_id, service_id, item_id, mode, status, price, answered_at)
  values (a.id, c.id, pet.id, s.id, it.id, 'now', 'added', coalesce(it.quoted_price, s.base_price), now()) returning id into rid;
  return jsonb_build_object('ok', true, 'state', 'added', 'row', rid);
end;
$function$;

CREATE OR REPLACE FUNCTION public.site_history(p_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.clients := private.client_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  return jsonb_build_object('ok', true,
    'visits', coalesce((select jsonb_agg(v order by v ->> 'date' desc) from (
        select jsonb_build_object(
          'id', a.id,
          'date', private.local_date(a.starts_at),
          'items', (select jsonb_agg(jsonb_build_object('pet', coalesce(pp.name, ''), 'service', case when i.service_id is null and a.source = 'daysmart' then private.daysmart_words(i.description)
                                                                          else coalesce(i.description, s.name, '') end,
                                                        'price', coalesce(i.final_price, i.quoted_price)) order by pp.name)
                      from public.appointment_items i left join public.pets pp on pp.id = i.pet_id
                      left join public.services s on s.id = i.service_id
                     where i.appointment_id = a.id),
          'paid', (select sum(amount) from public.payments pay where pay.appointment_id = a.id)) as v
          from public.appointments a
         where a.client_id = c.id and private.visit_happened(a) and a.starts_at > now() - interval '3 years'
         order by a.starts_at desc limit 100) x), '[]'::jsonb),
    'balance', coalesce((select sum(case when kind = 'credit' then -amount else amount end) from public.balances
                          where client_id = c.id and status = 'open'), 0),
    'balanceItems', coalesce((select jsonb_agg(jsonb_build_object(
          'date', private.local_date(b.created_at), 'amount', b.amount,
          'what', case b.kind when 'cancellation_fee' then 'Late cancellation fee' when 'late_fee' then 'Late arrival fee'
                              when 'no_show_fee' then 'Missed appointment fee' when 'credit' then 'Credit' else 'Other' end,
          'reason', coalesce(b.reason, '')) order by b.created_at desc)
        from public.balances b where b.client_id = c.id and b.status = 'open'), '[]'::jsonb));
end;
$function$;

CREATE OR REPLACE FUNCTION public.change_item_service(p_item uuid, p_service uuid, p_needs_level integer DEFAULT 0, p_days_late integer DEFAULT 0)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare i public.appointment_items; a public.appointments; svc public.services; pet public.pets; extra integer; kept numeric;
begin
  select * into i from public.appointment_items where id = p_item;
  if i.id is null then raise exception 'That line no longer exists.'; end if;
  a := private.editable(i.appointment_id);
  select * into svc from public.services where id = p_service and active;
  if svc.id is null then raise exception 'Choose an active service.'; end if;
  select * into pet from public.pets where id = i.pet_id;
  if pet.id is not null and svc.species <> 'any' and svc.species <> pet.species then
    raise exception '% is a % service, and % is a %.', svc.name, svc.species, pet.name, pet.species;
  end if;
  extra := svc.planned_minutes - coalesce(i.planned_minutes, 0);
  perform private.recheck(a.id, a.starts_at, a.ends_at + make_interval(mins => greatest(extra, 0)));
  -- A DaySmart visit: the pet's own kept price wins here too (visits made here get it from the price trigger).
  if a.source = 'daysmart' and svc.program_family is not null then
    select k.price into kept from public.pet_kept_prices k where k.pet_id = i.pet_id and k.kind = svc.program_family;
  end if;
  perform set_config('crzy.price_reason', 'Service changed (system price)', true);
  update public.appointment_items
     set service_id = svc.id, description = svc.name, planned_minutes = svc.planned_minutes,
         quoted_price = coalesce(kept, public.quote_price(svc.id, coalesce(p_needs_level, 0), coalesce(p_days_late, 0))),
         notes = case when coalesce(p_needs_level, 0) > 0 or coalesce(p_days_late, 0) > 7
                      then concat_ws('; ',
                        case when p_needs_level > 0 then 'Handling level ' || p_needs_level end,
                        case when p_days_late between 8 and 28 then 'Catch-up' when p_days_late > 28 then 'Reset' end)
                 end
   where id = i.id;
  update public.appointments set ends_at = ends_at + make_interval(mins => extra) where id = a.id and extra <> 0
     and ends_at + make_interval(mins => extra) > starts_at;
  perform set_config('crzy.price_reason', '', true);
end;
$function$;
