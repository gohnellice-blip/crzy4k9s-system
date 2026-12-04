-- =====================================================================
-- Client account: my details, visits & balance, "same as last time",
-- "earlier time" wish, and a gentle way to say a pet has passed (Dec 3)
--
-- Plain English:
--   * site_profile: what we have on file, for the client's "My details" page.
--   * site_update_profile: they can change it any time (same checks as
--     check-in); staff get a note saying what changed.
--   * site_history: past visits (what, and what was paid) and any open
--     balance (cancellation / late / no-show fees). Read only.
--   * site_pet_gone: "has passed away" or "no longer with me". The pet stops
--     showing; staff get a note, including any upcoming appointments to sort.
--   * Booking: "Same as last time" re-picks last time's service for today's
--     weight (any doubt still means a look first), and clients can ask to be
--     told if an earlier time opens up.
-- =====================================================================

create or replace function public.site_profile(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  return jsonb_build_object('ok', true,
    'name', btrim(c.first_name || ' ' || coalesce(c.last_name, '')),
    'phone', coalesce(c.phone, ''), 'email', coalesce(c.email, ''), 'address', coalesce(c.address, ''),
    'emergency', coalesce(c.alternate_contact, ''),
    'pets', coalesce((select jsonb_agg(jsonb_build_object(
        'id', p.id, 'name', p.name, 'species', p.species, 'breed', coalesce(p.breed, ''),
        'weight', p.weight_lbs, 'birthDate', p.birth_date, 'ageNote', coalesce(p.age_note, ''),
        'vet', coalesce(h.vet_clinic, ''), 'rabies', coalesce(h.rabies_status, 'unknown')) order by p.name)
      from public.pets p left join public.pet_health h on h.pet_id = p.id
     where p.client_id = c.id and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat')), '[]'::jsonb));
end;
$$;

create or replace function public.site_update_profile(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  result jsonb;
  changed text[] := '{}';
  pet jsonb;
  pname text;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  result := public.site_checkin(jsonb_set(p, '{kind}', '"profile"'));
  if not coalesce((result ->> 'ok')::boolean, false) then return result; end if;
  -- Tell staff what changed (names of things only).
  if private.site_clean(p ->> 'phone') is not null and private.format_phone(p ->> 'phone') is distinct from c.phone then changed := changed || 'phone'::text; end if;
  if private.site_clean(p ->> 'email') is not null and lower(private.site_clean(p ->> 'email')) is distinct from lower(coalesce(c.email, '')) then changed := changed || 'email'::text; end if;
  if private.site_clean(p ->> 'address') is not null and private.site_clean(p ->> 'address') is distinct from c.address then changed := changed || 'address'::text; end if;
  if private.site_clean(p ->> 'emergencyName') is not null then changed := changed || 'emergency contact'::text; end if;
  for pet in select * from jsonb_array_elements(coalesce(p -> 'pets', '[]'::jsonb)) loop
    select name into pname from public.pets where id::text = pet ->> 'id' and client_id = c.id;
    if pname is not null then changed := changed || (pname || ' (' || coalesce(nullif(array_to_string(array_remove(array[
        case when private.site_clean(pet ->> 'breed') is not null then 'breed' end,
        case when private.site_clean(pet ->> 'weight') is not null then 'weight' end,
        case when private.site_clean(pet ->> 'birthDate') is not null or private.site_clean(pet ->> 'ageYears') is not null then 'age' end,
        case when private.site_clean(pet ->> 'vet') is not null then 'vet' end,
        case when private.site_clean(pet ->> 'rabies') is not null then 'rabies: ' || (pet ->> 'rabies') end], null), ', '), ''), 'checked') || ')'); end if;
  end loop;
  if cardinality(changed) > 0 then
    insert into public.requests (kind, client_id, status, details)
    values ('other', c.id, 'pending', jsonb_build_object('notes', 'Updated their details online: ' || array_to_string(changed, '; ')));
  end if;
  return public.site_profile(p ->> 'code');
end;
$$;

create or replace function public.site_history(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  return jsonb_build_object('ok', true,
    'visits', coalesce((select jsonb_agg(v order by v ->> 'date' desc) from (
        select jsonb_build_object(
          'date', private.local_date(a.starts_at),
          'items', (select jsonb_agg(jsonb_build_object('pet', coalesce(pp.name, ''), 'service', coalesce(i.description, s.name, ''),
                                                        'price', coalesce(i.final_price, i.quoted_price)) order by pp.name)
                      from public.appointment_items i left join public.pets pp on pp.id = i.pet_id
                      left join public.services s on s.id = i.service_id
                     where i.appointment_id = a.id),
          'paid', (select sum(amount) from public.payments pay where pay.appointment_id = a.id)) as v
          from public.appointments a
         where a.client_id = c.id and a.status = 'done' and a.starts_at > now() - interval '3 years'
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
$$;

create or replace function public.site_pet_gone(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  pet public.pets;
  why text := p ->> 'reason';
  upcoming text;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if why not in ('passed_away', 'rehomed') then return jsonb_build_object('ok', false, 'error', 'reason'); end if;
  begin
    select * into pet from public.pets where id = (p ->> 'pet')::uuid and client_id = c.id and status = 'active';
  exception when others then return jsonb_build_object('ok', false, 'error', 'pet');
  end;
  if pet.id is null then return jsonb_build_object('ok', false, 'error', 'pet'); end if;
  update public.pets set status = case why when 'passed_away' then 'passed_away' else 'archived' end where id = pet.id;
  select string_agg(to_char(a.starts_at at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM'), '; ' order by a.starts_at) into upcoming
    from public.appointments a join public.appointment_items i on i.appointment_id = a.id
   where i.pet_id = pet.id and a.status in ('booked', 'requested') and a.starts_at > now();
  insert into public.requests (kind, client_id, status, details)
  values ('other', c.id, 'pending', jsonb_build_object('pet', pet.name,
    'notes', case why when 'passed_away' then pet.name || ' has passed away (told us online).'
                      else pet.name || ' is no longer with this client (told us online).' end
             || case when upcoming is not null then ' Upcoming appointments to sort out: ' || upcoming else '' end));
  return jsonb_build_object('ok', true);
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
        'lastService', (select s.name from public.appointment_items i join public.appointments a on a.id = i.appointment_id
                         join public.services s on s.id = i.service_id
                        where i.pet_id = p.id and a.status in ('done', 'booked') and s.active and s.online_bookable and not s.needs_consult
                          and s.category in ('groom', 'bath_tidy', 'nails')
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
  last_svc public.services;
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
    'booked', case when instant then 'Booked instantly online'
                   when first_visit then 'Waiting for approval (first visit)'
                   else 'Waiting for approval' end));

  return jsonb_build_object('ok', true, 'status', case when instant then 'booked' else 'requested' end,
    'when', to_char(starts at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'estimate', price, 'service', svc.name, 'pet', pet.name);
end;
$$;

revoke all on function public.site_profile(text), public.site_update_profile(jsonb), public.site_history(text), public.site_pet_gone(jsonb) from public;
grant execute on function public.site_profile(text), public.site_update_profile(jsonb), public.site_history(text), public.site_pet_gone(jsonb) to anon, authenticated;
