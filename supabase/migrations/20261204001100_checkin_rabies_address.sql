-- =====================================================================
-- Check-in asks for rabies and home address; intake ranges read correctly;
-- "anything you don't want?" saved to the pet's notes (Ellice, Dec 3)
--
-- Plain English:
--   * Check-in now also needs the client's home address and each pet's rabies
--     vaccination (Yes / No but vet note / No), like the new-client form.
--     "No" means that pet can't be booked online (call us instead).
--   * The new-client form's age and weight ranges are read properly:
--     "6 MONTHS - 8 YEARS" is an adult (not a puppy), "OVER 13 YEARS" is a
--     senior, "OVER 50 LBS" counts as over 50 lb.
--   * What clients say they don't want (e.g. no shave) goes on the pet's
--     staff notes as "owner does not want".
-- =====================================================================

create or replace function private.pet_age_months(p_pet uuid)
returns numeric language plpgsql stable security definer set search_path = '' as $$
declare pet public.pets; n numeric; note text;
begin
  select * into pet from public.pets where id = p_pet;
  if pet.birth_date is not null then return round((current_date - pet.birth_date) / 30.44, 1); end if;
  note := coalesce(pet.age_note, '');
  -- The new-client form's age ranges.
  if note ~* '5 months and under' then return 5; end if;
  if note ~* '6 months *- *8 y' then return 48; end if;     -- an adult, exact age unknown
  if note ~* 'over 8 *- *13' then return 126; end if;       -- about 10 1/2
  if note ~* 'over 13' then return 160; end if;             -- a senior
  begin n := substring(note from '([0-9]+(?:\.[0-9]+)?)')::numeric;
  exception when others then n := null; end;
  if n is null then return null; end if;
  if note ~* 'month|mo\M' then return n; end if;
  return n * 12;
end;
$$;

create or replace function public.site_needs(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p_code);
  pets jsonb;
  client_missing text[] := '{}';
  signed boolean;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.valid_phone(c.phone) then client_missing := array_append(client_missing, 'phone'); end if;
  if coalesce(btrim(c.email), '') !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then client_missing := array_append(client_missing, 'email'); end if;
  if coalesce(btrim(c.address), '') = '' then client_missing := array_append(client_missing, 'address'); end if;
  if coalesce(btrim(c.alternate_contact), '') = '' then client_missing := array_append(client_missing, 'emergency_contact'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'species', p.species,
           'missing', to_jsonb(array_remove(array[
              case when coalesce(btrim(p.breed), '') = '' then 'breed' end,
              case when p.weight_lbs is null then 'weight' end,
              case when p.birth_date is null and coalesce(btrim(p.age_note), '') = '' then 'age' end,
              case when coalesce(btrim(h.vet_clinic), '') = '' then 'vet' end,
              case when coalesce(h.rabies_status, 'unknown') = 'unknown' then 'rabies' end], null))) order by p.name), '[]'::jsonb)
    into pets
    from public.pets p left join public.pet_health h on h.pet_id = p.id
   where p.client_id = c.id and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat');
  pets := coalesce((select jsonb_agg(e) from jsonb_array_elements(pets) e where jsonb_array_length(e -> 'missing') > 0), '[]'::jsonb);
  signed := exists (select 1 from public.agreements a where a.client_id = c.id
                     and a.policy_version = private.current_policy_version()
                     and a.policies @> private.required_policies());
  return jsonb_build_object('ok', true,
    'client_missing', to_jsonb(client_missing), 'pets', pets,
    'policies_needed', not signed, 'policy_version', private.current_policy_version(),
    'name', btrim(c.first_name || ' ' || coalesce(c.last_name, '')),
    -- What we already have, so the form can show it to fix rather than retype.
    'have', jsonb_build_object('phone', coalesce(c.phone, ''), 'email', coalesce(c.email, '')));
end;
$$;

create or replace function public.site_checkin(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  pet jsonb;
  pid uuid;
  w numeric;
  bd date;
  yrs numeric;
  vet text;
  ticked text[];
  ename text;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;

  if p ->> 'kind' = 'profile' then
    -- Check everything first, so nothing half-saves.
    if private.site_clean(p ->> 'phone') is not null and not private.valid_phone(p ->> 'phone') then
      return jsonb_build_object('ok', false, 'error', 'phone');
    end if;
    if private.site_clean(p ->> 'email') is not null
       and private.site_clean(p ->> 'email') !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
      return jsonb_build_object('ok', false, 'error', 'email');
    end if;
    ename := private.site_clean(p ->> 'emergencyName');
    if ename is not null and not private.valid_phone(p ->> 'emergencyPhone') then
      return jsonb_build_object('ok', false, 'error', 'emergency_phone');
    end if;

    if private.site_clean(p ->> 'phone') is not null then
      update public.clients set phone = private.format_phone(p ->> 'phone') where id = c.id;
    end if;
    if private.site_clean(p ->> 'email') is not null then
      update public.clients set email = lower(left(private.site_clean(p ->> 'email'), 200)) where id = c.id;
    end if;
    if private.site_clean(p ->> 'address') is not null then
      update public.clients set address = left(private.site_clean(p ->> 'address'), 300) where id = c.id;
    end if;
    if ename is not null then
      update public.clients set alternate_contact = left(ename, 150) || ', ' || private.format_phone(p ->> 'emergencyPhone') where id = c.id;
    elsif private.site_clean(p ->> 'emergencyContact') is not null then
      update public.clients set alternate_contact = left(private.site_clean(p ->> 'emergencyContact'), 200) where id = c.id;
    end if;
    for pet in select * from jsonb_array_elements(coalesce(p -> 'pets', '[]'::jsonb)) loop
      begin pid := (pet ->> 'id')::uuid; exception when others then continue; end;
      if not exists (select 1 from public.pets where id = pid and client_id = c.id and status = 'active') then continue; end if;
      if private.site_clean(pet ->> 'breed') is not null then
        update public.pets set breed = left(private.site_clean(pet ->> 'breed'), 100) where id = pid;
      end if;
      begin w := nullif(pet ->> 'weight', '')::numeric; exception when others then w := null; end;
      if w is not null and w > 0 and w < 250 then
        update public.pets set weight_lbs = round(w, 1) where id = pid;
      end if;
      begin bd := nullif(pet ->> 'birthDate', '')::date; exception when others then bd := null; end;
      begin yrs := nullif(pet ->> 'ageYears', '')::numeric; exception when others then yrs := null; end;
      if bd is not null and bd <= current_date and bd > current_date - interval '35 years' then
        update public.pets set birth_date = bd where id = pid;
      elsif yrs is not null and yrs >= 0 and yrs < 35 then
        update public.pets set age_note = 'About ' || trim(to_char(yrs, 'FM990.9')) || ' years (owner, '
          || to_char(now() at time zone 'America/Toronto', 'Mon YYYY') || ')' where id = pid;
      end if;
      if lower(coalesce(pet ->> 'rabies', '')) in ('yes', 'vet_note', 'no') then
        insert into public.pet_health (pet_id, rabies_status)
        values (pid, case lower(pet ->> 'rabies') when 'yes' then 'vaccinated' when 'vet_note' then 'vet_note' else 'not_vaccinated' end)
        on conflict (pet_id) do update set rabies_status = excluded.rabies_status, updated_at = now();
      end if;
      vet := left(private.site_clean(pet ->> 'vet'), 150);
      if vet is not null then
        insert into public.pet_health (pet_id, vet_clinic) values (pid, vet)
        on conflict (pet_id) do update set vet_clinic = excluded.vet_clinic;
      end if;
    end loop;
    return public.site_needs(p ->> 'code') || jsonb_build_object('saved', true);
  end if;

  if p ->> 'kind' = 'agree' then
    select array_agg(x) into ticked from jsonb_array_elements_text(coalesce(p -> 'policies', '[]'::jsonb)) x;
    if not coalesce(ticked @> private.required_policies(), false) then
      return jsonb_build_object('ok', false, 'error', 'policies');
    end if;
    if private.site_clean(p ->> 'signedAs') is null or coalesce((p ->> 'privacy')::boolean, false) is not true then
      return jsonb_build_object('ok', false, 'error', 'signature');
    end if;
    insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
    values (c.id, private.current_policy_version(), ticked, left(private.site_clean(p ->> 'signedAs'), 200), true);
    if private.site_clean(p ->> 'emergencyNotes') is not null then
      update public.clients set staff_notes = concat_ws(E'\n', nullif(staff_notes, ''),
        'Emergency notes (' || to_char(now() at time zone 'America/Toronto', 'YYYY-MM-DD') || '): ' || left(private.site_clean(p ->> 'emergencyNotes'), 1000))
       where id = c.id;
    end if;
    return public.site_needs(p ->> 'code') || jsonb_build_object('saved', true);
  end if;

  return jsonb_build_object('ok', false, 'error', 'unknown');
end;
$$;

create or replace function public.site_booking_options(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  return jsonb_build_object('ok', true,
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
        'services', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'price', s.base_price,
                                 'minutes', s.planned_minutes, 'category', s.category) order by s.sort_order)
                                from public.services s
                               where s.active and s.online_bookable and not s.needs_consult
                                 and (s.species = 'any' or s.species = p.species)
                                 and (p.weight_lbs is null or s.max_lbs is null or s.max_lbs >= p.weight_lbs)), '[]'::jsonb))
        order by p.name)
      from public.pets p where p.client_id = c.id and p.status = 'active' and p.merged_into is null
                          and p.species in ('dog', 'cat')), '[]'::jsonb));
end;
$$;

create or replace function public.site_recommend(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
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
  if 'matting' = any (concerns) and want in ('full', 'bath', 'ebb') then reasons := reasons || 'matting'::text; end if;
  if grooming and months is not null and months > 156 then reasons := reasons || 'senior'::text; end if;
  if grooming and pet.species = 'dog' and pet.weight_lbs > 50 then reasons := reasons || 'big'::text; end if;
  if grooming and (gdays > 120 or (gdays is null and p ->> 'lastGroom' in ('over4', 'never'))) then
    reasons := reasons || 'long_time'::text;
  end if;
  if grooming and coat is null then reasons := reasons || 'coat'::text; end if;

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
    return jsonb_build_object('ok', true, 'outcome', 'look', 'reasons', to_jsonb(reasons),
      'consult', case when consult.id is null then null
                      else jsonb_build_object('id', consult.id, 'name', consult.name, 'price', consult.base_price) end,
      -- Detailed or extensive consults are billed: shown as a note, from the price list.
      'paidConsultPrice', (select base_price from public.services where active and category = 'consult' and base_price > 0
                            order by sort_order limit 1));
  end if;
  return jsonb_build_object('ok', true, 'outcome', 'book',
    'service', jsonb_build_object('id', svc.id, 'name', svc.name, 'price', svc.base_price, 'minutes', svc.planned_minutes));
end;
$$;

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
  d := private.local_date(starts);
  if d <= today or d > today + 60 then return jsonb_build_object('ok', false, 'error', 'date'); end if;
  perform set_config('crzy.skip_rules', '', true);
  if not exists (select 1 from private.starts_for(pet.id, svc.id, d) t where t = starts) then
    return jsonb_build_object('ok', false, 'error', 'taken');
  end if;
  if svc.groomers_needed = 2 then
    select array_agg(staff_id) into who from private.groomers_for(svc.id, pet.species);
  else
    select array[staff_id] into who from private.groomers_for(svc.id, pet.species) where role = 'lead' limit 1;
  end if;

  late := private.days_late_for(pet.id, d);
  price := public.quote_price(svc.id, 0, late);
  first_visit := not exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                              where i.pet_id = pet.id and a.status = 'done');
  mode := coalesce((select value #>> '{}' from public.app_settings where key = 'client_booking'), 'approve');
  instant := not first_visit and (mode = 'instant'
          or (mode = 'instant_on_plan' and exists (
                select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                 where i.pet_id = pet.id and a.status = 'done' and a.starts_at > starts - interval '56 days')));

  insert into public.appointments (client_id, starts_at, ends_at, status, source, notes)
  values (c.id, starts, starts + make_interval(mins => svc.planned_minutes),
          case when instant then 'booked' else 'requested' end, 'client',
          nullif(concat_ws(E'\n', client_notes, case when answers is not null then 'Online answers: ' || answers end), ''))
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

  insert into public.requests (kind, client_id, appointment_id, status, details)
  values ('appointment', c.id, appt, case when instant then 'approved' else 'pending' end, jsonb_build_object(
    'pet', pet.name, 'service', svc.name,
    'summary', to_char(starts at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM'),
    'estimate', price, 'online', true,
    'notes', client_notes, 'answers', answers, 'dontWant', left(private.site_clean(p ->> 'dontWant'), 500),
    'booked', case when instant then 'Booked instantly online'
                   when first_visit then 'Waiting for approval (first visit)'
                   else 'Waiting for approval' end));

  return jsonb_build_object('ok', true, 'status', case when instant then 'booked' else 'requested' end,
    'when', to_char(starts at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'estimate', price, 'service', svc.name, 'pet', pet.name);
end;
$$;

create or replace function public.site_post(p jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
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

  -- ---------- returning clients: cancel and "+" requests ----------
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
      if (p ->> 'acknowledged') is distinct from 'true' then return jsonb_build_object('ok', false, 'error', 'acknowledge'); end if;
      select * into appt from public.appointments
       where id::text = p ->> 'ticket' and client_id = cl.id and status = 'booked';
      if appt.id is null then return jsonb_build_object('ok', false, 'error', 'noappointment'); end if;
      hrs := extract(epoch from (appt.starts_at - now())) / 3600;
      summary := to_char(appt.starts_at at time zone 'America/Toronto', 'YYYY-MM-DD') || ' ' || private.clock(appt.starts_at)
        || coalesce(' | ' || (select string_agg(distinct pp.name, ' & ') from public.appointment_items i join public.pets pp on pp.id = i.pet_id where i.appointment_id = appt.id), '')
        || coalesce(' | ' || (select string_agg(i.description, ' + ') from public.appointment_items i where i.appointment_id = appt.id), '');
      insert into public.requests (kind, client_id, appointment_id, details)
      values ('cancel', cl.id, appt.id, jsonb_build_object(
        'summary', summary,
        'notice', case when hrs < 24 then 'LESS THAN 24 HRS NOTICE (up to 100% fee acknowledged)'
                       when hrs < 48 then 'LESS THAN 48 HRS NOTICE (up to 50% fee acknowledged)'
                       else '48+ hrs notice' end,
        'acknowledged', true));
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
$$;
