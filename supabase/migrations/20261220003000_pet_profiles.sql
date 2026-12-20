-- =====================================================================
-- Client pet profiles, step A (database only; the screens come next).
--
-- Plain English: each pet gets a few things the client can fill in and
-- change any time from their own page: a nickname, gotcha day, favourite
-- things, what helps them relax, "Please remember", up to 4 personality
-- words, spots to be gentle with, a banner, and a profile photo picked
-- from that pet's own photos.
--
-- * Nothing changes for any visit, price or booking.
-- * Staff get one quiet line in Notifications (Notes) when "Please
--   remember" or the gentle spots change. Nothing else sends a note.
-- * The personality words come from a list staff can edit in Settings
--   (app_settings 'pet_traits'); the gentle spots are a fixed set.
-- * The profile photo must be one of that pet's own photos (one the
--   client sent, or one from a sent visit summary). Staff can set any.
-- * Staff-only notes (pet_care_notes) are untouched and never shown.
-- Safe to run twice.
-- =====================================================================

alter table public.pets add column if not exists nickname     text;
alter table public.pets add column if not exists gotcha_date  date;
alter table public.pets add column if not exists likes        text;
alter table public.pets add column if not exists relax        text;
alter table public.pets add column if not exists remember     text;
alter table public.pets add column if not exists traits       text[] not null default '{}';
alter table public.pets add column if not exists gentle_spots text[] not null default '{}';
alter table public.pets add column if not exists banner       text not null default 'spots';

do $$ begin
  alter table public.pets add constraint pets_profile_lengths check (
    (nickname is null or length(nickname) <= 40) and (likes is null or length(likes) <= 160)
    and (relax is null or length(relax) <= 160) and (remember is null or length(remember) <= 500));
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.pets add constraint pets_traits_max check (cardinality(traits) <= 4);
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.pets add constraint pets_gentle_spots_known check (gentle_spots <@ array['ears', 'face', 'tail', 'back', 'tummy', 'hips', 'front_paws', 'back_paws']::text[]);
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.pets add constraint pets_banner_known check (banner in ('spots', 'paws', 'plain'));
exception when duplicate_object then null; end $$;

comment on column public.pets.remember is 'Client''s standing note ("Please remember"), shown to the groomer at every visit.';
comment on column public.pets.gentle_spots is 'Client-marked spots to be gentle with: ears, face, tail, back, tummy, hips, front_paws, back_paws.';
comment on column public.pets.traits is 'Up to 4 personality words picked by the client from app_settings pet_traits.';

-- The personality words (staff can change the list in Settings; words already saved stay on the pet).
insert into public.app_settings (key, value) values ('pet_traits', '["Treat lover", "Shy at first", "Wiggly", "Talker", "Senior", "Velcro pet", "Loves a towel dry", "Nervous of dryers", "Brave", "Couch potato", "Puppy energy", "Likes to watch"]'::jsonb)
on conflict (key) do nothing;

-- Is this storage path one of this pet's own photos the client may see?
create or replace function private.pet_photo_ok(p_client uuid, p_pet uuid, p_path text)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_path is not null and p_path like p_client::text || '/' || p_pet::text || '/%' and (
    exists (select 1 from public.pet_uploads u where u.pet_id = p_pet and u.client_id = p_client and u.kind = 'photo' and u.path = p_path)
    or exists (select 1 from public.client_reports r where r.pet_id = p_pet and r.status = 'sent' and p_path = any (r.photo_paths)))
$$;
revoke all on function private.pet_photo_ok(uuid, uuid, text) from public, anon, authenticated;

-- The client's page: same as before, plus the profile fields and the trait list.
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
        'traits', to_jsonb(p.traits), 'gentleSpots', to_jsonb(p.gentle_spots), 'banner', p.banner,
        -- The photo path is only handed out when it is still one of the pet's own photos.
        'photo', case when private.pet_photo_ok(c.id, p.id, p.photo_path) then p.photo_path end) order by p.name)
      from public.pets p left join public.pet_health h on h.pet_id = p.id
     where p.client_id = c.id and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat')), '[]'::jsonb));
end;
$$;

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
  if p ? 'gentleSpots' then
    select coalesce(array_agg(distinct x), '{}') into g from jsonb_array_elements_text(
      case when jsonb_typeof(p -> 'gentleSpots') = 'array' then p -> 'gentleSpots' else '[]'::jsonb end) x;
    if not g <@ array['ears', 'face', 'tail', 'back', 'tummy', 'hips', 'front_paws', 'back_paws']::text[] then
      return jsonb_build_object('ok', false, 'error', 'gentleSpots', 'message', 'Please tap the spots on the picture.');
    end if;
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
  if p ? 'gentleSpots' and not (g @> pet.gentle_spots and g <@ pet.gentle_spots) then
    noticed := noticed || 'gentle spots'::text;
  end if;

  update public.pets set
    nickname     = case when p ? 'nickname' then left(private.site_clean(p ->> 'nickname'), 40) else nickname end,
    gotcha_date  = case when p ? 'gotchaDate' then nullif(p ->> 'gotchaDate', '')::date else gotcha_date end,
    likes        = case when p ? 'likes' then left(private.site_clean(p ->> 'likes'), 160) else likes end,
    relax        = case when p ? 'relax' then left(private.site_clean(p ->> 'relax'), 160) else relax end,
    remember     = case when p ? 'remember' then left(private.site_clean(p ->> 'remember'), 500) else remember end,
    traits       = case when p ? 'traits' then t else traits end,
    gentle_spots = case when p ? 'gentleSpots' then g else gentle_spots end,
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
