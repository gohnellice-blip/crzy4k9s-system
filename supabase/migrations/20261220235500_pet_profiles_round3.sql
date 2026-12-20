-- =====================================================================
-- Pet profiles, round 3 (Ellice's OK on the plan + mock-ups, Dec 20):
-- more banners, "what's going on" for each gentle spot, a grouped
-- personality list, and a family card on My details.
--
-- Plain English:
-- * Banners: 12 to pick from (was 3), each in red, black or purple.
--   Any banner fits any pet: nothing is picked for a pet because it is a
--   cat or a dog. Pets already set up keep their banner, in red. The
--   database accepts 16 colour names; the page decides which it offers.
--   Pink is fine here (Ellice, Dec 20): banner colours are the family's own
--   pick for their own page, not the salon's branding.
-- * A short line for each pet's card, written by the family ("Hi, I'm...").
-- * Each gentle spot can say which side, what the family has noticed
--   (picked from a fixed list, never a diagnosis), since when, and a short
--   note. Spots saved before this keep working, with no details.
-- * Personality words: about 50, in 5 groups, up to 8 per pet (was 4).
--   "Puppy energy" is for dogs and "Kitten energy" for cats.
-- * Family card: each household can pick a banner, a colour, a name for
--   the card and a photo. The photo stays in the family's PRIVATE folder
--   (only that family and staff can see it).
-- * Nothing changes for any visit, price, fee, booking or text.
-- Safe to run twice.
-- =====================================================================

-- 1. Banners and colours.
alter table public.pets drop constraint if exists pets_banner_known;
alter table public.pets add constraint pets_banner_known check (banner in ('spots', 'paws', 'plain', 'beans', 'bones', 'fish',
  'yarn', 'balls', 'hearts', 'stars', 'peekcat', 'peekpup'));
alter table public.pets add column if not exists banner_colour text not null default 'red';
do $$ begin
  alter table public.pets add constraint pets_banner_colour_known check (banner_colour in ('red', 'black', 'purple', 'darkred', 'plum', 'lavender', 'grey', 'navy', 'teal', 'green', 'orange', 'gold', 'brown', 'pink', 'sky', 'mint'));
exception when duplicate_object then null; end $$;
comment on column public.pets.banner_colour is 'Colour of the pet''s profile banner (family''s pick). The page decides which colours it offers.';

-- A short line in the pet's own voice for their card, written by the family.
alter table public.pets add column if not exists bio text;
comment on column public.pets.bio is 'A short line for the pet''s card, written by the family (up to 120 characters).';

-- 2. Details for each gentle mark, in the same order as gentle_marks:
--    [{ "side": "left|right|both|", "why": ["chewing", ...], "since": "new|months|always|", "note": "..." }, ...]
alter table public.pets add column if not exists gentle_notes jsonb not null default '[]'::jsonb;
do $$ begin
  alter table public.pets add constraint pets_gentle_notes_ok check (jsonb_typeof(gentle_notes) = 'array' and jsonb_array_length(gentle_notes) <= 12);
exception when duplicate_object then null; end $$;
comment on column public.pets.gentle_notes is 'What the family noticed at each gentle mark (same order as gentle_marks): side, why (fixed keys), since, note. Observations only, never a diagnosis.';

-- The "what's going on" choices (the words live on the page; these are the keys).
create or replace function private.gentle_why_keys()
returns text[] language sql immutable set search_path = '' as $$
  select array['no_touch', 'sore', 'lump', 'other', 'chewing', 'pulls_away', 'favouring', 'nails_hard', 'scratching',
    'ear_care', 'stiff', 'old_injury', 'eyes_water', 'itchy', 'ticklish']
$$;
revoke all on function private.gentle_why_keys() from public, anon, authenticated;

-- 3. Personality words in groups, up to 8 per pet.
alter table public.pets drop constraint if exists pets_traits_max;
alter table public.pets add constraint pets_traits_max check (cardinality(traits) <= 8);
-- pet_traits stays the full flat list (any word a pet may have).
insert into public.app_settings (key, value) values ('pet_trait_groups', '[
  {"key": "me", "name": "Personality", "hint": "Who they are", "words": ["Brave", "Shy at first", "Velcro pet", "Social butterfly", "Independent", "Couch potato", "Puppy energy", "Kitten energy", "Talker", "Likes to watch", "Gentle soul", "Silly", "Diva"]},
  {"key": "groom", "name": "At grooming time", "hint": "Baths, drying, nails, handling", "words": ["Nervous of dryers", "Loves a towel dry", "Nervous of clippers", "Nervous of nail trims", "Not a fan of baths", "Loves bath time", "Wiggly", "Likes short pauses", "Prefers to stand", "Likes to lie down", "Likes being held", "Sensitive paws", "Sensitive ears", "Face is a no-touch zone"]},
  {"key": "around", "name": "Sounds and company", "hint": "Noise, people, other pets", "words": ["Nervous of loud noises", "Startles easily", "Likes it quiet", "Unsure of new people", "Unsure of other dogs", "Unsure of other cats", "Fine with other pets", "Vocal while waiting", "Calmer when family leaves", "Calmer with family close", "Car rides are hard"]},
  {"key": "treats", "name": "Treats and rewards", "hint": "What motivates them", "words": ["Treat lover", "Picky with treats", "Lickable treats only", "Ask before treats", "Toy motivated", "Praise is enough"]},
  {"key": "comfort", "name": "Comfort and life stage", "hint": "Age, senses, support", "words": ["Senior", "Hard of hearing", "Vision not what it was", "Needs a lift on and off the table", "Gets cold easily", "Likes a soft mat", "Takes things slowly"]}
]'::jsonb)
on conflict (key) do update set value = excluded.value;
insert into public.app_settings (key, value) values ('pet_trait_species', '{"Puppy energy": "dog", "Kitten energy": "cat"}'::jsonb)
on conflict (key) do update set value = excluded.value;
update public.app_settings set value = (
  select jsonb_agg(w order by g.o, x.o) from jsonb_array_elements((select value from public.app_settings where key = 'pet_trait_groups')) with ordinality g(grp, o),
    jsonb_array_elements_text(g.grp -> 'words') with ordinality x(w, o))
 where key = 'pet_traits';

-- 4. Family card (one per household).
alter table public.clients add column if not exists card_banner text not null default 'spots';
alter table public.clients add column if not exists card_colour text not null default 'red';
alter table public.clients add column if not exists card_name text;
alter table public.clients add column if not exists card_photo_path text;
do $$ begin
  alter table public.clients add constraint clients_card_banner_known check (card_banner in ('spots', 'paws', 'plain', 'beans', 'bones', 'fish',
    'yarn', 'balls', 'hearts', 'stars', 'peekcat', 'peekpup'));
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.clients add constraint clients_card_colour_known check (card_colour in ('red', 'black', 'purple', 'darkred', 'plum', 'lavender', 'grey', 'navy', 'teal', 'green', 'orange', 'gold', 'brown', 'pink', 'sky', 'mint'));
exception when duplicate_object then null; end $$;
comment on column public.clients.card_name is 'Name the family picked for their card on My details (blank = their pets'' names).';
comment on column public.clients.card_photo_path is 'Family photo for their card: a file in their own private folder (client_id/family/...).';

-- The family photo is only used when it is a file in that family's own folder.
create or replace function private.family_photo_ok(p_client uuid, p_path text)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_path is not null and p_path like p_client::text || '/family/%' and p_path not like '%..%'
    and exists (select 1 from storage.objects o where o.bucket_id = 'pet-uploads' and o.name = p_path)
$$;
revoke all on function private.family_photo_ok(uuid, text) from public, anon, authenticated;

-- 5. The client's page: as 20261220031500, plus banner colour, gentle notes, trait groups and the family card.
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
    'traitGroups', coalesce((select value from public.app_settings where key = 'pet_trait_groups'), '[]'::jsonb),
    'traitSpecies', coalesce((select value from public.app_settings where key = 'pet_trait_species'), '{}'::jsonb),
    'card', jsonb_build_object('banner', c.card_banner, 'colour', c.card_colour, 'name', coalesce(c.card_name, ''),
      'photo', case when private.family_photo_ok(c.id, c.card_photo_path) then c.card_photo_path end),
    'pets', coalesce((select jsonb_agg(jsonb_build_object(
        'id', p.id, 'name', p.name, 'species', p.species, 'breed', coalesce(p.breed, ''),
        'weight', p.weight_lbs, 'birthDate', p.birth_date, 'ageNote', coalesce(p.age_note, ''),
        'vet', coalesce(h.vet_clinic, ''), 'rabies', coalesce(h.rabies_status, 'unknown'),
        'nickname', coalesce(p.nickname, ''), 'gotchaDate', p.gotcha_date,
        'likes', coalesce(p.likes, ''), 'relax', coalesce(p.relax, ''), 'remember', coalesce(p.remember, ''),
        'traits', to_jsonb(p.traits), 'gentleSpots', to_jsonb(p.gentle_spots), 'gentleMarks', to_jsonb(p.gentle_marks),
        'gentleNotes', p.gentle_notes, 'bio', coalesce(p.bio, ''), 'banner', p.banner, 'bannerColour', p.banner_colour,
        -- The photo path is only handed out when it is still one of the pet's own photos.
        'photo', case when private.pet_photo_ok(c.id, p.id, p.photo_path) then p.photo_path end) order by p.name)
      from public.pets p left join public.pet_health h on h.pet_id = p.id
     where p.client_id = c.id and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat')), '[]'::jsonb));
end;
$$;

-- 6. Save one or more profile parts for one pet (as 20261220031500, plus bio, bannerColour, gentleNotes, 8 words).
-- Only the keys sent are changed; an empty string clears a text. Returns the whole page again.
-- gentleNotes goes with gentleMarks (same order). Marks sent without notes keep no details.
create or replace function public.site_save_pet_profile(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  pet public.pets;
  allowed text[];
  t text[];
  g text[];
  m text[];
  n jsonb := '[]'::jsonb;
  areas constant text[] := array['ears', 'face', 'neck', 'chest', 'back', 'sides', 'tummy', 'hips', 'tail', 'front_legs', 'back_legs', 'front_paws', 'back_paws'];
  banners constant text[] := array['spots', 'paws', 'plain', 'beans', 'bones', 'fish', 'yarn', 'balls', 'hearts', 'stars', 'peekcat', 'peekpup'];
  noticed text[] := '{}';
  ph text;
  i int;
  one jsonb; side text; since text; why text[]; note text;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  select * into pet from public.pets
   where id::text = p ->> 'pet' and client_id = c.id and status = 'active' and merged_into is null;
  if pet.id is null then return jsonb_build_object('ok', false, 'error', 'pet', 'message', 'We couldn''t find that pet on your page.'); end if;

  if p ? 'traits' then
    -- The full list, minus words meant only for the other species.
    select coalesce(array_agg(x), '{}') into allowed
      from jsonb_array_elements_text(coalesce((select value from public.app_settings where key = 'pet_traits'), '[]'::jsonb)) x
     where coalesce((select value ->> x from public.app_settings where key = 'pet_trait_species'), pet.species) = pet.species;
    select coalesce(array_agg(x order by o), '{}') into t from (
      select x, min(o) o from jsonb_array_elements_text(
        case when jsonb_typeof(p -> 'traits') = 'array' then p -> 'traits' else '[]'::jsonb end) with ordinality as e(x, o) group by x) s;
    -- Words no longer on the list may stay if the pet already had them.
    if not t <@ (allowed || pet.traits) then return jsonb_build_object('ok', false, 'error', 'traits', 'message', 'Please pick from the list.'); end if;
    if cardinality(t) > 8 then return jsonb_build_object('ok', false, 'error', 'traits', 'message', 'Pick up to 8.'); end if;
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
    -- One details entry per mark (missing or extra entries are ignored / left blank).
    for i in 0 .. cardinality(m) - 1 loop
      one := case when jsonb_typeof(p -> 'gentleNotes') = 'array' and jsonb_typeof(p -> 'gentleNotes' -> i) = 'object' then p -> 'gentleNotes' -> i else '{}'::jsonb end;
      side := coalesce(one ->> 'side', '');
      since := coalesce(one ->> 'since', '');
      note := coalesce(left(private.site_clean(one ->> 'note'), 120), '');
      select coalesce(array_agg(distinct x), '{}') into why from jsonb_array_elements_text(
        case when jsonb_typeof(one -> 'why') = 'array' then one -> 'why' else '[]'::jsonb end) x;
      if side not in ('', 'left', 'right', 'both') or since not in ('', 'new', 'months', 'always') or not why <@ private.gentle_why_keys() then
        return jsonb_build_object('ok', false, 'error', 'gentleNotes', 'message', 'Please pick from the choices for each spot.');
      end if;
      n := n || jsonb_build_array(jsonb_build_object('side', side, 'why', to_jsonb(why), 'since', since, 'note', note));
    end loop;
  elsif p ? 'gentleSpots' then
    select coalesce(array_agg(distinct x), '{}') into g from jsonb_array_elements_text(
      case when jsonb_typeof(p -> 'gentleSpots') = 'array' then p -> 'gentleSpots' else '[]'::jsonb end) x;
    if not g <@ areas then
      return jsonb_build_object('ok', false, 'error', 'gentleSpots', 'message', 'Please tap the spots on the picture.');
    end if;
    select coalesce(array_agg(private.gentle_anchor(pet.species, s) || '|' || s), '{}') into m from unnest(g) s;
  end if;
  if p ? 'banner' and not coalesce(p ->> 'banner', '') = any (banners) then
    return jsonb_build_object('ok', false, 'error', 'banner', 'message', 'Please pick a banner.');
  end if;
  if p ? 'bannerColour' and coalesce(p ->> 'bannerColour', '') not in ('red', 'black', 'purple', 'darkred', 'plum', 'lavender', 'grey', 'navy', 'teal', 'green', 'orange', 'gold', 'brown', 'pink', 'sky', 'mint') then
    return jsonb_build_object('ok', false, 'error', 'bannerColour', 'message', 'Please pick a colour.');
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
  if (p ? 'gentleMarks' and (m is distinct from pet.gentle_marks or n is distinct from pet.gentle_notes))
     or (p ? 'gentleSpots' and m is distinct from pet.gentle_marks) then
    noticed := noticed || 'gentle spots'::text;
  end if;

  update public.pets set
    nickname      = case when p ? 'nickname' then left(private.site_clean(p ->> 'nickname'), 40) else nickname end,
    gotcha_date   = case when p ? 'gotchaDate' then nullif(p ->> 'gotchaDate', '')::date else gotcha_date end,
    likes         = case when p ? 'likes' then left(private.site_clean(p ->> 'likes'), 160) else likes end,
    bio           = case when p ? 'bio' then left(private.site_clean(p ->> 'bio'), 120) else bio end,
    relax         = case when p ? 'relax' then left(private.site_clean(p ->> 'relax'), 160) else relax end,
    remember      = case when p ? 'remember' then left(private.site_clean(p ->> 'remember'), 500) else remember end,
    traits        = case when p ? 'traits' then t else traits end,
    gentle_spots  = case when p ? 'gentleMarks' or p ? 'gentleSpots' then g else gentle_spots end,
    gentle_marks  = case when p ? 'gentleMarks' or p ? 'gentleSpots' then m else gentle_marks end,
    gentle_notes  = case when p ? 'gentleMarks' or p ? 'gentleSpots' then n else gentle_notes end,
    banner        = case when p ? 'banner' then p ->> 'banner' else banner end,
    banner_colour = case when p ? 'bannerColour' then p ->> 'bannerColour' else banner_colour end,
    photo_path    = case when p ? 'photo' then ph else photo_path end,
    updated_at    = now()
  where id = pet.id;

  if cardinality(noticed) > 0 then
    insert into public.staff_notes (author_id, to_id, body)
    values (null, null, left('Pet profile updated: ' || pet.name || ' (' || btrim(c.first_name || ' ' || coalesce(c.last_name, ''))
      || ') changed ' || array_to_string(noticed, ' and '), 500));
  end if;
  return public.site_profile(p ->> 'code');
end;
$$;

-- 7. Save the family card (only the keys sent change). Returns the whole page again.
create or replace function public.site_save_family_card(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  ph text;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if p ? 'banner' and not coalesce(p ->> 'banner', '') = any (array['spots', 'paws', 'plain', 'beans', 'bones', 'fish', 'yarn', 'balls', 'hearts', 'stars', 'peekcat', 'peekpup']) then
    return jsonb_build_object('ok', false, 'error', 'banner', 'message', 'Please pick a banner.');
  end if;
  if p ? 'colour' and coalesce(p ->> 'colour', '') not in ('red', 'black', 'purple', 'darkred', 'plum', 'lavender', 'grey', 'navy', 'teal', 'green', 'orange', 'gold', 'brown', 'pink', 'sky', 'mint') then
    return jsonb_build_object('ok', false, 'error', 'colour', 'message', 'Please pick a colour.');
  end if;
  if p ? 'photo' then
    ph := nullif(p ->> 'photo', '');
    if ph is not null and not private.family_photo_ok(c.id, ph) then
      return jsonb_build_object('ok', false, 'error', 'photo', 'message', 'Please upload the photo again.');
    end if;
  end if;
  update public.clients set
    card_banner     = case when p ? 'banner' then p ->> 'banner' else card_banner end,
    card_colour     = case when p ? 'colour' then p ->> 'colour' else card_colour end,
    card_name       = case when p ? 'name' then nullif(left(private.site_clean(p ->> 'name'), 40), '') else card_name end,
    card_photo_path = case when p ? 'photo' then ph else card_photo_path end
  where id = c.id;
  return public.site_profile(p ->> 'code');
end;
$$;

revoke all on function public.site_profile(text), public.site_save_pet_profile(jsonb), public.site_save_family_card(jsonb) from public;
grant execute on function public.site_profile(text), public.site_save_pet_profile(jsonb), public.site_save_family_card(jsonb) to anon, authenticated;
