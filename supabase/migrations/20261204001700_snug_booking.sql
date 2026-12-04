-- =====================================================================
-- Snug client bookings, limited Saturdays, proper addresses, and booking
-- with flags instead of forced consults (Ellice, Dec 3)
--
-- Plain English:
--   * No gaps: clients are only offered times that sit right next to an
--     existing appointment or personal time (touching, or within 15 minutes),
--     or, on an empty day, the first time of the day. Staff can still book
--     anywhere. Switch off with booking_rules 'no_gaps'.
--   * Saturdays: only on the days listed in app_settings 'open_saturdays'
--     (date + from/to times), and no full service. Applies to staff too,
--     unless they tick "Ignore booking rules". None are listed yet.
--   * Address: must look like a real address (street number and name, and a
--     postal code), because it's used for welfare checks and if a pet isn't
--     picked up. Existing clients without one are asked at check-in.
--   * Booking questions: matting, skin, health change, nervous, senior,
--     big dog or a long gap no longer force a consult. Clients can book; the
--     answers come to us as flags and those bookings always wait for a yes.
--     "I'd rather talk to someone" still offers a consult or a call.
-- =====================================================================

create or replace function private.valid_address(a text)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(btrim(a), '') ~ '^[0-9]+[A-Za-z]?[ ,-]+[A-Za-z]'                       -- street number + street
     and coalesce(a, '') ~* '[A-Z][0-9][A-Z][ -]?[0-9][A-Z][0-9]'                       -- Canadian postal code
     and length(btrim(a)) >= 15
$$;

insert into public.booking_rules (key, description, active) values
  ('no_gaps', 'Clients only see times right next to other appointments (no gaps)', true),
  ('saturdays_limited', 'Saturdays only on set days and times; no full service', true)
on conflict (key) do nothing;
insert into public.app_settings (key, value) values ('open_saturdays', '[]'::jsonb) on conflict (key) do nothing;

-- Times a CLIENT may book: every rule (starts_for), then no gaps.
create or replace function private.client_starts(p_pet uuid, p_service uuid, p_day date)
returns setof timestamptz language plpgsql stable security definer set search_path = '' as $$
declare
  pet public.pets; svc public.services; who uuid[]; t timestamptz; ok boolean; x uuid;
  day_start timestamptz := p_day::timestamp at time zone 'America/Toronto';
  day_end timestamptz := (p_day + 1)::timestamp at time zone 'America/Toronto';
  busy boolean; first_open timestamptz;
begin
  if not exists (select 1 from public.booking_rules where key = 'no_gaps' and active) then
    return query select * from private.starts_for(p_pet, p_service, p_day);
    return;
  end if;
  select * into pet from public.pets where id = p_pet;
  select * into svc from public.services where id = p_service;
  if svc.groomers_needed = 2 then
    select array_agg(staff_id) into who from private.groomers_for(p_service, pet.species);
  else
    select array[staff_id] into who from private.groomers_for(p_service, pet.species) where role = 'lead' limit 1;
  end if;
  if who is null then return; end if;
  busy := exists (select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
                   where s.staff_id = any (who) and a.status in ('booked', 'done') and a.starts_at >= day_start and a.starts_at < day_end)
       or exists (select 1 from public.time_off o where o.staff_id = any (who) and o.starts_at < day_end and o.ends_at > day_start
                     and o.ends_at - o.starts_at < interval '8 hours');
  for t in select * from private.starts_for(p_pet, p_service, p_day) loop
    if not busy then
      -- An empty day: only the first open time, so the day fills from the start.
      return next t; return;
    end if;
    ok := true;
    foreach x in array who loop
      if not (
        exists (select 1 from public.appointments a join public.appointment_staff s on s.appointment_id = a.id
                 where s.staff_id = x and a.status in ('booked', 'done')
                   and ((a.ends_at between t - interval '15 minutes' and t)
                     or (a.starts_at between t + make_interval(mins => svc.planned_minutes)
                                          and t + make_interval(mins => svc.planned_minutes) + interval '15 minutes')))
        or exists (select 1 from public.time_off o
                    where o.staff_id = x and ((o.ends_at between t - interval '15 minutes' and t)
                      or (o.starts_at between t + make_interval(mins => svc.planned_minutes)
                                           and t + make_interval(mins => svc.planned_minutes) + interval '15 minutes')))) then
        ok := false; exit;
      end if;
    end loop;
    if ok then return next t; end if;
  end loop;
end;
$$;
revoke all on function private.client_starts(uuid, uuid, date), private.valid_address(text) from public;

create or replace function private.check_house_rules(
  p_staff uuid, p_starts timestamptz, p_ends timestamptz, p_category text, p_exclude uuid default null)
returns void language plpgsql stable security definer set search_path = '' as $$
declare
  d date := private.local_date(p_starts);
  wd integer := extract(dow from private.local_date(p_starts));
  day_start timestamptz := d::timestamp at time zone 'America/Toronto';
  day_end timestamptz := (d + 1)::timestamp at time zone 'America/Toronto';
begin
  -- Saturdays: only on the set days (app_settings.open_saturdays), inside the set times, and no full service.
  if wd = 6 and exists (select 1 from public.booking_rules where key = 'saturdays_limited' and active) then
    if p_category in ('groom', 'specialist') then
      raise exception 'Booking rule: no full service on Saturdays.';
    end if;
    if not exists (
      select 1 from jsonb_array_elements(coalesce((select value from public.app_settings where key = 'open_saturdays'), '[]'::jsonb)) o
       where (o ->> 'date')::date = d
         and private.local_time(p_starts) >= (o ->> 'from')::time
         and private.local_time(p_ends) <= (o ->> 'to')::time) then
      raise exception 'Booking rule: Saturdays are only open on set days, at set times.';
    end if;
  end if;
  if p_category = 'nails' and exists (select 1 from public.booking_rules where key = 'nails_grouped' and active) then
    if not (
      -- (a) inside a nail block
      exists (select 1 from public.staff_hours h
               where h.staff_id = p_staff and h.kind = 'nail_block' and h.weekday = wd
                 and h.effective_from <= d and (h.effective_to is null or h.effective_to >= d)
                 and h.start_time <= private.local_time(p_starts) and h.end_time >= private.local_time(p_ends))
      -- (b) right next to (or alongside) another nail trim
      or exists (select 1 from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
                  where ast.staff_id = p_staff and a.status in ('booked', 'done')
                    and a.starts_at >= day_start and a.starts_at < day_end
                    and (p_exclude is null or a.id <> p_exclude)
                    and a.ends_at >= p_starts - interval '15 minutes' and a.starts_at <= p_ends + interval '15 minutes'
                    and private.is_nails_only(a.id))
      -- (c) end of the day: no full groom starts after it
      or not exists (select 1 from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
                      where ast.staff_id = p_staff and a.status in ('booked', 'done')
                        and a.starts_at >= day_start and a.starts_at < day_end
                        and (p_exclude is null or a.id <> p_exclude)
                        and a.starts_at >= p_ends
                        and not private.is_nails_only(a.id))
    ) then
      raise exception 'Booking rule: nail trims go next to other nail trims or at the end of the day, not between full grooms.';
    end if;
  end if;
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
  if not private.valid_address(c.address) then client_missing := array_append(client_missing, 'address'); end if;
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
    'have', jsonb_build_object('phone', coalesce(c.phone, ''), 'email', coalesce(c.email, ''), 'address', coalesce(c.address, '')));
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
    if private.site_clean(p ->> 'address') is not null and not private.valid_address(p ->> 'address') then
      return jsonb_build_object('ok', false, 'error', 'address');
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
  last_svc public.services;
  flags text[] := '{}';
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

  -- Ellice, Dec 3: let them book; the concerns go to us as flags instead of forcing a consult.
  flags := array(select r from unnest(reasons) r where r <> 'talk');
  reasons := array(select r from unnest(reasons) r where r = 'talk');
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
      -- Detailed or extensive consults are billed: shown as a note, from the price list.
      'paidConsultPrice', (select base_price from public.services where active and category = 'consult' and base_price > 0
                            order by sort_order limit 1));
  end if;
  return jsonb_build_object('ok', true, 'outcome', 'book', 'flags', to_jsonb(flags),
    'service', jsonb_build_object('id', svc.id, 'name', svc.name, 'price', svc.base_price, 'minutes', svc.planned_minutes));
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
  for d in select generate_series(greatest(coalesce(p_from, today + 1), today + 1),
                                  least(greatest(coalesce(p_from, today + 1), today + 1) + least(greatest(coalesce(p_days, 7), 1), 14) - 1, today + 60),
                                  interval '1 day')::date loop
    select coalesce(jsonb_agg(to_char(t at time zone 'America/Toronto', 'YYYY-MM-DD"T"HH24:MI') order by t), '[]'::jsonb)
      into times from private.client_starts(p_pet, p_service, d) t;
    late := private.days_late_for(p_pet, d);
    result := result || jsonb_build_object('date', d, 'times', times,
      'estimate', public.quote_price(p_service, 0, late),
      'timing', case when late between 8 and 28 then 'Catch-up' when late > 28 then 'Reset' else '' end);
  end loop;
  return jsonb_build_object('ok', true, 'days', result, 'last_day', today + 60);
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
  if not exists (select 1 from private.client_starts(pet.id, svc.id, d) t where t = starts) then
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
  instant := not first_visit and (p ->> 'flagged') is distinct from 'true' and (mode = 'instant'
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

  insert into public.requests (kind, client_id, appointment_id, status, details)
  values ('appointment', c.id, appt, case when instant then 'approved' else 'pending' end, jsonb_build_object(
    'pet', pet.name, 'service', svc.name,
    'summary', to_char(starts at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM'),
    'estimate', price, 'online', true,
    'notes', client_notes, 'answers', answers,
    'earlier', case when (p ->> 'earlier') = 'true' then 'Yes: tell them if an earlier time opens up' end, 'dontWant', left(private.site_clean(p ->> 'dontWant'), 500),
    'flags', nullif(left(private.site_clean(p ->> 'flagText'), 500), ''),
    'booked', case when instant then 'Booked instantly online'
                   when (p ->> 'flagged') = 'true' then 'Waiting for approval (flagged: see their answers)'
                   when first_visit then 'Waiting for approval (first visit)'
                   else 'Waiting for approval' end));

  return jsonb_build_object('ok', true, 'status', case when instant then 'booked' else 'requested' end,
    'when', to_char(starts at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'estimate', price, 'service', svc.name, 'pet', pet.name);
end;
$$;

create or replace function public.site_move(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  o jsonb;
  a public.appointments;
  starts timestamptz; d date; hrs numeric; mins integer;
  today date := (now() at time zone 'America/Toronto')::date;
  old_when text; new_when text; notice text;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  begin
    o := public.site_move_options(p ->> 'code', (p ->> 'ticket')::uuid);
    starts := ((p ->> 'start')::timestamp) at time zone 'America/Toronto';
  exception when others then return jsonb_build_object('ok', false, 'error', 'bad');
  end;
  if not (o ->> 'ok')::boolean then return o; end if;
  select * into a from public.appointments where id = (o ->> 'ticket')::uuid;
  hrs := extract(epoch from (a.starts_at - now())) / 3600;
  if hrs < 48 and (p ->> 'acknowledged') is distinct from 'true' then
    return jsonb_build_object('ok', false, 'error', 'acknowledge');
  end if;
  d := private.local_date(starts);
  if d <= today or d > today + 60 then return jsonb_build_object('ok', false, 'error', 'date'); end if;
  perform set_config('crzy.skip_rules', '', true);  -- clients never skip rules
  if not exists (select 1 from private.client_starts((o -> 'pet' ->> 'id')::uuid, (o -> 'service' ->> 'id')::uuid, d) t where t = starts) then
    return jsonb_build_object('ok', false, 'error', 'taken');
  end if;
  mins := extract(epoch from (a.ends_at - a.starts_at)) / 60;
  old_when := to_char(a.starts_at at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM');
  new_when := to_char(starts at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM');
  begin
    -- One step: the double-booking guard re-checks the new time as it moves.
    update public.appointments
       set starts_at = starts, ends_at = starts + make_interval(mins => mins),
           notes = concat_ws(E'\n', nullif(notes, ''), 'Moved online from ' || old_when)
     where id = a.id;
  exception when others then return jsonb_build_object('ok', false, 'error', 'taken');
  end;
  notice := case when hrs < 24 then 'LESS THAN 24 HRS NOTICE (up to 100% fee acknowledged)'
                 when hrs < 48 then 'LESS THAN 48 HRS NOTICE (up to 50% fee acknowledged)'
                 else '48+ hrs notice' end;
  insert into public.requests (kind, client_id, appointment_id, status, details)
  values ('appointment', c.id, a.id, case when hrs < 48 then 'pending' else 'approved' end, jsonb_build_object(
    'pet', o -> 'pet' ->> 'name', 'service', o -> 'service' ->> 'name',
    'summary', 'Moved from ' || old_when || ' to ' || new_when, 'notice', notice, 'online', true,
    'booked', case when hrs < 48 then 'Moved online, short notice: decide on the fee' else 'Moved online' end));
  return jsonb_build_object('ok', true, 'when', to_char(starts at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'pet', o -> 'pet' ->> 'name', 'service', o -> 'service' ->> 'name', 'shortNotice', hrs < 48);
end;
$$;
