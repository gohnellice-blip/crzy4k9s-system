-- Paste-in 105: the end-of-day rule (step 7 of the instant booking plan, Dec 12, 2026).
-- Who gets the last spot of the day only (Ellice, Dec 12, confirmed):
--  * a pet new to us booking a groom or bath;
--  * a pet we know, more than 12 weeks since the last groom (or its first groom with us);
--  * a client with 2+ missed visits in 12 months (no-shows + cancels/moves under 48 h), any service except consultations.
-- The last spot = a time right after that groomer's last client booking that day, finishing by her latest finish
-- (the usual end-of-day checks), never opening an empty day, and only ONE last-spot booking per groomer per day.
-- These now book INSTANTLY (they were requests in 104). Staff booking is unchanged.

alter table public.appointments add column if not exists last_spot boolean not null default false;
comment on column public.appointments.last_spot is 'Booked online into the last spot of the day (step 7): one per groomer per day.';

-- ---------- Who is last-spot-only ----------
create or replace function private.last_spot_only(p_pet uuid, p_svc uuid, p_day date)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare s public.services; cid uuid;
begin
  select * into s from public.services where id = p_svc;
  if s.id is null or s.category = 'consult' then return false; end if;
  select client_id into cid from public.pets where id = p_pet;
  if coalesce((private.missed_visits(cid) ->> 'total')::int, 0) >= 2 then return true; end if;
  -- 'within12' = treat a new-to-us pet as groomed recently (a longer gap is sent to a consult before it gets here).
  return private.booking_rule(p_pet, p_svc, p_day, 'within12') ->> 'mode' = 'end_of_day';
end;
$$;
revoke all on function private.last_spot_only(uuid, uuid, date) from public;

-- ---------- Is this start the last spot for everyone involved? ----------
create or replace function private.last_spot_ok(p_who uuid[], p_start timestamptz, p_day date)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare x uuid; last_end timestamptz;
begin
  foreach x in array p_who loop
    select max(a.ends_at) into last_end
      from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
     where s.staff_id = x and a.status in ('booked', 'done')
       and a.starts_at >= p_day::timestamp at time zone 'America/Toronto'
       and a.starts_at < (p_day + 1)::timestamp at time zone 'America/Toronto'
       and a.client_id not in (select st.personal_client_id from public.staff st where st.personal_client_id is not null);
    if last_end is null or p_start < last_end then return false; end if;   -- never opens a day; only after her last booking
    if exists (select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
                where s.staff_id = x and a.last_spot and a.status in ('booked', 'done')
                  and a.starts_at >= p_day::timestamp at time zone 'America/Toronto'
                  and a.starts_at < (p_day + 1)::timestamp at time zone 'America/Toronto') then
      return false;   -- one last-spot booking per groomer per day
    end if;
  end loop;
  return true;
end;
$$;
revoke all on function private.last_spot_ok(uuid[], timestamptz, date) from public;

-- ---------- Client times: same as before, plus the last-spot filter ----------
create or replace function private.client_starts_for(p_pet uuid, p_service uuid, p_day date, p_who uuid[], p_fill_only boolean)
 RETURNS SETOF timestamp with time zone
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  pet public.pets; svc public.services; t timestamptz;
  busy boolean; notice interval; earliest timestamptz;
  empty_start time; sw uuid[];
  last_only boolean;
begin
  select * into pet from public.pets where id = p_pet;
  select * into svc from public.services where id = p_service;
  if pet.id is null or svc.id is null or p_who is null then return; end if;
  last_only := private.last_spot_only(p_pet, p_service, p_day);   -- 105
  -- Minimum notice: short for nails, puppy/kitten and consults; longer for everything else.
  notice := make_interval(hours => coalesce((select (value ->> case when svc.category in ('nails', 'program', 'consult', 'add_on')
                                                                   then 'short' else 'standard' end)::integer
                                              from public.app_settings where key = 'min_notice_hours'), 24));
  earliest := now() + notice;
  -- Only a real client booking makes a day a working day (personal time never opens a day).
  busy := exists (select 1 from unnest(p_who) x where private.working_day(x, p_day));
  -- Filling only (Shauntra's easy dogs): never opens a new day for her.
  if p_fill_only and not busy then return; end if;
  -- Last spot only: never opens a day either (105).
  if last_only and not busy then return; end if;
  if not exists (select 1 from public.booking_rules where key = 'no_gaps' and active) then
    return query select st from private.starts_for(p_pet, p_service, p_day, case when cardinality(p_who) = 1 then p_who[1] end) st
                  where st >= earliest and private.online_end_ok(p_who, st, st + make_interval(mins => svc.planned_minutes), p_pet, p_service)
                    and (not last_only or private.last_spot_ok(p_who, st, p_day));
    return;
  end if;
  sw := private.slot_who(p_pet, p_service, p_who);
  if sw is null then return; end if;
  if not busy then
    -- Condensing: a brand-new day only when no working day within 2 weeks has room.
    if exists (select 1 from public.booking_rules where key = 'condense_days' and active)
       and private.nearby_day_fits(p_pet, p_service, p_day, p_who) then return; end if;
    -- ...never before that groomer's empty-day start (Ellice 11 am), and only the first time that works.
    empty_start := coalesce((select max(st.empty_day_start) from public.staff st where st.id = any (p_who)), '00:00'::time);
    for t in select g from generate_series((p_day + time '09:00') at time zone 'America/Toronto',
                                           (p_day + time '19:45') at time zone 'America/Toronto', interval '15 minutes') g
              where g >= earliest and private.local_time(g) >= empty_start loop
      if private.slot_free(sw, t, svc.planned_minutes, svc.category, pet.species = 'cat')
         and private.online_end_ok(p_who, t, t + make_interval(mins => svc.planned_minutes), p_pet, p_service) then
        return next t; return;
      end if;
    end loop;
    return;
  end if;
  -- A working day: only times right beside a booking for everyone involved, then the full check on those few.
  for t in select g from generate_series((p_day + time '09:00') at time zone 'America/Toronto',
                                         (p_day + time '19:45') at time zone 'America/Toronto', interval '15 minutes') g
            where g >= earliest
              and not exists (select 1 from unnest(p_who) x where not private.beside_booking(x, g, svc.planned_minutes)) loop
    if (not last_only or private.last_spot_ok(p_who, t, p_day))
       and private.online_end_ok(p_who, t, t + make_interval(mins => svc.planned_minutes), p_pet, p_service)
       and private.slot_free(sw, t, svc.planned_minutes, svc.category, pet.species = 'cat') then
      return next t;
    end if;
  end loop;
end;
$function$;

-- ---------- Recommendation: end-of-day now counts as instant ----------
create or replace function public.site_recommend(p jsonb)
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
  last_svc public.services;
  flags text[] := '{}';
  seen boolean;   -- a pet we already groom (104)
  rule jsonb;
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
      join public.services s on s.id = i.service_id
     where i.pet_id = pet.id and a.status in ('done', 'booked') and s.active and s.online_bookable and not s.needs_consult
       and s.category in ('groom', 'bath_tidy', 'nails', 'program')
     order by a.starts_at desc limit 1;
    if last_svc.id is null then return jsonb_build_object('ok', false, 'error', 'nosame'); end if;
    want := case
      when last_svc.category = 'bath_tidy' then 'bath'
      when last_svc.category in ('groom', 'program') then 'full'
      when last_svc.name ilike 'Nail Trim and Then Some%' then 'nails_plus'
      when last_svc.name ilike '%Extraordinaire%' then 'ebb'
      else 'nails' end;
    coat := coalesce(coat, last_svc.coat_type, nullif(pet.coat_type, ''));
  end if;

  -- "Not sure" becomes one of the others.
  if want = 'unsure' then
    want := case p ->> 'help' when 'coat' then 'full' when 'fresh' then 'bath' when 'nails' then 'nails_plus' else 'talk' end;
  end if;
  if want = 'bath' and pet.species = 'cat' then want := 'full'; end if;  -- cats: full service
  if want not in ('full', 'bath', 'nails', 'nails_plus', 'ebb', 'talk') then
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
                   where i.pet_id = pet.id and a.status = 'done');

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
      -- Plan price when nails were done recently; single otherwise.
      select (current_date - max(private.local_date(a.starts_at)))::integer into last_nails
        from public.appointments a join public.appointment_items i on i.appointment_id = a.id
        join public.services s on s.id = i.service_id
       where i.pet_id = pet.id and a.status = 'done' and (s.category = 'nails' or s.is_nail_service);
      select * into svc from public.services where active and online_bookable and category = 'nails'
         and name = case when last_nails <= 35 then 'Nail Trim, 4-week plan'
                          when last_nails <= 63 then 'Nail Trim, up to 8-week plan'
                          else 'Nail Trim, single' end;
    elsif want = 'nails_plus' then
      select * into svc from public.services where active and online_bookable and name ilike 'Nail Trim and Then Some%' limit 1;
    elsif want = 'ebb' then
      select * into svc from public.services where active and online_bookable and category = 'nails'
         and name = case
           when pet.species = 'cat' and coalesce(pet.weight_lbs, 0) > 15 then 'Feline Nail Trim Extraordinaire, large cat'
           when pet.species = 'cat' then 'Feline Nail Trim Extraordinaire'
           when coalesce(pet.weight_lbs, 0) > 40 then 'Nail Trim Extraordinaire, dog over 40 lb'
           else 'Nail Trim Extraordinaire, dog up to 40 lb' end;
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
  return jsonb_build_object('ok', true, 'outcome', 'book', 'flags', to_jsonb(flags),
    'newToUs', not seen, 'rule', rule ->> 'mode',
    'instant', rule ->> 'mode' in ('instant', 'end_of_day') and cardinality(flags) = 0,   -- end-of-day books instantly (105)
    'consult', case when consult.id is null or (cardinality(flags) = 0 and (seen or not grooming)) then null
                    else jsonb_build_object('id', consult.id, 'name', consult.name, 'price', consult.base_price) end,
    'service', jsonb_build_object('id', svc.id, 'name', svc.name, 'price', svc.base_price, 'minutes', svc.planned_minutes));
end;
$function$;

-- ---------- Booking itself ----------
create or replace function public.site_book(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  pet public.pets; svc public.services;
  starts timestamptz; d date; late integer; mode text; instant boolean; first_visit boolean;
  who uuid[]; appt uuid; price numeric; x uuid; alt uuid;
  today date := (now() at time zone 'America/Toronto')::date;
  answers text := left(private.site_clean(p ->> 'answers'), 800);
  client_notes text := nullif(left(btrim(coalesce(p ->> 'notes', '')), 500), '');
  vip boolean := (p ->> 'vip') = 'true';
  fees jsonb; nfees int; fees_total numeric;
  rule jsonb;   -- pet rules (104)
  last_only boolean;   -- last spot of the day only (105)
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  if private.booking_gate(c.id) is not null then return private.booking_gate(c.id); end if;   -- blocked, or an unpaid no-show fee (103)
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
  -- VIP free visit (nails, eyes & ears): only for members, once between grooms.
  if vip and (svc.id is distinct from private.vip_service() or private.vip_visit_status(pet.id) <> 'ok') then
    return jsonb_build_object('ok', false, 'error', 'vip');
  end if;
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
  -- Shauntra's easy small dogs: a time only she has goes to her (never a time Ellice has free).
  alt := private.easy_dog_groomer(pet.id, svc.id, d);
  if svc.groomers_needed = 1 and alt is not null and not (alt = any (who))
     and not exists (select 1 from private.client_starts_for(pet.id, svc.id, d, who, false) t where t = starts) then
    who := array[alt];
    client_notes := concat_ws(E'\n', client_notes, 'Booked with Shauntra (easy small dog)'
      || case when (p ->> 'flagged') = 'true' then ': ⚠ flagged answers, check it suits Shauntra or move to Ellice' else '' end);
  end if;

  -- Fees owing (late cancels, late arrivals): shown and ticked before booking; 2 or more = a request (103).
  fees := private.open_fees(c.id); nfees := jsonb_array_length(fees);
  fees_total := coalesce((select sum((f ->> 'amount')::numeric) from jsonb_array_elements(fees) f), 0);
  if nfees > 0 and (p ->> 'feesOk') is distinct from 'true' then
    return jsonb_build_object('ok', false, 'error', 'fees', 'fees', fees);
  end if;
  if nfees > 0 then
    client_notes := concat_ws(E'\n', client_notes, 'Agreed online: ' || private.money_text(fees_total) || ' in fees owing goes on this visit');
  end if;

  late := private.days_late_for(pet.id, d);
  price := case when vip then 0 else private.price_for(pet.id, svc.id, late) end;  -- kept price if the pet has one
  first_visit := not exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                              where i.pet_id = pet.id and a.status = 'done');
  mode := coalesce((select value #>> '{}' from public.app_settings where key = 'client_booking'), 'approve');
  -- Pet rules (104): consults and puppy/kitten programs always instant; pets we know on a 12-week-or-less plan instant;
  -- new-to-us grooms (groomed in the last 12 weeks) and known pets past 12 weeks = end-of-day slot (a request until step 7).
  rule := case when vip then jsonb_build_object('mode', 'instant', 'why', 'vip')
               else private.booking_rule(pet.id, svc.id, d, p ->> 'lastGroom') end;
  -- End-of-day pets and clients with 2+ missed visits (105): the times offered are already only the last spot, so instant.
  last_only := not coalesce(vip, false) and coalesce(private.last_spot_only(pet.id, svc.id, d), false);
  instant := mode <> 'approve' and rule ->> 'mode' in ('instant', 'end_of_day') and nfees < 2 and not pet.needs_both_groomers
          and (vip or svc.category = 'consult' or pet.estimate_hold is null)
          and ((p ->> 'flagged') is distinct from 'true' or svc.category = 'consult');

  insert into public.appointments (client_id, starts_at, ends_at, status, source, notes, last_spot)
  values (c.id, starts, starts + make_interval(mins => svc.planned_minutes),
          case when instant then 'booked' else 'requested' end, 'client',
          nullif(concat_ws(E'\n', client_notes, case when answers is not null then 'Online answers: ' || answers end,
                           case when (p ->> 'earlier') = 'true' then 'Wants an earlier time if one opens up' end), ''), last_only)
  returning id into appt;
  insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, planned_minutes, notes, perk)
  values (appt, pet.id, svc.id, case when vip then '⭐ VIP free visit: nails, eyes & ears' else svc.name end, price, svc.planned_minutes,
          case when vip then null when late between 8 and 28 then 'Catch-up' when late > 28 then 'Reset' end,
          case when vip then 'vip_visit' end);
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
    'pet', pet.name, 'service', case when vip then '⭐ VIP free visit: nails, eyes & ears' else svc.name end,
    'summary', to_char(starts at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM'),
    'estimate', price, 'online', true, 'fees_owing', case when nfees > 0 then fees_total end,
    'notes', client_notes, 'answers', answers,
    'earlier', case when (p ->> 'earlier') = 'true' then 'Yes: tell them if an earlier time opens up' end, 'dontWant', left(private.site_clean(p ->> 'dontWant'), 500),
    'flags', nullif(left(private.site_clean(p ->> 'flagText'), 500), ''),
    'booked', case when instant and last_only then 'Booked instantly online (last spot of the day)'
                   when instant then 'Booked instantly online'
                   when nfees >= 2 then 'Waiting for approval (' || nfees || ' fees owing, ' || private.money_text(fees_total) || ': have a word with them first)'
                   when pet.needs_both_groomers then 'Waiting for approval (' || pet.name || ' needs both Shauntra and Ellice: book you both)'
                   when pet.estimate_hold is not null then 'Waiting for approval (estimate pending: ' || pet.estimate_hold || ')'
                   when (p ->> 'flagged') = 'true' then 'Waiting for approval (flagged: see their answers)'
                   when rule ->> 'why' = 'new' then 'Waiting for approval (new to us: give them the last spot of the day)'
                   when rule ->> 'why' = 'over12' then 'Waiting for approval (more than 12 weeks since the last groom: last spot of the day)'
                   when rule ->> 'why' = 'first_groom' then 'Waiting for approval (first groom with us: last spot of the day)'
                   when rule ->> 'why' = 'new_long' then 'Waiting for approval (new to us, more than 12 weeks since a groom: suggest a consultation)'
                   when first_visit then 'Waiting for approval (first visit)'
                   else 'Waiting for approval' end));

  return jsonb_build_object('ok', true, 'status', case when instant then 'booked' else 'requested' end,
    'when', to_char(starts at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'estimate', case when vip or pet.estimate_hold is null then price end,
    'service', case when vip then 'VIP free visit: nails, eyes & ears' else svc.name end, 'pet', pet.name,
    'fees', case when nfees > 0 then fees_total end);
end;
$function$;

-- ---------- Staff "why isn't this time online?" knows the last-spot rule ----------
create or replace function public.staff_why_not(p_pet uuid, p_service uuid, p_day date, p_time time, p_staff uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  pet public.pets; svc public.services; who uuid[]; sw uuid[]; x uuid;
  t timestamptz := (p_day + p_time) at time zone 'America/Toronto';
  staff_msg text; online_msg text; notice integer; empty_start time; first_t timestamptz;
  today date := (now() at time zone 'America/Toronto')::date;
begin
  if not private.is_staff() then raise exception 'Only staff can see this.' using errcode = '42501'; end if;
  select * into pet from public.pets where id = p_pet;
  select * into svc from public.services where id = p_service;
  if pet.id is null or svc.id is null then return jsonb_build_object('staff', 'Pick a pet and a service first.'); end if;
  if svc.groomers_needed = 2 then
    select array_agg(staff_id) into who from private.groomers_for(p_service, pet.species);
  elsif p_staff is not null then who := array[p_staff];
  else select array[staff_id] into who from private.groomers_for(p_service, pet.species) where role = 'lead' limit 1;
  end if;
  if who is null then return jsonb_build_object('staff', 'No groomer is set up for this service and pet.'); end if;
  foreach x in array who loop
    begin
      perform private.check_slot(x, t, t + make_interval(mins => svc.planned_minutes), svc.category, pet.species = 'cat');
    exception when others then staff_msg := sqlerrm; exit;
    end;
  end loop;
  -- Online (what clients see)
  notice := coalesce((select (value ->> case when svc.category in ('nails', 'program', 'consult', 'add_on') then 'short' else 'standard' end)::integer
                        from public.app_settings where key = 'min_notice_hours'), 24);
  if exists (select 1 from private.client_starts(p_pet, p_service, p_day) s where s = t) then
    online_msg := 'Clients can book this time online.';
  elsif not svc.online_bookable or svc.needs_consult then
    online_msg := 'This service can''t be booked online.';
  elsif staff_msg is not null then
    online_msg := 'Not online either (same reason).';
  elsif t < now() + make_interval(hours => notice) then
    online_msg := 'Too soon for online booking: clients need ' || notice || ' hours'' notice for this service.';
  elsif p_day > today + 60 then
    online_msg := 'More than 60 days ahead: clients can only book 60 days out.';
  elsif private.last_spot_only(p_pet, p_service, p_day) and not private.last_spot_ok(who, t, p_day) then
    -- 105: last spot of the day only.
    online_msg := 'This pet gets the last spot of the day only online (new to us, more than 12 weeks since the last groom, or 2+ missed visits in 12 months): just the time right after the last booking, one per groomer per day, never on an empty day.';
  elsif exists (select 1 from public.booking_rules where key = 'no_gaps' and active)
        and not exists (select 1 from unnest(who) w where private.working_day(w, p_day)) then
    empty_start := coalesce((select max(st.empty_day_start) from public.staff st where st.id = any (who)), '00:00'::time);
    if exists (select 1 from public.booking_rules where key = 'condense_days' and active)
       and private.nearby_day_fits(p_pet, p_service, p_day, who) then
      online_msg := 'Nobody is booked that day yet, and a day you''re already working within 2 weeks has room, so clients are sent there first.';
    elsif p_time < empty_start then
      online_msg := 'Nobody is booked that day yet: online times on an empty day start at ' || to_char(empty_start, 'FMHH12:MI AM') || '.';
    else
      select min(s) into first_t from private.client_starts(p_pet, p_service, p_day) s;
      online_msg := 'Nobody is booked that day yet: clients only see the first open time'
        || coalesce(' (' || to_char(first_t at time zone 'America/Toronto', 'FMHH12:MI AM') || ')', '') || ', so the day fills from the start.';
    end if;
  elsif exists (select 1 from public.booking_rules where key = 'no_gaps' and active)
        and exists (select 1 from unnest(who) w where not private.beside_booking(w, t, svc.planned_minutes)) then
    online_msg := 'Not right beside another booking, so it would leave a gap (no-gaps rule).';
  elsif not private.online_end_ok(who, t, t + make_interval(mins => svc.planned_minutes), p_pet, p_service) then
    online_msg := 'It would end after the latest online finish ('
      || (select string_agg(st.display_name || ' ' || to_char(st.online_end_by, 'FMHH12:MI AM'), ', ') from public.staff st where st.id = any (who) and st.online_end_by is not null)
      || '). Later is only for short, simple, on-schedule visits (nails, eyes/ears, add-ons), ending no more than 30 min after the day''s last pickup.';
  else
    online_msg := 'Not offered online.';
  end if;
  return jsonb_build_object('staff', coalesce('Not open: ' || staff_msg, 'Open: you can book this time.'), 'online', online_msg);
end;
$$;
revoke all on function public.staff_why_not(uuid, uuid, date, time, uuid) from public, anon;
grant execute on function public.staff_why_not(uuid, uuid, date, time, uuid) to authenticated;
