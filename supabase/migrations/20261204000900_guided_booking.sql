-- =====================================================================
-- Guided booking, checked details, and "add a pet" (Ellice, Dec 3)
--
-- Plain English:
--   * Check-in now also needs a real phone number (10 digits) and each
--     pet's breed. Emergency contact comes in as a name + a checked phone.
--   * Clients never pick from the service menu. They answer a few questions
--     and site_recommend picks the service, or says "let's take a look first"
--     (free consultation, or a one-tap call request) whenever there's doubt:
--     matting, skin, health change / new meds, nervous or has snapped,
--     over 13 years, dog over 50 lb, more than 4 months since the last groom.
--   * Puppies and kittens up to 8 months get the Puppy/Kitten Program.
--   * Clients can add a new pet while booking. A pet's first visit with us
--     always waits for approval, whatever the booking setting is.
--   * Every online booking and call request carries the client's answers,
--     so staff see what they said.
-- =====================================================================

-- ---------- phone numbers ----------
create or replace function private.phone_digits(p text)
returns text language sql immutable set search_path = '' as $$
  select case when length(d) = 11 and left(d, 1) = '1' then substr(d, 2) else d end
    from (select regexp_replace(coalesce(p, ''), '\D', '', 'g') as d) x
$$;

-- A real North American number: 10 digits, area code and exchange can't start with 0 or 1.
create or replace function private.valid_phone(p text)
returns boolean language sql immutable set search_path = '' as $$
  select private.phone_digits(p) ~ '^[2-9][0-9]{2}[2-9][0-9]{6}$'
$$;

create or replace function private.format_phone(p text)
returns text language sql immutable set search_path = '' as $$
  select case when private.valid_phone(p)
              then substr(d, 1, 3) || '-' || substr(d, 4, 3) || '-' || substr(d, 7, 4) end
    from (select private.phone_digits(p) as d) x
$$;

-- ---------- a pet's age in months (birthday, or the owner's "about N years") ----------
create or replace function private.pet_age_months(p_pet uuid)
returns numeric language plpgsql stable security definer set search_path = '' as $$
declare pet public.pets; n numeric;
begin
  select * into pet from public.pets where id = p_pet;
  if pet.birth_date is not null then return round((current_date - pet.birth_date) / 30.44, 1); end if;
  begin n := substring(coalesce(pet.age_note, '') from '([0-9]+(?:\.[0-9]+)?)')::numeric;
  exception when others then n := null; end;
  if n is null then return null; end if;
  if pet.age_note ~* 'month|mo\M' then return n; end if;
  return n * 12;
end;
$$;

-- Days since this pet's last completed groom, bath or program visit (null = none on record).
create or replace function private.days_since_groom(p_pet uuid)
returns integer language sql stable security definer set search_path = '' as $$
  select (current_date - max(private.local_date(a.starts_at)))::integer
    from public.appointments a
    join public.appointment_items i on i.appointment_id = a.id
    join public.services s on s.id = i.service_id
   where i.pet_id = p_pet and a.status = 'done' and s.category in ('groom', 'bath_tidy', 'program', 'specialist')
$$;

-- ---------- check-in: what's still needed ----------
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
  if coalesce(btrim(c.alternate_contact), '') = '' then client_missing := array_append(client_missing, 'emergency_contact'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'species', p.species,
           'missing', to_jsonb(array_remove(array[
              case when coalesce(btrim(p.breed), '') = '' then 'breed' end,
              case when p.weight_lbs is null then 'weight' end,
              case when p.birth_date is null and coalesce(btrim(p.age_note), '') = '' then 'age' end,
              case when coalesce(btrim(h.vet_clinic), '') = '' then 'vet' end], null))) order by p.name), '[]'::jsonb)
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

-- ---------- check-in: save details (checked) or the signed policies ----------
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

-- ---------- booking options: pets plus what the questions need ----------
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

-- ---------- the questions → a service, or "let's take a look first" ----------
-- p: code, pet, want (full | bath | nails | nails_plus | ebb | unsure),
--    help (when unsure: coat | fresh | nails | talk), coat, concerns [matting, skin, health, nervous],
--    lastGroom (only when we have no visit on record: under2 | 2to4 | over4 | never)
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

-- ---------- add a pet while booking ----------
create or replace function public.site_add_pet(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  nm text := left(private.site_clean(p ->> 'name'), 60);
  sp text := lower(coalesce(p ->> 'species', ''));
  br text := left(private.site_clean(p ->> 'breed'), 100);
  vet text := left(private.site_clean(p ->> 'vet'), 150);
  rab text := lower(coalesce(p ->> 'rabies', ''));
  w numeric; bd date; yrs numeric; pid uuid;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  if rab = 'no' then return jsonb_build_object('ok', false, 'error', 'rabies'); end if;
  begin w := nullif(p ->> 'weight', '')::numeric; exception when others then w := null; end;
  begin bd := nullif(p ->> 'birthDate', '')::date; exception when others then bd := null; end;
  begin yrs := nullif(p ->> 'ageYears', '')::numeric; exception when others then yrs := null; end;
  if bd is not null and (bd > current_date or bd < current_date - interval '35 years') then bd := null; end if;
  if yrs is not null and (yrs < 0 or yrs >= 35) then yrs := null; end if;
  if nm is null or sp not in ('dog', 'cat') or br is null or vet is null or rab not in ('yes', 'vet_note')
     or w is null or w <= 0 or w >= 250 or (bd is null and yrs is null) then
    return jsonb_build_object('ok', false, 'error', 'missing');
  end if;
  if (select count(*) from public.pets where client_id = c.id and status = 'active') >= 12 then
    return jsonb_build_object('ok', false, 'error', 'toomany');
  end if;
  insert into public.pets (client_id, name, species, breed, birth_date, age_note, weight_lbs)
  values (c.id, nm, sp, br, bd,
          case when bd is null then 'About ' || trim(to_char(yrs, 'FM990.9')) || ' years (owner, '
                                    || to_char(now() at time zone 'America/Toronto', 'Mon YYYY') || ')' end,
          round(w, 1))
  returning id into pid;
  insert into public.pet_health (pet_id, vet_clinic, rabies_status)
  values (pid, vet, case rab when 'yes' then 'vaccinated' else 'vet_note' end);
  insert into public.requests (kind, client_id, status, details)
  values ('other', c.id, 'pending', jsonb_build_object(
    'notes', 'Added a new pet online: ' || nm || ' (' || sp || ', ' || br || ', ' || round(w, 1) || ' lb'
             || case when rab = 'vet_note' then ', rabies: vet note to check' else '' end || ')'));
  return jsonb_build_object('ok', true, 'pet', jsonb_build_object(
    'id', pid, 'name', nm, 'species', sp, 'breed', br, 'coat', '', 'weight', round(w, 1),
    'months', private.pet_age_months(pid), 'groomDays', null, 'seen', false));
end;
$$;

-- ---------- one-tap "please call me", carrying their answers ----------
create or replace function public.site_call_me(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p ->> 'code');
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  -- A second tap within 10 minutes doesn't make a second request.
  if exists (select 1 from public.requests where client_id = c.id and kind = 'callback' and status = 'pending'
              and created_at > now() - interval '10 minutes') then
    return jsonb_build_object('ok', true);
  end if;
  insert into public.requests (kind, client_id, status, details)
  values ('callback', c.id, 'pending', jsonb_build_object(
    'name', btrim(c.first_name || ' ' || coalesce(c.last_name, '')),
    'phone', c.phone,
    'callbackTime', 'Any time',
    'pet', left(private.site_clean(p ->> 'pet'), 60),
    'answers', left(private.site_clean(p ->> 'answers'), 800),
    'notes', coalesce(left(private.site_clean(p ->> 'notes'), 500), 'Asked for a call while booking online')));
  return jsonb_build_object('ok', true);
end;
$$;

-- ---------- booking: first visits wait for approval; answers go along ----------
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

  insert into public.requests (kind, client_id, appointment_id, status, details)
  values ('appointment', c.id, appt, case when instant then 'approved' else 'pending' end, jsonb_build_object(
    'pet', pet.name, 'service', svc.name,
    'summary', to_char(starts at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM'),
    'estimate', price, 'online', true,
    'notes', client_notes, 'answers', answers,
    'booked', case when instant then 'Booked instantly online'
                   when first_visit then 'Waiting for approval (first visit)'
                   else 'Waiting for approval' end));

  return jsonb_build_object('ok', true, 'status', case when instant then 'booked' else 'requested' end,
    'when', to_char(starts at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'estimate', price, 'service', svc.name, 'pet', pet.name);
end;
$$;

revoke all on function private.phone_digits(text), private.valid_phone(text), private.format_phone(text),
  private.pet_age_months(uuid), private.days_since_groom(uuid) from public;
revoke all on function public.site_recommend(jsonb), public.site_add_pet(jsonb), public.site_call_me(jsonb) from public;
grant execute on function public.site_recommend(jsonb), public.site_add_pet(jsonb), public.site_call_me(jsonb) to anon, authenticated;
