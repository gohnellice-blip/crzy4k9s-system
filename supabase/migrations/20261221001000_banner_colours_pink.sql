-- =====================================================================
-- More banner colours for a family's own cards (Ellice, Dec 20: "yes add
-- colors even pink. ONLY for clients personalized view").
--
-- Plain English:
-- * Families can also pick pink, sky blue and mint for their pet cards and
--   family card. Only their own page uses these colours; salon screens,
--   staff screens and print keep the brand colours.
-- * Same save functions as 20261220235500, with the three new colours.
-- * Nothing changes for any visit, price, fee, booking or text.
-- Safe to run twice.
-- =====================================================================

alter table public.pets drop constraint if exists pets_banner_colour_known;
alter table public.pets add constraint pets_banner_colour_known check (banner_colour in ('red', 'black', 'purple', 'darkred', 'plum', 'lavender', 'grey', 'navy', 'teal', 'green', 'orange', 'gold', 'brown', 'pink', 'sky', 'mint'));
alter table public.clients drop constraint if exists clients_card_colour_known;
alter table public.clients add constraint clients_card_colour_known check (card_colour in ('red', 'black', 'purple', 'darkred', 'plum', 'lavender', 'grey', 'navy', 'teal', 'green', 'orange', 'gold', 'brown', 'pink', 'sky', 'mint'));

-- Save one or more profile parts for one pet (as 20261220235500, plus pink, sky and mint).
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

-- Save the family card (as 20261220235500, plus pink, sky and mint) (only the keys sent change). Returns the whole page again.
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

revoke all on function public.site_save_pet_profile(jsonb), public.site_save_family_card(jsonb) from public;
grant execute on function public.site_save_pet_profile(jsonb), public.site_save_family_card(jsonb) to anon, authenticated;
