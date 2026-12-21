-- =====================================================================
-- Simpler policies: Senior pets and Matted pets only when they apply (Ellice approved the plan and wording, Dec 21)
-- Her ask: the policies read like a wall of rules and fees. Matting and senior should only come up when they
-- apply to that pet, or when staff ask the family to fill them out.
--  * Everyone still agrees to the same policies, minus Senior pets and Matted pets. The wording of every policy
--    is unchanged, so the version stays "Policies v3.8" and nobody has to agree twice.
--  * Senior pets: asked once per pet when it is a senior (dogs 8 and up, cats 11 and up), from its birth date,
--    or the age the family gave. A cat in the 8 to 13 band counts unless the family said it is under 11.
--  * Matted pets: asked when staff tap "Ask for matting OK" (pet_policy_requests), or ticked on the new-client
--    form when it applies there.
--  * Each OK is an agreements row like every other signature (name, version, policies, time), plus pet_id.
--    Rows without pet_id are the family's main agreement and cover all their pets.
--  * Nothing here blocks booking or check-in; staff see a chip and decide.
-- Safe to run twice.
-- =====================================================================

-- 1. Everyone's list: the 7 that every family agrees to.
create or replace function private.required_policies()
returns text[] language sql immutable set search_path = '' as
$$ select array['Pricing', 'Cancellation', 'Late arrival', 'Grooming and handling', 'Disclosure of concerns',
                'Emergency veterinary care', 'Veterinary contact'] $$;
revoke all on function private.required_policies() from public;

-- The two that are asked only when they apply.
create or replace function private.pet_policies()
returns text[] language sql immutable set search_path = '' as
$$ select array['Matted pets', 'Senior pets'] $$;
revoke all on function private.pet_policies() from public;

-- 2. A signature can be for one pet.
alter table public.agreements add column if not exists pet_id uuid references public.pets (id) on delete cascade;
create index if not exists agreements_pet_id_idx on public.agreements (pet_id) where pet_id is not null;

-- 3. Staff asks ("Ask for matting OK"). Open until the family agrees, or staff take the ask back.
create table if not exists public.pet_policy_requests (
  id          uuid primary key default gen_random_uuid(),
  pet_id      uuid not null references public.pets (id) on delete cascade,
  policy      text not null check (policy in ('Matted pets', 'Senior pets')),
  asked_by    uuid references public.staff (id) on delete set null,
  asked_at    timestamptz not null default now(),
  done_at     timestamptz,
  done_how    text check (done_how in ('agreed', 'withdrawn'))
);
create unique index if not exists pet_policy_requests_open_idx on public.pet_policy_requests (pet_id, policy) where done_at is null;
alter table public.pet_policy_requests enable row level security;
revoke all on table public.pet_policy_requests from anon;
drop policy if exists "staff: full access" on public.pet_policy_requests;
create policy "staff: full access" on public.pet_policy_requests for all to authenticated
  using ((select private.is_staff())) with check ((select private.is_staff()));

-- 4. Is this pet a senior? Dogs 8 and up, cats 11 and up. No age at all: no.
create or replace function private.pet_is_senior(p_pet uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare pet public.pets; yrs numeric; note text; at_least integer;
begin
  select * into pet from public.pets where id = p_pet;
  if pet.id is null or pet.species not in ('dog', 'cat') then return false; end if;
  at_least := case when pet.species = 'cat' then 11 else 8 end;
  if pet.birth_date is not null then
    return pet.birth_date <= (current_date - make_interval(years => at_least))::date;
  end if;
  note := lower(coalesce(pet.age_note, ''));
  if note = '' then return false; end if;
  if note ~ 'under 11' then return false; end if;          -- a cat in the 8 to 13 band, family said under 11
  if note ~ '11 or older' or note ~ 'over 13' then return true; end if;
  if note ~ '8 *- *13' then return true; end if;            -- 8 to 13: a senior dog; a cat counts unless they said under 11
  if note ~ 'month' then return false; end if;
  begin yrs := substring(note from '([0-9]+(?:\.[0-9]+)?) *(?:years?|yrs?)')::numeric;
  exception when others then yrs := null; end;
  return coalesce(yrs >= at_least, false);
end;
$$;
revoke all on function private.pet_is_senior(uuid) from public;

-- Has this family agreed to this policy for this pet, at the current version?
create or replace function private.pet_policy_on_file(p_pet uuid, p_policy text)
returns timestamptz language sql stable security definer set search_path = '' as $$
  select max(a.signed_at) from public.agreements a join public.pets p on p.id = p_pet
   where a.client_id = p.client_id and (a.pet_id is null or a.pet_id = p_pet)
     and a.policy_version = private.current_policy_version() and p_policy = any (a.policies)
$$;
revoke all on function private.pet_policy_on_file(uuid, text) from public;

-- What a family still needs to OK: one row per pet and policy.
create or replace function private.pet_policy_needs(p_client uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('pet', x.id, 'name', x.name, 'species', x.species, 'policy', x.policy,
                                               'why', x.why) order by x.name, x.policy), '[]'::jsonb)
    from (
      select p.id, p.name, p.species, 'Senior pets' as policy, 'senior' as why
        from public.pets p
       where p.client_id = p_client and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat')
         and private.pet_is_senior(p.id) and private.pet_policy_on_file(p.id, 'Senior pets') is null
      union
      select p.id, p.name, p.species, r.policy, 'asked'
        from public.pet_policy_requests r join public.pets p on p.id = r.pet_id
       where p.client_id = p_client and p.status = 'active' and p.merged_into is null and r.done_at is null
    ) x
$$;
revoke all on function private.pet_policy_needs(uuid) from public;

-- 5. Client site: what to ask, and saving their OK.
create or replace function public.site_pet_policies(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  return jsonb_build_object('ok', true, 'needs', private.pet_policy_needs(c.id),
    'name', btrim(c.first_name || ' ' || coalesce(c.last_name, '')), 'policy_version', private.current_policy_version());
end;
$$;

create or replace function private.record_pet_policy(p_client uuid, p_pet uuid, p_policy text, p_signed_as text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare new_id uuid;
begin
  insert into public.agreements (client_id, pet_id, policy_version, policies, signed_as, privacy_consent)
  values (p_client, p_pet, private.current_policy_version(), array[p_policy], left(p_signed_as, 200),
          -- Privacy consent lives on the family's main agreement; this row is one policy for one pet.
          exists (select 1 from public.agreements a where a.client_id = p_client and a.privacy_consent))
  returning id into new_id;
  update public.pet_policy_requests set done_at = now(), done_how = 'agreed'
   where pet_id = p_pet and policy = p_policy and done_at is null;
  return new_id;
end;
$$;
revoke all on function private.record_pet_policy(uuid, uuid, text, text) from public;

create or replace function public.site_agree_pet_policy(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p ->> 'code'); pid uuid; pol text := p ->> 'policy';
        who text := private.site_clean(p ->> 'signedAs');
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  begin pid := (p ->> 'pet')::uuid; exception when others then return jsonb_build_object('ok', false, 'error', 'pet'); end;
  if not exists (select 1 from public.pets where id = pid and client_id = c.id and status = 'active') then
    return jsonb_build_object('ok', false, 'error', 'pet'); end if;
  if pol is null or not pol = any (private.pet_policies()) then return jsonb_build_object('ok', false, 'error', 'policy'); end if;
  if coalesce((p ->> 'agree')::boolean, false) is not true then return jsonb_build_object('ok', false, 'error', 'agree'); end if;
  perform private.record_pet_policy(c.id, pid, pol, coalesce(who, btrim(c.first_name || ' ' || coalesce(c.last_name, ''))));
  return jsonb_build_object('ok', true, 'needs', private.pet_policy_needs(c.id));
end;
$$;

-- 6. Staff: status for a pet, flags for a day, ask, take back, and an OK ticked by the family on the salon tablet.
create or replace function public.staff_pet_policies(p_pet uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare pet public.pets; main public.agreements; ask public.pet_policy_requests; out jsonb := '[]'::jsonb; pol text;
        last_ok public.agreements;
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  select * into pet from public.pets where id = p_pet;
  if pet.id is null then return null; end if;
  select * into main from public.agreements a where a.client_id = pet.client_id and a.pet_id is null
     and a.policy_version = private.current_policy_version() and a.policies @> private.required_policies()
   order by a.signed_at desc limit 1;
  foreach pol in array private.pet_policies() loop
    select * into ask from public.pet_policy_requests r where r.pet_id = p_pet and r.policy = pol and r.done_at is null;
    select * into last_ok from public.agreements a where a.client_id = pet.client_id and (a.pet_id is null or a.pet_id = p_pet)
       and a.policy_version = private.current_policy_version() and pol = any (a.policies)
     order by a.signed_at desc limit 1;
    out := out || jsonb_build_object('policy', pol,
      'state', case when ask.id is not null then 'waiting'
                    when last_ok.id is not null then 'on_file'
                    when pol = 'Senior pets' and private.pet_is_senior(p_pet) then 'needed'
                    else 'not_needed' end,
      'asked_at', ask.asked_at, 'asked_by', (select s.display_name from public.staff s where s.id = ask.asked_by),
      'signed_at', last_ok.signed_at, 'signed_as', last_ok.signed_as);
  end loop;
  return jsonb_build_object('pet', p_pet, 'species', pet.species, 'senior', private.pet_is_senior(p_pet),
    'birth_date', pet.birth_date, 'age_note', pet.age_note,
    'main', case when main.id is null then null else jsonb_build_object('version', main.policy_version,
              'signed_at', main.signed_at, 'signed_as', main.signed_as) end,
    'client_name', (select btrim(c.first_name || ' ' || coalesce(c.last_name, '')) from public.clients c where c.id = pet.client_id),
    'policies', out);
end;
$$;

-- For the Day list: which of these pets still need an OK (waiting on an ask, or a senior with none on file).
create or replace function public.staff_pet_policy_flags(p_pets uuid[])
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('pet', x.pet, 'policy', x.policy)) from (
      select r.pet_id as pet, r.policy from public.pet_policy_requests r
       where r.pet_id = any (coalesce(p_pets, '{}')) and r.done_at is null
      union
      select p.id, 'Senior pets' from public.pets p
       where p.id = any (coalesce(p_pets, '{}')) and private.pet_is_senior(p.id) and private.pet_policy_on_file(p.id, 'Senior pets') is null
    ) x), '[]'::jsonb);
end;
$$;

create or replace function public.staff_ask_pet_policy(p_pet uuid, p_policy text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  if p_policy is null or not p_policy = any (private.pet_policies()) then raise exception 'Unknown policy.'; end if;
  if not exists (select 1 from public.pets where id = p_pet) then raise exception 'Pet not found.'; end if;
  insert into public.pet_policy_requests (pet_id, policy, asked_by)
  values (p_pet, p_policy, (select s.id from public.staff s where s.id = auth.uid()))
  on conflict (pet_id, policy) where done_at is null do nothing;
  return public.staff_pet_policies(p_pet);
end;
$$;

create or replace function public.staff_withdraw_pet_policy(p_pet uuid, p_policy text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  update public.pet_policy_requests set done_at = now(), done_how = 'withdrawn'
   where pet_id = p_pet and policy = p_policy and done_at is null;
  return public.staff_pet_policies(p_pet);
end;
$$;

-- The family ticks it on the salon tablet. Staff can't tick it for them: the box and their name are on screen.
create or replace function public.staff_record_pet_policy(p_pet uuid, p_policy text, p_signed_as text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pet public.pets; who text := nullif(btrim(coalesce(p_signed_as, '')), '');
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  if p_policy is null or not p_policy = any (private.pet_policies()) then raise exception 'Unknown policy.'; end if;
  select * into pet from public.pets where id = p_pet;
  if pet.id is null then raise exception 'Pet not found.'; end if;
  if who is null then raise exception 'The family member''s name is needed.'; end if;
  perform private.record_pet_policy(pet.client_id, p_pet, p_policy, who || ' (in salon)');
  return public.staff_pet_policies(p_pet);
end;
$$;

revoke all on function public.site_pet_policies(text), public.site_agree_pet_policy(jsonb),
  public.staff_pet_policies(uuid), public.staff_pet_policy_flags(uuid[]), public.staff_ask_pet_policy(uuid, text),
  public.staff_withdraw_pet_policy(uuid, text), public.staff_record_pet_policy(uuid, text, text) from public, anon;
grant execute on function public.site_pet_policies(text), public.site_agree_pet_policy(jsonb) to anon, authenticated;
grant execute on function public.staff_pet_policies(uuid), public.staff_pet_policy_flags(uuid[]), public.staff_ask_pet_policy(uuid, text),
  public.staff_withdraw_pet_policy(uuid, text), public.staff_record_pet_policy(uuid, text, text) to authenticated;
