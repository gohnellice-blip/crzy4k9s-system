-- =====================================================================
-- Merging duplicate clients and pets
--
-- Plain English:
--   * A duplicate is never deleted: it's archived and points to the record
--     it was merged into ("merged_into"), so history stays traceable.
--   * Merging moves everything (pets, appointments, payments, fees,
--     paperwork, requests, messages, notes, health info, report cards)
--     onto the record that's kept, and fills in anything the kept record
--     was missing (phone, email, address, breed, weight...).
--   * Anything that later arrives for a merged record (for example a fresh
--     DaySmart load) is automatically redirected to the kept record, so
--     duplicates can't come back.
-- Safe to run more than once.
-- =====================================================================

alter table public.clients add column if not exists merged_into uuid references public.clients (id) on delete set null;
alter table public.pets    add column if not exists merged_into uuid references public.pets (id) on delete set null;

-- Follows the chain (a merged into b merged into c -> c).
create or replace function private.final_client(p uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  with recursive chain(id, nxt, depth) as (
    select c.id, c.merged_into, 0 from public.clients c where c.id = p
    union all
    select c.id, c.merged_into, chain.depth + 1 from public.clients c join chain on c.id = chain.nxt where chain.depth < 10)
  select coalesce((select id from chain where nxt is null order by depth desc limit 1), p)
$$;

create or replace function private.final_pet(p uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  with recursive chain(id, nxt, depth) as (
    select x.id, x.merged_into, 0 from public.pets x where x.id = p
    union all
    select x.id, x.merged_into, chain.depth + 1 from public.pets x join chain on x.id = chain.nxt where chain.depth < 10)
  select coalesce((select id from chain where nxt is null order by depth desc limit 1), p)
$$;

-- ---------- redirect anything new that points at a merged record ----------
create or replace function private.redirect_client()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.client_id is not null then new.client_id := private.final_client(new.client_id); end if;
  return new;
end;
$$;

create or replace function private.redirect_pet()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.pet_id is not null then new.pet_id := private.final_pet(new.pet_id); end if;
  return new;
end;
$$;

drop trigger if exists appointments_redirect_client on public.appointments;
create trigger appointments_redirect_client before insert on public.appointments
  for each row execute function private.redirect_client();
drop trigger if exists pets_redirect_client on public.pets;
create trigger pets_redirect_client before insert on public.pets
  for each row execute function private.redirect_client();
drop trigger if exists appointment_items_redirect_pet on public.appointment_items;
create trigger appointment_items_redirect_pet before insert on public.appointment_items
  for each row execute function private.redirect_pet();

-- ---------- merge two pets ----------
create or replace function private.merge_pets(p_keep uuid, p_dup uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare d public.pets;
begin
  if p_keep = p_dup then return; end if;
  select * into d from public.pets where id = p_dup;
  if d.id is null or d.merged_into is not null then return; end if;

  update public.pets k set
    species    = case when k.species = 'other' then d.species else k.species end,
    breed      = coalesce(nullif(k.breed, ''), nullif(d.breed, '')),
    birth_date = coalesce(k.birth_date, d.birth_date),
    age_note   = coalesce(k.age_note, d.age_note),
    weight_lbs = coalesce(k.weight_lbs, d.weight_lbs),
    coat_type  = coalesce(k.coat_type, d.coat_type),
    photo_path = coalesce(k.photo_path, d.photo_path),
    status     = case when k.status = 'archived' and d.status = 'active' then 'active' else k.status end
   where k.id = p_keep;

  update public.appointment_items set pet_id = p_keep where pet_id = p_dup;
  update public.pet_care_notes    set pet_id = p_keep where pet_id = p_dup;
  update public.client_reports    set pet_id = p_keep where pet_id = p_dup;

  if exists (select 1 from public.pet_health where pet_id = p_keep) then
    update public.pet_health k set
      vet_clinic       = coalesce(k.vet_clinic, h.vet_clinic),
      rabies_status    = coalesce(k.rabies_status, h.rabies_status),
      rabies_expires   = coalesce(k.rabies_expires, h.rabies_expires),
      vet_notes        = coalesce(k.vet_notes, h.vet_notes),
      sedation_partner = coalesce(k.sedation_partner, h.sedation_partner)
      from public.pet_health h where k.pet_id = p_keep and h.pet_id = p_dup;
    delete from public.pet_health where pet_id = p_dup;
  else
    update public.pet_health set pet_id = p_keep where pet_id = p_dup;
  end if;

  update public.pets set status = 'archived', merged_into = p_keep where id = p_dup;
end;
$$;

-- ---------- merge two clients (their same-named pets are merged too) ----------
create or replace function private.merge_clients(p_keep uuid, p_dup uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare d public.clients; r record;
begin
  if p_keep = p_dup then return; end if;
  select * into d from public.clients where id = p_dup;
  if d.id is null or d.merged_into is not null then return; end if;

  update public.clients k set
    last_name         = coalesce(nullif(k.last_name, ''), nullif(d.last_name, '')),
    phone             = coalesce(nullif(k.phone, ''), nullif(d.phone, '')),
    email             = coalesce(nullif(k.email, ''), nullif(d.email, '')),
    address           = coalesce(nullif(k.address, ''), nullif(d.address, '')),
    alternate_contact = coalesce(nullif(k.alternate_contact, ''), nullif(d.alternate_contact, '')),
    text_consent      = k.text_consent or d.text_consent,
    staff_notes       = nullif(concat_ws(E'\n', nullif(k.staff_notes, ''),
                          case when d.staff_notes is not null and coalesce(k.staff_notes, '') not like '%' || d.staff_notes || '%'
                               then d.staff_notes end), ''),
    status            = case when d.status = 'active' then 'active' else k.status end
   where k.id = p_keep;

  update public.pets         set client_id = p_keep where client_id = p_dup;
  update public.appointments set client_id = p_keep where client_id = p_dup;
  update public.payments     set client_id = p_keep where client_id = p_dup;
  update public.balances     set client_id = p_keep where client_id = p_dup;
  update public.agreements   set client_id = p_keep where client_id = p_dup;
  update public.requests     set client_id = p_keep where client_id = p_dup;
  update public.messages     set client_id = p_keep where client_id = p_dup;
  update public.staff        set personal_client_id = p_keep where personal_client_id = p_dup;

  update public.clients set status = 'archived', merged_into = p_keep where id = p_dup;

  -- Same pet listed under both records: keep one.
  for r in
    select lower(name) as n from public.pets
     where client_id = p_keep and merged_into is null group by lower(name) having count(*) > 1
  loop
    perform private.merge_pets_named(p_keep, r.n);
  end loop;
end;
$$;

-- Keeps the best of a client's same-named pets: dog/cat over 'other', then the one with
-- the most visits, then the one with a breed; merges the rest into it.
create or replace function private.merge_pets_named(p_client uuid, p_name text)
returns integer language plpgsql security definer set search_path = '' as $$
declare keep uuid; r record; n integer := 0;
begin
  select p.id into keep from public.pets p
   where p.client_id = p_client and lower(p.name) = p_name and p.merged_into is null
   order by (p.species <> 'other') desc,
            (select count(*) from public.appointment_items i where i.pet_id = p.id) desc,
            (coalesce(p.breed, '') <> '') desc, p.created_at, p.id
   limit 1;
  for r in select p.id from public.pets p
            where p.client_id = p_client and lower(p.name) = p_name and p.merged_into is null and p.id <> keep
  loop
    perform private.merge_pets(keep, r.id);
    n := n + 1;
  end loop;
  return n;
end;
$$;

revoke all on function private.final_client(uuid), private.final_pet(uuid), private.redirect_client(),
  private.redirect_pet(), private.merge_pets(uuid, uuid), private.merge_clients(uuid, uuid),
  private.merge_pets_named(uuid, text) from public;
