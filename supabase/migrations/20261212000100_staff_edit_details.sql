-- =====================================================================
-- Paste-in 94: STAFF CAN EDIT CLIENT CONTACT + PET FACTS (screen 3, approved Dec 11, 2026)
-- Until now only clients could fill these in on their own page. Now Shauntra and Ellice can
-- fix them from the client page (a client calls with a new number, a pet's weight changed...).
--   * public.staff_update_client(client, changes): name, phone, email, address,
--     emergency contact, text reminders
--   * public.staff_update_pet(pet, changes): name, breed, weight, birthday, vet,
--     rabies status + expiry
--   * public.detail_changes: every edit written down (what, old → new, who, when).
--     Staff can read it; clients can't. Nothing is ever deleted.
-- Same checks as the client page: a real 10-digit phone, an emergency contact with a
-- different number, and text reminders can't be switched back ON for someone who replied STOP
-- (only they can do that, by texting START).
-- Nothing else changes. Undo: see the end of this file.
-- =====================================================================

create table if not exists public.detail_changes (
  id         uuid primary key default gen_random_uuid(),
  client_id  uuid references public.clients (id) on delete cascade,
  pet_id     uuid references public.pets (id) on delete cascade,
  field      text not null,
  old_value  text,
  new_value  text,
  at         timestamptz not null default now(),
  by_staff   uuid references public.staff (id) on delete set null
);
create index if not exists detail_changes_client on public.detail_changes (client_id, at);
create index if not exists detail_changes_pet on public.detail_changes (pet_id, at);
comment on table public.detail_changes is 'Staff edits to client contact and pet facts (paste-in 94): what changed, old -> new, who, when. Staff read only.';

alter table public.detail_changes enable row level security;
drop policy if exists "staff: read" on public.detail_changes;
create policy "staff: read" on public.detail_changes for select to authenticated using ((select private.is_staff()));
revoke all on public.detail_changes from anon, authenticated;
grant select on public.detail_changes to authenticated;

-- One line in the record, only when the value really changed.
create or replace function private.log_detail(p_client uuid, p_pet uuid, p_field text, p_old text, p_new text)
returns int language plpgsql security definer set search_path = '' as $$
begin
  if p_old is not distinct from p_new then return 0; end if;
  insert into public.detail_changes (client_id, pet_id, field, old_value, new_value, by_staff)
  values (p_client, p_pet, p_field, p_old, p_new, (select auth.uid()));
  return 1;
end;
$$;
revoke all on function private.log_detail(uuid, uuid, text, text, text) from public;

-- ---------- client contact ----------
-- p: any of first_name, last_name, phone, email, address, alternate_contact, text_consent.
-- Only the keys you send are changed. Returns { ok, changed } or { ok: false, error, message }.
drop function if exists public.staff_update_client(uuid, jsonb);
create function public.staff_update_client(p_client uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients;
  v_first text; v_last text; v_phone text; v_email text; v_address text; v_alt text; v_texts boolean;
  n int := 0;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into c from public.clients where id = p_client for update;
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound', 'message', 'That client wasn''t found.'); end if;

  v_first   := case when p ? 'first_name' then private.site_clean(p ->> 'first_name') else c.first_name end;
  v_last    := case when p ? 'last_name' then private.site_clean(p ->> 'last_name') else c.last_name end;
  v_email   := case when p ? 'email' then lower(private.site_clean(p ->> 'email')) else c.email end;
  v_address := case when p ? 'address' then private.site_clean(p ->> 'address') else c.address end;
  v_alt     := case when p ? 'alternate_contact' then private.site_clean(p ->> 'alternate_contact') else c.alternate_contact end;
  v_texts   := case when p ? 'text_consent' then coalesce((p ->> 'text_consent')::boolean, c.text_consent) else c.text_consent end;

  if v_first is null then return jsonb_build_object('ok', false, 'error', 'name', 'message', 'A first name is needed.'); end if;
  if p ? 'phone' then
    if private.site_clean(p ->> 'phone') is null then
      return jsonb_build_object('ok', false, 'error', 'phone', 'message', 'A phone number is needed (it''s how we reach them).');
    end if;
    if not private.valid_phone(p ->> 'phone') then
      return jsonb_build_object('ok', false, 'error', 'phone', 'message', 'Please enter a valid 10-digit phone number.');
    end if;
    v_phone := private.format_phone(p ->> 'phone');
  else
    v_phone := c.phone;
  end if;
  if v_email is not null and v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    return jsonb_build_object('ok', false, 'error', 'email', 'message', 'That email doesn''t look right.');
  end if;
  -- Someone who replied STOP can only turn texts back on themselves (by texting START).
  if v_texts and not coalesce(c.text_consent, false) and c.text_stopped_at is not null then
    return jsonb_build_object('ok', false, 'error', 'stopped',
      'message', 'They replied STOP, so only they can turn texts back on (by texting START to the salon number).');
  end if;

  update public.clients set first_name = v_first, last_name = v_last, phone = v_phone, email = v_email,
         address = v_address, alternate_contact = v_alt, text_consent = v_texts
   where id = c.id;   -- the emergency-contact check (different number) runs here as usual

  n := n + private.log_detail(c.id, null, 'First name', c.first_name, v_first)
         + private.log_detail(c.id, null, 'Last name', c.last_name, v_last)
         + private.log_detail(c.id, null, 'Phone', c.phone, v_phone)
         + private.log_detail(c.id, null, 'Email', c.email, v_email)
         + private.log_detail(c.id, null, 'Address', c.address, v_address)
         + private.log_detail(c.id, null, 'Emergency contact', c.alternate_contact, v_alt)
         + private.log_detail(c.id, null, 'Text reminders', case when c.text_consent then 'on' else 'off' end,
                              case when v_texts then 'on' else 'off' end);
  return jsonb_build_object('ok', true, 'changed', n);
exception when others then
  if sqlerrm = 'emergency_phone_same' then
    return jsonb_build_object('ok', false, 'error', 'emergency', 'message', 'The emergency contact needs a different phone number from the client''s.');
  end if;
  raise;
end;
$$;
revoke all on function public.staff_update_client(uuid, jsonb) from public, anon;
grant execute on function public.staff_update_client(uuid, jsonb) to authenticated;

-- ---------- pet facts ----------
-- p: any of name, breed, weight_lbs, birth_date (YYYY-MM-DD), vet_clinic,
--    rabies_status (vaccinated / vet_note / not_vaccinated / unknown), rabies_expires (YYYY-MM-DD).
drop function if exists public.staff_update_pet(uuid, jsonb);
create function public.staff_update_pet(p_pet uuid, p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  pet public.pets;
  h public.pet_health;
  v_name text; v_breed text; v_weight numeric; v_birth date;
  v_vet text; v_rabies text; v_expires date;
  n int := 0;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into pet from public.pets where id = p_pet for update;
  if pet.id is null then return jsonb_build_object('ok', false, 'error', 'notfound', 'message', 'That pet wasn''t found.'); end if;
  select * into h from public.pet_health where pet_id = pet.id;

  v_name  := case when p ? 'name' then private.site_clean(p ->> 'name') else pet.name end;
  v_breed := case when p ? 'breed' then private.site_clean(p ->> 'breed') else pet.breed end;
  v_vet   := case when p ? 'vet_clinic' then private.site_clean(p ->> 'vet_clinic') else h.vet_clinic end;
  v_rabies := case when p ? 'rabies_status' then coalesce(private.site_clean(p ->> 'rabies_status'), 'unknown') else h.rabies_status end;
  begin
    v_weight  := case when p ? 'weight_lbs' then nullif(btrim(coalesce(p ->> 'weight_lbs', '')), '')::numeric else pet.weight_lbs end;
    v_birth   := case when p ? 'birth_date' then nullif(btrim(coalesce(p ->> 'birth_date', '')), '')::date else pet.birth_date end;
    v_expires := case when p ? 'rabies_expires' then nullif(btrim(coalesce(p ->> 'rabies_expires', '')), '')::date else h.rabies_expires end;
  exception when others then
    return jsonb_build_object('ok', false, 'error', 'format', 'message', 'Check the weight and dates: one of them isn''t a number or a date.');
  end;

  if v_name is null then return jsonb_build_object('ok', false, 'error', 'name', 'message', 'A pet name is needed.'); end if;
  if v_weight is not null and (v_weight < 0.5 or v_weight > 250) then
    return jsonb_build_object('ok', false, 'error', 'weight', 'message', 'Weight should be between 0.5 and 250 lb.');
  end if;
  if v_birth is not null and (v_birth > current_date or v_birth < date '1990-01-01') then
    return jsonb_build_object('ok', false, 'error', 'birth', 'message', 'That birthday isn''t possible.');
  end if;
  if v_rabies is not null and v_rabies not in ('vaccinated', 'vet_note', 'not_vaccinated', 'unknown') then
    return jsonb_build_object('ok', false, 'error', 'rabies', 'message', 'Pick a rabies answer from the list.');
  end if;

  update public.pets set name = v_name, breed = v_breed, weight_lbs = v_weight, birth_date = v_birth where id = pet.id;
  if p ? 'vet_clinic' or p ? 'rabies_status' or p ? 'rabies_expires' then
    insert into public.pet_health (pet_id, vet_clinic, rabies_status, rabies_expires)
    values (pet.id, v_vet, v_rabies, v_expires)
    on conflict (pet_id) do update set vet_clinic = excluded.vet_clinic, rabies_status = excluded.rabies_status,
                                       rabies_expires = excluded.rabies_expires, updated_at = now();
  end if;

  n := n + private.log_detail(pet.client_id, pet.id, 'Name', pet.name, v_name)
         + private.log_detail(pet.client_id, pet.id, 'Breed', pet.breed, v_breed)
         + private.log_detail(pet.client_id, pet.id, 'Weight (lb)', pet.weight_lbs::text, v_weight::text)
         + private.log_detail(pet.client_id, pet.id, 'Birthday', pet.birth_date::text, v_birth::text)
         + private.log_detail(pet.client_id, pet.id, 'Vet', h.vet_clinic, v_vet)
         + private.log_detail(pet.client_id, pet.id, 'Rabies', h.rabies_status, v_rabies)
         + private.log_detail(pet.client_id, pet.id, 'Rabies expires', h.rabies_expires::text, v_expires::text);
  return jsonb_build_object('ok', true, 'changed', n);
end;
$$;
revoke all on function public.staff_update_pet(uuid, jsonb) from public, anon;
grant execute on function public.staff_update_pet(uuid, jsonb) to authenticated;

-- ---------------------------------------------------------------------
-- UNDO (only if asked): run these lines in a new query.
--   drop function if exists public.staff_update_client(uuid, jsonb);
--   drop function if exists public.staff_update_pet(uuid, jsonb);
--   drop function if exists private.log_detail(uuid, uuid, text, text, text);
--   drop table if exists public.detail_changes;
-- ---------------------------------------------------------------------
