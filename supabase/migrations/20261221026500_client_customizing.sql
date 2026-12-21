-- =====================================================================
-- Client customizing (Ellice, Dec 21: her picks 1, 4, 5 and 6 from the ideas list).
--
-- Plain English:
-- * Finishing touches, per pet: the family can say bandana yes or no, and
--   regular spritz or scent free. Both are already part of every full visit;
--   this only saves the family's choice so staff see it at the visit.
-- * "How we like the cut", per pet: one of the pet's own photos plus a short
--   note, shown to staff at the visit.
-- * What we call you: the name the client site greets them with ("Hi ___!"),
--   and staff see "Goes by ___". Texts do NOT use it yet (that waits for go-live).
-- * Saved pickup people: up to 4 regulars (name + mobile) the family can pick
--   when someone else is picking up, instead of typing them each visit.
-- * Staff get a quiet note when finishing touches or the cut change (like
--   "Please remember"). Nothing changes for any visit, price, fee, booking or text.
-- Safe to run twice.
-- =====================================================================

alter table public.pets add column if not exists finish_bandana text;
alter table public.pets add column if not exists finish_scent text;
alter table public.pets add column if not exists cut_photo_path text;
alter table public.pets add column if not exists cut_note text;
alter table public.pets drop constraint if exists pets_finish_bandana_known;
alter table public.pets add constraint pets_finish_bandana_known check (finish_bandana in ('yes', 'no'));
alter table public.pets drop constraint if exists pets_finish_scent_known;
alter table public.pets add constraint pets_finish_scent_known check (finish_scent in ('regular', 'free'));
alter table public.pets drop constraint if exists pets_cut_note_short;
alter table public.pets add constraint pets_cut_note_short check (char_length(cut_note) <= 160);

alter table public.clients add column if not exists call_me text;
alter table public.clients add column if not exists pickup_people jsonb not null default '[]'::jsonb;
alter table public.clients drop constraint if exists clients_call_me_short;
alter table public.clients add constraint clients_call_me_short check (char_length(call_me) <= 40);
alter table public.clients drop constraint if exists clients_pickup_people_list;
alter table public.clients add constraint clients_pickup_people_list check (jsonb_typeof(pickup_people) = 'array' and jsonb_array_length(pickup_people) <= 4);

-- The client's page (as 20261220235500, plus callMe, pickupPeople and each pet's bandana, scent, cut photo and note).
create or replace function public.site_profile(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  return jsonb_build_object('ok', true,
    'name', btrim(c.first_name || ' ' || coalesce(c.last_name, '')),
    'phone', coalesce(c.phone, ''), 'email', coalesce(c.email, ''), 'address', coalesce(c.address, ''),
    'emergency', coalesce(c.alternate_contact, ''),
    'callMe', coalesce(c.call_me, ''), 'pickupPeople', coalesce(c.pickup_people, '[]'::jsonb),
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
        'bandana', coalesce(p.finish_bandana, ''), 'scent', coalesce(p.finish_scent, ''), 'cutNote', coalesce(p.cut_note, ''),
        'cutPhoto', case when private.pet_photo_ok(c.id, p.id, p.cut_photo_path) then p.cut_photo_path end,
        -- The photo path is only handed out when it is still one of the pet's own photos.
        'photo', case when private.pet_photo_ok(c.id, p.id, p.photo_path) then p.photo_path end) order by p.name)
      from public.pets p left join public.pet_health h on h.pet_id = p.id
     where p.client_id = c.id and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat')), '[]'::jsonb));
end;
$$;
revoke all on function public.site_profile(text), public.site_save_pet_profile(jsonb), public.site_save_family_card(jsonb) from public;
grant execute on function public.site_profile(text), public.site_save_pet_profile(jsonb), public.site_save_family_card(jsonb) to anon, authenticated;


-- Finishing touches + "How we like the cut" for one pet. Only the keys sent change; '' clears.
-- Keys: bandana ('', 'yes', 'no'), scent ('', 'regular', 'free'), cutPhoto (one of the pet's own photos, or ''), cutNote (160).
create or replace function public.site_save_pet_finish(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  pet public.pets;
  b text := nullif(coalesce(p ->> 'bandana', ''), '');
  s text := nullif(coalesce(p ->> 'scent', ''), '');
  ph text := nullif(coalesce(p ->> 'cutPhoto', ''), '');
  nt text := nullif(left(private.site_clean(p ->> 'cutNote'), 160), '');
  noticed text[] := '{}';
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  select * into pet from public.pets
   where id::text = p ->> 'pet' and client_id = c.id and status = 'active' and merged_into is null;
  if pet.id is null then return jsonb_build_object('ok', false, 'error', 'pet', 'message', 'We couldn''t find that pet on your page.'); end if;
  if p ? 'bandana' and b is not null and b not in ('yes', 'no') then
    return jsonb_build_object('ok', false, 'error', 'bandana', 'message', 'Please pick from the choices.');
  end if;
  if p ? 'scent' and s is not null and s not in ('regular', 'free') then
    return jsonb_build_object('ok', false, 'error', 'scent', 'message', 'Please pick from the choices.');
  end if;
  if p ? 'cutPhoto' and ph is not null and not private.pet_photo_ok(c.id, pet.id, ph) then
    return jsonb_build_object('ok', false, 'error', 'cutPhoto', 'message', 'Please pick one of ' || pet.name || '''s photos.');
  end if;
  if (p ? 'bandana' and b is distinct from pet.finish_bandana) or (p ? 'scent' and s is distinct from pet.finish_scent) then
    noticed := noticed || 'finishing touches'::text;
  end if;
  if (p ? 'cutPhoto' and ph is distinct from pet.cut_photo_path) or (p ? 'cutNote' and nt is distinct from pet.cut_note) then
    noticed := noticed || 'how we like the cut'::text;
  end if;
  update public.pets set
    finish_bandana = case when p ? 'bandana' then b else finish_bandana end,
    finish_scent   = case when p ? 'scent' then s else finish_scent end,
    cut_photo_path = case when p ? 'cutPhoto' then ph else cut_photo_path end,
    cut_note       = case when p ? 'cutNote' then nt else cut_note end,
    updated_at     = now()
  where id = pet.id;
  if cardinality(noticed) > 0 then
    insert into public.staff_notes (author_id, to_id, body)
    values (null, null, left('Pet profile updated: ' || pet.name || ' (' || btrim(c.first_name || ' ' || coalesce(c.last_name, ''))
      || ') changed ' || array_to_string(noticed, ' and '), 500));
  end if;
  return public.site_profile(p ->> 'code');
end;
$$;

-- What we call you ('' = use the first name on file). Returns the whole page again.
create or replace function public.site_save_call_me(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p ->> 'code');
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  update public.clients set call_me = nullif(left(private.site_clean(p ->> 'callMe'), 40), '') where id = c.id;
  return public.site_profile(p ->> 'code');
end;
$$;

-- Saved pickup people: the whole list each time, up to 4, each { name (60), phone (a real mobile number) }.
create or replace function public.site_save_pickup_people(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  one jsonb;
  out jsonb := '[]'::jsonb;
  nm text; ph text;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if jsonb_typeof(p -> 'people') is distinct from 'array' then
    return jsonb_build_object('ok', false, 'error', 'people', 'message', 'Please try again.');
  end if;
  if jsonb_array_length(p -> 'people') > 4 then
    return jsonb_build_object('ok', false, 'error', 'people', 'message', 'Up to 4 people, please.');
  end if;
  for one in select x from jsonb_array_elements(p -> 'people') x loop
    nm := nullif(left(private.site_clean(one ->> 'name'), 60), '');
    ph := nullif(btrim(coalesce(one ->> 'phone', '')), '');
    if nm is null then return jsonb_build_object('ok', false, 'error', 'name', 'message', 'Please add each person''s name.'); end if;
    if private.e164(ph) is null then return jsonb_build_object('ok', false, 'error', 'phone', 'message', 'Please check ' || nm || '''s mobile number (10 digits).'); end if;
    out := out || jsonb_build_array(jsonb_build_object('name', nm, 'phone', ph));
  end loop;
  update public.clients set pickup_people = out where id = c.id;
  return public.site_profile(p ->> 'code');
end;
$$;

revoke all on function public.site_save_pet_finish(jsonb), public.site_save_call_me(jsonb), public.site_save_pickup_people(jsonb) from public;
grant execute on function public.site_save_pet_finish(jsonb), public.site_save_call_me(jsonb), public.site_save_pickup_people(jsonb) to anon, authenticated;
