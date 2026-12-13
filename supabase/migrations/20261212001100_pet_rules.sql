-- Paste-in 104: pet rules for instant booking (step 6 of the instant booking plan, Dec 12, 2026).
-- Rules (Ellice, Dec 12):
--  * Consultations (free + specialist) and puppy/kitten programs: always instant (still behind the booking gate).
--  * Pets we already groom: size, age and long-time checks don't apply. A groom 12 weeks or less after the
--    last one books instantly (Catch-up/Reset pricing covers 8-12 weeks). More than 12 weeks = end-of-day slot.
--  * New-to-us pets: groomed elsewhere 12 weeks or less ago = end-of-day slot; more than 12 weeks / never = consult first;
--    over 60 lb or over 13 years = consult / talk first, as before. Nails-only visits book instantly.
--  * A matted cat = a look first. Anything new ticked (matting on a dog, skin, lump, nerves, biting, health,
--    medication, "something different") = a request we talk through, with a free meet & greet offered (unchanged).
--  * End-of-day slots stay REQUESTS until step 7 adds the slot rule; then they book instantly.
-- Unchanged: blocked / unpaid no-show fee gate, 2+ fees, needs both groomers, estimate pending, rabies.

-- ---------- The one place the pet rules live ----------
create or replace function private.booking_rule(p_pet uuid, p_svc uuid, p_day date, p_last text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.services; seen boolean; last_groom date;
begin
  select * into s from public.services where id = p_svc;
  if s.id is null then return jsonb_build_object('mode', 'request', 'why', 'service'); end if;
  if s.category = 'consult' then return jsonb_build_object('mode', 'instant', 'why', 'consult'); end if;
  if s.category = 'program' then return jsonb_build_object('mode', 'instant', 'why', 'puppy'); end if;
  if s.category not in ('groom', 'bath_tidy') then return jsonb_build_object('mode', 'instant', 'why', 'not_groom'); end if;
  seen := exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                   where i.pet_id = p_pet and a.status = 'done');
  if seen then
    select max(private.local_date(a.starts_at)) into last_groom
      from public.appointments a join public.appointment_items i on i.appointment_id = a.id
      join public.services sv on sv.id = i.service_id
     where i.pet_id = p_pet and (a.status = 'done' or (a.status = 'booked' and a.ends_at < now()))
       and sv.category in ('groom', 'bath_tidy', 'program', 'specialist')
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
$$;
revoke all on function private.booking_rule(uuid, uuid, date, text) from public;

-- ---------- Recommendation (the questions) ----------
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
    'instant', rule ->> 'mode' = 'instant' and cardinality(flags) = 0,
    'consult', case when consult.id is null or (cardinality(flags) = 0 and (seen or not grooming)) then null
                    else jsonb_build_object('id', consult.id, 'name', consult.name, 'price', consult.base_price) end,
    'service', jsonb_build_object('id', svc.id, 'name', svc.name, 'price', svc.base_price, 'minutes', svc.planned_minutes));
end;
$function$;


revoke all on function public.site_recommend(jsonb) from public;
grant execute on function public.site_recommend(jsonb) to anon, authenticated;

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
  instant := mode <> 'approve' and rule ->> 'mode' = 'instant' and nfees < 2 and not pet.needs_both_groomers
          and (vip or svc.category = 'consult' or pet.estimate_hold is null)
          and ((p ->> 'flagged') is distinct from 'true' or svc.category = 'consult');

  insert into public.appointments (client_id, starts_at, ends_at, status, source, notes)
  values (c.id, starts, starts + make_interval(mins => svc.planned_minutes),
          case when instant then 'booked' else 'requested' end, 'client',
          nullif(concat_ws(E'\n', client_notes, case when answers is not null then 'Online answers: ' || answers end,
                           case when (p ->> 'earlier') = 'true' then 'Wants an earlier time if one opens up' end), ''))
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
    'booked', case when instant then 'Booked instantly online'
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

revoke all on function public.site_book(jsonb) from public;
grant execute on function public.site_book(jsonb) to anon, authenticated;
