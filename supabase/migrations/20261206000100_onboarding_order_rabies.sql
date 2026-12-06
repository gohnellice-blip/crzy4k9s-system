-- =====================================================================
-- Onboarding order + rabies first (Ellice, Dec 5)
--  * Onboarding is now: welcome pop-up, policies, details (rabies first),
--    then booking preferences. The order lives in the site (app.js); this
--    file gives the site what it needs to stop early when rabies isn't up to date.
--  * A pet marked "not vaccinated" for rabies isn't asked for any more details:
--    we can't book it until it has been assessed.
--  * site_needs now says each pet's rabies status (pet_names[].rabies) and
--    rabies_blocked = every active pet is unvaccinated, so onboarding stops
--    and offers a call instead of asking for anything else.
-- =====================================================================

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
   where p.client_id = c.id and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat')
     and coalesce(h.rabies_status, 'unknown') <> 'not_vaccinated';
  pets := coalesce((select jsonb_agg(e) from jsonb_array_elements(pets) e where jsonb_array_length(e -> 'missing') > 0), '[]'::jsonb);
  signed := exists (select 1 from public.agreements a where a.client_id = c.id
                     and a.policy_version = private.current_policy_version()
                     and a.policies @> private.required_policies());
  return jsonb_build_object('ok', true,
    'client_missing', to_jsonb(client_missing), 'pets', pets,
    'policies_needed', not signed, 'policy_version', private.current_policy_version(),
    'name', btrim(c.first_name || ' ' || coalesce(c.last_name, '')),
    -- What we already have, so the form can show it to fix rather than retype.
    'have', jsonb_build_object('phone', coalesce(c.phone, ''), 'email', coalesce(c.email, ''), 'address', coalesce(c.address, '')),
    -- Onboarding: the welcome tour, then booking preferences.
    'welcome_needed', c.welcomed_at is null,
    'prefs_needed', not exists (select 1 from public.client_preferences cp where cp.client_id = c.id),
    'prefs', (select to_jsonb(cp) - 'client_id' from public.client_preferences cp where cp.client_id = c.id),
    'pet_names', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'species', p.species,
                                                               'rabies', coalesce(h.rabies_status, 'unknown')) order by p.name), '[]'::jsonb)
                    from public.pets p left join public.pet_health h on h.pet_id = p.id
                   where p.client_id = c.id and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat')),
    -- Every pet is unvaccinated for rabies (and none has a vet's note): we can't go on, so onboarding stops and offers a call.
    'rabies_blocked', exists (select 1 from public.pets p where p.client_id = c.id and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat'))
                      and not exists (select 1 from public.pets p left join public.pet_health h on h.pet_id = p.id
                                       where p.client_id = c.id and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat')
                                         and coalesce(h.rabies_status, 'unknown') <> 'not_vaccinated'));
end;
$$;

