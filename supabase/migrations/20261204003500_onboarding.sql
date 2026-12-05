-- =====================================================================
-- Client onboarding: welcome tour + booking preferences (Ellice, Dec 4)
--
-- Plain English:
--   * Every client's personal link now walks them through: a short welcome
--     (what's new and how the site works), any missing details, the
--     policies, and then their booking preferences.
--   * Preferences: which days work (and mornings / midday / after 2 on
--     each), how often (every 2, 3, 4 or 6 weeks, or "help me choose"),
--     same groomer, open to an earlier spot if one opens up, and for cats,
--     whether they alternate a nail visit with a full groom. Plus notes.
--   * These feed the 2027 schedule: each pet gets a "home slot" that fits.
--   * Staff: an Onboarding list shows who has done what, with each
--     client's personal link to copy. Nothing is sent to clients from here.
-- =====================================================================

alter table public.clients add column if not exists welcomed_at timestamptz;

create table if not exists public.client_preferences (
  client_id    uuid primary key references public.clients (id) on delete cascade,
  days         jsonb not null default '[]'::jsonb,   -- [{"day": "tue", "when": ["morning", "after2"]}, ...]
  how_often    text check (how_often in ('2', '3', '4', '6', 'help')),
  same_groomer boolean not null default true,
  earlier_ok   boolean not null default false,
  alternate    jsonb not null default '[]'::jsonb,   -- pet ids that alternate nails / full groom
  notes        text check (notes is null or length(notes) <= 1000),
  updated_at   timestamptz not null default now()
);
alter table public.client_preferences enable row level security;
drop policy if exists "staff: full access" on public.client_preferences;
create policy "staff: full access" on public.client_preferences for all to authenticated
  using ((select private.is_staff())) with check ((select private.is_staff()));
grant select, insert, update, delete on public.client_preferences to authenticated;
revoke all on public.client_preferences from anon;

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
    'have', jsonb_build_object('phone', coalesce(c.phone, ''), 'email', coalesce(c.email, ''), 'address', coalesce(c.address, '')),
    -- Onboarding: the welcome tour, then booking preferences.
    'welcome_needed', c.welcomed_at is null,
    'prefs_needed', not exists (select 1 from public.client_preferences cp where cp.client_id = c.id),
    'prefs', (select to_jsonb(cp) - 'client_id' from public.client_preferences cp where cp.client_id = c.id),
    'pet_names', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'species', p.species) order by p.name), '[]'::jsonb)
                    from public.pets p where p.client_id = c.id and p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat')));
end;
$$;

-- The client's link: welcome seen, or preferences saved.
create or replace function public.site_onboard(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p ->> 'code'); d jsonb; days jsonb := '[]'::jsonb; alt jsonb := '[]'::jsonb;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if (p ->> 'kind') = 'welcome' then
    update public.clients set welcomed_at = coalesce(welcomed_at, now()) where id = c.id;
  elsif (p ->> 'kind') = 'prefs' then
    -- Keep only what we expect: real weekdays, real time windows, this client's own pets.
    for d in select * from jsonb_array_elements(coalesce(p -> 'days', '[]'::jsonb)) loop
      if (d ->> 'day') in ('mon', 'tue', 'wed', 'thu', 'fri', 'sat') then
        days := days || jsonb_build_array(jsonb_build_object('day', d ->> 'day',
          'when', coalesce((select jsonb_agg(w) from jsonb_array_elements_text(coalesce(d -> 'when', '[]'::jsonb)) w
                             where w in ('morning', 'midday', 'after2')), '[]'::jsonb)));
      end if;
    end loop;
    if jsonb_array_length(days) = 0 then return jsonb_build_object('ok', false, 'error', 'days'); end if;
    if coalesce(p ->> 'howOften', '') not in ('2', '3', '4', '6', 'help') then return jsonb_build_object('ok', false, 'error', 'often'); end if;
    select coalesce(jsonb_agg(x), '[]'::jsonb) into alt
      from jsonb_array_elements_text(coalesce(p -> 'alternate', '[]'::jsonb)) x
     where exists (select 1 from public.pets pt where pt.id::text = x and pt.client_id = c.id);
    insert into public.client_preferences (client_id, days, how_often, same_groomer, earlier_ok, alternate, notes, updated_at)
    values (c.id, days, p ->> 'howOften', coalesce((p ->> 'sameGroomer')::boolean, true), coalesce((p ->> 'earlierOk')::boolean, false),
            alt, nullif(left(btrim(coalesce(p ->> 'notes', '')), 1000), ''), now())
    on conflict (client_id) do update set days = excluded.days, how_often = excluded.how_often, same_groomer = excluded.same_groomer,
      earlier_ok = excluded.earlier_ok, alternate = excluded.alternate, notes = excluded.notes, updated_at = now();
  else
    return jsonb_build_object('ok', false, 'error', 'kind');
  end if;
  return public.site_needs(p ->> 'code') || jsonb_build_object('saved', true);
end;
$$;
revoke all on function public.site_onboard(jsonb) from public;
grant execute on function public.site_onboard(jsonb) to anon, authenticated;

-- Staff: who has done what (clients seen in the last 12 months or booked ahead).
create or replace function public.staff_onboarding()
returns table (client_id uuid, name text, phone text, link_code text, next_visit timestamptz, last_visit timestamptz,
               welcomed boolean, details_ok boolean, policies_ok boolean, prefs_ok boolean, prefs jsonb)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return query
  with active as (
    select c.* from public.clients c
     where c.status = 'active' and c.merged_into is null
       and (c.is_test   -- TEST clients always listed, so you can try the onboarding yourself
            or exists (select 1 from public.appointments a where a.client_id = c.id
                        and ((a.status = 'booked' and a.starts_at > now()) or (a.status = 'done' and a.starts_at > now() - interval '12 months'))))
  ), n as (select a.*, public.site_needs(a.link_code) as needs from active a)
  select n.id, btrim(n.first_name || ' ' || coalesce(n.last_name, '')), n.phone, n.link_code,
         (select min(a.starts_at) from public.appointments a where a.client_id = n.id and a.status = 'booked' and a.starts_at > now()),
         (select max(a.starts_at) from public.appointments a where a.client_id = n.id and a.status = 'done'),
         n.welcomed_at is not null,
         jsonb_array_length(n.needs -> 'client_missing') = 0 and jsonb_array_length(n.needs -> 'pets') = 0,
         not (n.needs ->> 'policies_needed')::boolean,
         exists (select 1 from public.client_preferences cp where cp.client_id = n.id),
         (select to_jsonb(cp) - 'client_id' from public.client_preferences cp where cp.client_id = n.id)
    from n order by 2;
end;
$$;
revoke all on function public.staff_onboarding() from public, anon;
grant execute on function public.staff_onboarding() to authenticated;
