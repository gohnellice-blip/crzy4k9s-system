-- =====================================================================
-- Client check-in: required details and policies before anything else
--
-- Plain English: when a client opens their personal link, two things must
-- be done before they see their appointments or can make requests:
--   1. "We seem to be missing some details!": any missing weight, age or vet
--      for each of their pets, plus their email and an emergency contact.
--   2. Our policies: every client, new or long-time, reads and agrees to the
--      current policies. Changing app_settings.policy_version later asks
--      everyone to agree again.
-- Only the client's own link can do this (the same 10-character link code).
-- =====================================================================

insert into public.app_settings (key, value) values ('policy_version', to_jsonb('Policies v1 - 2026-11-29'::text))
on conflict (key) do nothing;

create or replace function private.current_policy_version()
returns text language sql stable security definer set search_path = '' as
$$ select coalesce((select value #>> '{}' from public.app_settings where key = 'policy_version'), 'Policies v1 - 2026-11-29') $$;

create or replace function private.required_policies()
returns text[] language sql immutable as
$$ select array['Cancellation', 'Late arrival', 'Grooming and handling', 'Disclosure of concerns', 'Emergency veterinary care'] $$;

create or replace function private.client_by_code(p_code text)
returns public.clients language plpgsql stable security definer set search_path = '' as $$
declare
  code text := upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'));
  c public.clients;
begin
  if length(code) <> 10 then return null; end if;
  select * into c from public.clients where link_code = code and status = 'active' and merged_into is null;
  return c;
end;
$$;

-- What's still needed for this client (read only).
create or replace function public.site_needs(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p_code);
  pets jsonb;
  client_missing text[] := '{}';
  signed boolean;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if coalesce(btrim(c.email), '') !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then client_missing := array_append(client_missing, 'email'); end if;
  if coalesce(btrim(c.alternate_contact), '') = '' then client_missing := array_append(client_missing, 'emergency_contact'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'species', p.species,
           'missing', to_jsonb(array_remove(array[
              case when p.weight_lbs is null then 'weight' end,
              case when p.birth_date is null and coalesce(btrim(p.age_note), '') = '' then 'age' end,
              case when coalesce(btrim(h.vet_clinic), '') = '' then 'vet' end], null))) order by p.name), '[]'::jsonb)
    into pets
    from public.pets p left join public.pet_health h on h.pet_id = p.id
   where p.client_id = c.id and p.status = 'active' and p.merged_into is null;
  pets := coalesce((select jsonb_agg(e) from jsonb_array_elements(pets) e where jsonb_array_length(e -> 'missing') > 0), '[]'::jsonb);
  signed := exists (select 1 from public.agreements a where a.client_id = c.id
                     and a.policy_version = private.current_policy_version()
                     and a.policies @> private.required_policies());
  return jsonb_build_object('ok', true,
    'client_missing', to_jsonb(client_missing), 'pets', pets,
    'policies_needed', not signed, 'policy_version', private.current_policy_version(),
    'name', btrim(c.first_name || ' ' || coalesce(c.last_name, '')));
end;
$$;

-- Saves the missing details, or the signed policies.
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
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;

  if p ->> 'kind' = 'profile' then
    if private.site_clean(p ->> 'email') is not null then
      if private.site_clean(p ->> 'email') !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
        return jsonb_build_object('ok', false, 'error', 'email');
      end if;
      update public.clients set email = lower(left(private.site_clean(p ->> 'email'), 200)) where id = c.id;
    end if;
    if private.site_clean(p ->> 'emergencyContact') is not null then
      update public.clients set alternate_contact = left(private.site_clean(p ->> 'emergencyContact'), 200) where id = c.id;
    end if;
    for pet in select * from jsonb_array_elements(coalesce(p -> 'pets', '[]'::jsonb)) loop
      begin pid := (pet ->> 'id')::uuid; exception when others then continue; end;
      if not exists (select 1 from public.pets where id = pid and client_id = c.id and status = 'active') then continue; end if;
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

revoke all on function private.current_policy_version(), private.required_policies(), private.client_by_code(text) from public;
revoke all on function public.site_needs(text), public.site_checkin(jsonb) from public;
grant execute on function public.site_needs(text), public.site_checkin(jsonb) to anon, authenticated;
