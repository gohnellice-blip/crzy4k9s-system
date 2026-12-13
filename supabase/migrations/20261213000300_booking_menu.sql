-- Paste-in 109: the booking menu ("What kind of visit?") + the Price check text's closing line (Dec 13, 2026).
-- Ellice (Dec 12): 4 big buttons (Full service · Monthly maintenance · Nails only · À la carte), then one short second screen.
-- "Same as last time" works for any service incl. À la carte. À la carte for anyone if other rules permit:
-- pets we know book instantly; new-to-us dog = last spot of the day; new-to-us cat = a request.
-- "More than a small area is tangled or matted" on À la carte → a friendly Full service suggestion, never a block.
-- Hint when a full service would cost less than a maintenance visit (price not lowered).
-- Ellice (Dec 13): Price check text ends "Reply to let us know what works best for you, or with any questions."

alter table public.services add column if not exists visit_type text;
comment on column public.services.visit_type is 'alacarte = Brushing / Combing and Small Area Matting Removal lines (109).';
update public.services set visit_type = 'alacarte'
 where name in ('Brushing / Combing', 'Brushing / Combing, moderate', 'Brushing / Combing, heavy', 'Small Area Matting Removal',
                'Feline Brushing / Combing', 'Feline Brushing / Combing, moderate', 'Feline Brushing / Combing, heavy',
                'Feline Small Area Matting Removal');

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
      join public.services s on s.id = i.service_id
     where i.pet_id = pet.id and a.status in ('done', 'booked') and s.active and s.online_bookable and not s.needs_consult
       and (s.category in ('groom', 'bath_tidy', 'nails', 'program') or s.visit_type = 'alacarte')
     order by a.starts_at desc limit 1;
    if last_svc.id is null then return jsonb_build_object('ok', false, 'error', 'nosame'); end if;
    want := case
      when last_svc.category = 'bath_tidy' then 'bath'
      when last_svc.category in ('groom', 'program') then 'full'
      when last_svc.name ilike 'Nail Trim and Then Some%' then 'nails_plus'
      when last_svc.name ilike '%Extraordinaire%' then 'ebb'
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
  if want not in ('full', 'bath', 'nails', 'nails_plus', 'ebb', 'brush', 'spot', 'talk') then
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
  -- 109: À la carte + "More than a small area is tangled or matted": suggest Full service (never blocks, not a flag).
  suggest_full := 'matting' = any (concerns) and want in ('brush', 'spot');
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
      select * into svc from public.services where active and online_bookable and name ilike 'Nail Trim and Then Some%' limit 1;
    elsif want = 'ebb' then
      select * into svc from public.services where active and online_bookable and category = 'nails'
         and name = case
           when pet.species = 'cat' and coalesce(pet.weight_lbs, 0) > 15 then 'Feline Nail Trim Extraordinaire, large cat'
           when pet.species = 'cat' then 'Feline Nail Trim Extraordinaire'
           when coalesce(pet.weight_lbs, 0) > 40 then 'Nail Trim Extraordinaire, dog over 40 lb'
           else 'Nail Trim Extraordinaire, dog up to 40 lb' end;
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
                         where i.pet_id = p.id and a.status = 'done'),
        'suggested', (select i.service_id from public.appointment_items i join public.appointments a on a.id = i.appointment_id
                       join public.services s on s.id = i.service_id
                      where i.pet_id = p.id and a.status in ('done', 'booked') and s.online_bookable and s.active and not s.needs_consult
                      order by a.starts_at desc limit 1),
        'lastService', (select s.name from public.appointment_items i join public.appointments a on a.id = i.appointment_id
                         join public.services s on s.id = i.service_id
                        where i.pet_id = p.id and a.status in ('done', 'booked') and s.active and s.online_bookable and not s.needs_consult
                          and (s.category in ('groom', 'bath_tidy', 'nails') or s.visit_type = 'alacarte')
                        order by a.starts_at desc limit 1),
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

-- Price check text: new closing line (Ellice, Dec 13).
create or replace function private.price_check_text(p_first text, p_pet text, p_day date, p_weeks integer,
                                                   p_by date, p_now numeric, p_new numeric)
returns text language sql stable security definer set search_path = '' as $$
  select 'Hi ' || coalesce(nullif(btrim(p_first), ''), 'there') || ', it''s Crzy4k9s & Cats 2. ' || p_pet || '''s visit on '
    || to_char(p_day, 'FMDay, Mon FMDD') || ' is now outside ' || p_pet || '''s ' || p_weeks || '-week schedule. '
    || case when p_by is not null and p_by >= private.local_date(now())
            then 'To keep the program price (starting at ' || private.dollars(p_now) || ' plus HST), we can move it to a day on or before '
                 || to_char(p_by, 'FMDay, Mon FMDD') || '. '
            else '' end
    || 'Otherwise the regular price applies (starting at ' || private.dollars(p_new) || ' plus HST). '
    || 'Reply to let us know what works best for you, or with any questions.'
$$;
