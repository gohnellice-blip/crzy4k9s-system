-- =====================================================================
-- Pet profiles, round 2 (Ellice, Dec 20): clients mark the spots to be
-- gentle with themselves, and can add their own profile photo.
--
-- Plain English:
-- * "Spots to be gentle with" are now marks the client taps anywhere on a
--   dog or cat outline. Each mark keeps where it was tapped and the body
--   area it falls in (ears, face, neck, chest, back, sides, tummy, hips,
--   tail, front legs, back legs, front paws, back paws). The area words
--   (gentle_spots) are worked out from the marks, so staff still read words.
-- * A client can upload a photo just for the profile picture. It goes in the
--   same PRIVATE storage folder as their other photos (only that family and
--   staff can see it). It is NOT added to the next visit and does not show
--   in "Notes & photos for us" or the staff upload lists.
-- * Nothing changes for any visit, price, booking or text.
-- Safe to run twice.
-- =====================================================================

-- 1. Where each mark is: 'x|y|area' (x 0-400, y 0-240 on the outline). Up to 12.
alter table public.pets add column if not exists gentle_marks text[] not null default '{}';
do $$ begin
  alter table public.pets add constraint pets_gentle_marks_ok check (
    cardinality(gentle_marks) <= 12 and (cardinality(gentle_marks) = 0 or array_to_string(gentle_marks, ',') ~
      '^\d{1,3}\|\d{1,3}\|[a-z_]+(,\d{1,3}\|\d{1,3}\|[a-z_]+)*$'));
exception when duplicate_object then null; end $$;
comment on column public.pets.gentle_marks is 'Client''s own marks on the pet outline: ''x|y|area'' (x 0-400, y 0-240). gentle_spots = their areas.';

-- 2. More areas, now that clients can tap anywhere.
alter table public.pets drop constraint if exists pets_gentle_spots_known;
alter table public.pets add constraint pets_gentle_spots_known check (gentle_spots <@ array['ears', 'face', 'neck', 'chest', 'back', 'sides',
  'tummy', 'hips', 'tail', 'front_legs', 'back_legs', 'front_paws', 'back_paws']::text[]);
comment on column public.pets.gentle_spots is 'Areas of the client''s gentle_marks: ears, face, neck, chest, back, sides, tummy, hips, tail, front_legs, back_legs, front_paws, back_paws.';

-- Where an area sits on the outline (for spots saved before marks existed).
create or replace function private.gentle_anchor(p_species text, p_area text)
returns text language sql immutable set search_path = '' as $$
  select case when p_species = 'cat' then case p_area
      when 'ears' then '322|76' when 'face' then '342|104' when 'neck' then '302|114' when 'chest' then '298|146'
      when 'back' then '210|120' when 'sides' then '220|140' when 'tummy' then '220|160' when 'hips' then '142|140'
      when 'tail' then '98|166' when 'front_legs' then '287|186' when 'back_legs' then '148|190'
      when 'front_paws' then '290|216' when 'back_paws' then '150|216' end
    else case p_area
      when 'ears' then '293|72' when 'face' then '332|68' when 'neck' then '272|96' when 'chest' then '266|132'
      when 'back' then '200|110' when 'sides' then '210|132' when 'tummy' then '205|152' when 'hips' then '136|124'
      when 'tail' then '106|150' when 'front_legs' then '251|184' when 'back_legs' then '136|182'
      when 'front_paws' then '255|216' when 'back_paws' then '134|216' end end
$$;
revoke all on function private.gentle_anchor(text, text) from public, anon, authenticated;

-- Any spots saved the old way become marks (live had none on Dec 20; this is for safety).
update public.pets set gentle_marks = (select coalesce(array_agg(private.gentle_anchor(species, s) || '|' || s), '{}') from unnest(gentle_spots) s)
 where cardinality(gentle_spots) > 0 and cardinality(gentle_marks) = 0;

-- 3. A photo uploaded just for the profile picture.
alter table public.pet_uploads drop constraint if exists pet_uploads_kind_check;
alter table public.pet_uploads add constraint pet_uploads_kind_check check (kind in ('note', 'photo', 'vaccine_proof', 'vet_call', 'profile_photo'));

create or replace function private.pet_photo_ok(p_client uuid, p_pet uuid, p_path text)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_path is not null and p_path like p_client::text || '/' || p_pet::text || '/%' and (
    exists (select 1 from public.pet_uploads u where u.pet_id = p_pet and u.client_id = p_client and u.kind in ('photo', 'profile_photo') and u.path = p_path)
    or exists (select 1 from public.client_reports r where r.pet_id = p_pet and r.status = 'sent' and p_path = any (r.photo_paths)))
$$;
revoke all on function private.pet_photo_ok(uuid, uuid, text) from public, anon, authenticated;

-- Same as before, plus 'profile_photo' (signed-in only, own folder, not added to a visit, no staff request).
create or replace function public.site_add_upload(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  pet public.pets;
  k text := p ->> 'kind';
  path text := nullif(btrim(coalesce(p ->> 'path', '')), '');
  note text := left(private.site_clean(p ->> 'note'), 1000);
  appt uuid; vet text;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if k not in ('note', 'photo', 'vaccine_proof', 'vet_call', 'profile_photo') then return jsonb_build_object('ok', false, 'error', 'kind'); end if;
  begin
    select * into pet from public.pets where id = (p ->> 'pet')::uuid and client_id = c.id and status = 'active';
  exception when others then return jsonb_build_object('ok', false, 'error', 'pet');
  end;
  if pet.id is null then return jsonb_build_object('ok', false, 'error', 'pet'); end if;
  if k in ('photo', 'vaccine_proof', 'profile_photo') then
    -- Files: only a signed-in client, and only from their own folder.
    if c.auth_user_id is null or c.auth_user_id is distinct from (select auth.uid()) then
      return jsonb_build_object('ok', false, 'error', 'signin');
    end if;
    if path is null or path not like c.id::text || '/' || pet.id::text || '/%' or path like '%..%' then
      return jsonb_build_object('ok', false, 'error', 'path');
    end if;
  elsif k = 'note' and note is null then
    return jsonb_build_object('ok', false, 'error', 'empty');
  end if;
  if (select count(*) from public.pet_uploads where client_id = c.id and created_at > now() - interval '1 day') >= 30 then
    return jsonb_build_object('ok', false, 'error', 'toomany');
  end if;
  if k <> 'profile_photo' then
    select a.id into appt from public.appointments a join public.appointment_items i on i.appointment_id = a.id
     where i.pet_id = pet.id and a.status in ('booked', 'requested') and a.starts_at > now()
     order by a.starts_at limit 1;
  end if;
  insert into public.pet_uploads (client_id, pet_id, appointment_id, kind, path, note)
  values (c.id, pet.id, appt, k, case when k in ('photo', 'vaccine_proof', 'profile_photo') then path end,
          case when k = 'profile_photo' then null else note end);
  if k in ('vaccine_proof', 'vet_call') then
    select vet_clinic into vet from public.pet_health where pet_id = pet.id;
    insert into public.requests (kind, client_id, status, details)
    values ('other', c.id, 'pending', jsonb_build_object('pet', pet.name,
      'notes', case k when 'vaccine_proof' then 'Uploaded rabies proof for ' || pet.name || ': please check it (pet''s file).'
                      else 'Please call ' || coalesce(vet, 'their vet') || ' to confirm ' || pet.name || '''s rabies vaccination and wellness.' end));
  end if;
  return jsonb_build_object('ok', true, 'path', case when k in ('photo', 'vaccine_proof', 'profile_photo') then path end);
end;
$$;
revoke all on function public.site_add_upload(jsonb) from public;
grant execute on function public.site_add_upload(jsonb) to anon, authenticated;

-- 4. The client's page: same as 20261220003000, plus gentleMarks.
create or replace function public.site_profile(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  return jsonb_build_object('ok', true,
    'name', btrim(c.first_name || ' ' || coalesce(c.last_name, '')),
    'phone', coalesce(c.phone, ''), 'email', coalesce(c.email, ''), 'address', coalesce(c.address, ''),
    'emergency', coalesce(c.alternate_contact, ''),
    'traitChoices', coalesce((select value from public.app_settings where key = 'pet_traits'), '[]'::jsonb),
    'pets', coalesce((select jsonb_agg(jsonb_build_object(
        'id', p.id, 'name', p.name, 'species', p.species, 'breed', coalesce(p.breed, ''),
        'weight', p.weight_lbs, 'birthDate', p.birth_date, 'ageNote', coalesce(p.age_note, ''),
        'vet', coalesce(h.vet_clinic, ''), 'rabies', coalesce(h.rabies_status, 'unknown'),
        'nickname', coalesce(p.nickname, ''), 'gotchaDate', p.gotcha_date,
        'likes', coalesce(p.likes, ''), 'relax', coalesce(p.relax, ''), 'remember', coalesce(p.remember, ''),
        'traits', to_jsonb(p.traits), 'gentleSpots', to_jsonb(p.gentle_spots), 'gentleMarks', to_jsonb(p.gentle_marks), 'banner', p.banner,
        -- The photo path is only handed out when it is still one of the pet's own photos.
        'photo', case when private.pet_photo_ok(c.id, p.id, p.photo_path) then p.photo_path end) order by p.name)
      from public.pets p left join public.pet_health h on h.pet_id = p.id
     where p.client_id = c.id and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat')), '[]'::jsonb));
end;
$$;

-- 5. Save one or more profile parts for one pet (as 20261220003000, plus gentleMarks).
-- gentleMarks: ['x|y|area', ...]; gentle_spots become their areas. gentleSpots alone still works (old page).
-- Save one or more profile parts for one pet. Only the keys sent are changed;
-- an empty string clears a text. Returns the whole page again (like site_update_profile).
create or replace function public.site_save_pet_profile(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  pet public.pets;
  allowed text[];
  t text[];
  g text[];
  m text[];
  areas constant text[] := array['ears', 'face', 'neck', 'chest', 'back', 'sides', 'tummy', 'hips', 'tail', 'front_legs', 'back_legs', 'front_paws', 'back_paws'];
  noticed text[] := '{}';
  ph text;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  select * into pet from public.pets
   where id::text = p ->> 'pet' and client_id = c.id and status = 'active' and merged_into is null;
  if pet.id is null then return jsonb_build_object('ok', false, 'error', 'pet', 'message', 'We couldn''t find that pet on your page.'); end if;

  if p ? 'traits' then
    select coalesce(array_agg(x), '{}') into allowed
      from jsonb_array_elements_text(coalesce((select value from public.app_settings where key = 'pet_traits'), '[]'::jsonb)) x;
    select coalesce(array_agg(distinct x), '{}') into t from jsonb_array_elements_text(
      case when jsonb_typeof(p -> 'traits') = 'array' then p -> 'traits' else '[]'::jsonb end) x;
    -- Words no longer on the list may stay if the pet already had them.
    if not t <@ (allowed || pet.traits) then return jsonb_build_object('ok', false, 'error', 'traits', 'message', 'Please pick from the list.'); end if;
    if cardinality(t) > 4 then return jsonb_build_object('ok', false, 'error', 'traits', 'message', 'Pick up to 4.'); end if;
  end if;
  if p ? 'gentleMarks' then
    select coalesce(array_agg(x order by o), '{}') into m from jsonb_array_elements_text(
      case when jsonb_typeof(p -> 'gentleMarks') = 'array' then p -> 'gentleMarks' else '[]'::jsonb end) with ordinality as e(x, o);
    if cardinality(m) > 12 then
      return jsonb_build_object('ok', false, 'error', 'gentleMarks', 'message', 'Up to 12 marks, please.');
    end if;
    if exists (select 1 from unnest(m) x where case when x ~ '^\d{1,3}\|\d{1,3}\|[a-z_]+$'
                 then split_part(x, '|', 1)::int > 400 or split_part(x, '|', 2)::int > 240 or not split_part(x, '|', 3) = any (areas)
                 else true end) then
      return jsonb_build_object('ok', false, 'error', 'gentleMarks', 'message', 'Please tap the spots on the picture.');
    end if;
    select coalesce(array_agg(a order by fo), '{}') into g
      from (select split_part(x, '|', 3) a, min(o) fo from unnest(m) with ordinality as e(x, o) group by 1) s;
  elsif p ? 'gentleSpots' then
    select coalesce(array_agg(distinct x), '{}') into g from jsonb_array_elements_text(
      case when jsonb_typeof(p -> 'gentleSpots') = 'array' then p -> 'gentleSpots' else '[]'::jsonb end) x;
    if not g <@ areas then
      return jsonb_build_object('ok', false, 'error', 'gentleSpots', 'message', 'Please tap the spots on the picture.');
    end if;
    select coalesce(array_agg(private.gentle_anchor(pet.species, s) || '|' || s), '{}') into m from unnest(g) s;
  end if;
  if p ? 'banner' and coalesce(p ->> 'banner', '') not in ('spots', 'paws', 'plain') then
    return jsonb_build_object('ok', false, 'error', 'banner', 'message', 'Please pick a banner.');
  end if;
  if p ? 'gotchaDate' and nullif(p ->> 'gotchaDate', '') is not null
     and (p ->> 'gotchaDate' !~ '^\d{4}-\d{2}-\d{2}$' or (p ->> 'gotchaDate')::date > private.local_date(now())) then
    return jsonb_build_object('ok', false, 'error', 'gotchaDate', 'message', 'Please pick a day that has already happened.');
  end if;
  if p ? 'photo' then
    ph := nullif(p ->> 'photo', '');
    if ph is not null and not private.pet_photo_ok(c.id, pet.id, ph) then
      return jsonb_build_object('ok', false, 'error', 'photo', 'message', 'Please pick one of ' || pet.name || '''s photos.');
    end if;
  end if;

  -- What staff should hear about (only the two that matter at the table).
  if p ? 'remember' and coalesce(left(private.site_clean(p ->> 'remember'), 500), '') is distinct from coalesce(pet.remember, '') then
    noticed := noticed || 'Please remember'::text;
  end if;
  if (p ? 'gentleMarks' or p ? 'gentleSpots') and m is distinct from pet.gentle_marks then
    noticed := noticed || 'gentle spots'::text;
  end if;

  update public.pets set
    nickname     = case when p ? 'nickname' then left(private.site_clean(p ->> 'nickname'), 40) else nickname end,
    gotcha_date  = case when p ? 'gotchaDate' then nullif(p ->> 'gotchaDate', '')::date else gotcha_date end,
    likes        = case when p ? 'likes' then left(private.site_clean(p ->> 'likes'), 160) else likes end,
    relax        = case when p ? 'relax' then left(private.site_clean(p ->> 'relax'), 160) else relax end,
    remember     = case when p ? 'remember' then left(private.site_clean(p ->> 'remember'), 500) else remember end,
    traits       = case when p ? 'traits' then t else traits end,
    gentle_spots = case when p ? 'gentleMarks' or p ? 'gentleSpots' then g else gentle_spots end,
    gentle_marks = case when p ? 'gentleMarks' or p ? 'gentleSpots' then m else gentle_marks end,
    banner       = case when p ? 'banner' then p ->> 'banner' else banner end,
    photo_path   = case when p ? 'photo' then ph else photo_path end,
    updated_at   = now()
  where id = pet.id;

  if cardinality(noticed) > 0 then
    insert into public.staff_notes (author_id, to_id, body)
    values (null, null, left('Pet profile updated: ' || pet.name || ' (' || btrim(c.first_name || ' ' || coalesce(c.last_name, ''))
      || ') changed ' || array_to_string(noticed, ' and '), 500));
  end if;
  return public.site_profile(p ->> 'code');
end;
$$;

revoke all on function public.site_profile(text), public.site_save_pet_profile(jsonb) from public;
grant execute on function public.site_profile(text), public.site_save_pet_profile(jsonb) to anon, authenticated;
