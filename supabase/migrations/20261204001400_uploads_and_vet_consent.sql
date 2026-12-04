-- =====================================================================
-- Client notes & photos, rabies proof, and permission to contact the vet
-- (Ellice, Dec 3)
--
-- Plain English:
--   * New policy everyone agrees to: "Veterinary contact" (permission to
--     contact their vet about vaccinations and wellness). The policy version
--     goes up, so every client agrees again at their next sign-in.
--   * Clients can send notes and photos about a pet ("here's the spot I'm
--     worried about"), and upload a rabies certificate or vet note, or ask
--     us to call their vet. Photos need a proper sign-in.
--   * Photos live in a PRIVATE storage folder: each client can only see their
--     own; staff see all. Nothing is public.
--   * A note or photo is linked to the pet's next appointment automatically,
--     so it shows on that visit for staff.
-- =====================================================================

create or replace function private.required_policies()
returns text[] language sql immutable as
$$ select array['Cancellation', 'Late arrival', 'Grooming and handling', 'Disclosure of concerns', 'Emergency veterinary care', 'Veterinary contact'] $$;
update public.app_settings set value = to_jsonb('Policies v2 - 2026-12-03'::text) where key = 'policy_version';

-- Private storage folder: <client id>/<pet id>/<file>. 10 MB, pictures and PDFs only.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('pet-uploads', 'pet-uploads', false, 10485760,
        array['image/jpeg', 'image/png', 'image/webp', 'image/heic', 'image/heif', 'application/pdf'])
on conflict (id) do nothing;

drop policy if exists "clients: add to their own folder" on storage.objects;
create policy "clients: add to their own folder" on storage.objects for insert to authenticated
  with check (bucket_id = 'pet-uploads' and (storage.foldername(name))[1] = (select private.my_client_id())::text);
drop policy if exists "clients: see their own uploads" on storage.objects;
create policy "clients: see their own uploads" on storage.objects for select to authenticated
  using (bucket_id = 'pet-uploads' and (storage.foldername(name))[1] = (select private.my_client_id())::text);
drop policy if exists "staff: see all pet uploads" on storage.objects;
create policy "staff: see all pet uploads" on storage.objects for select to authenticated
  using (bucket_id = 'pet-uploads' and (select private.is_staff()));
drop policy if exists "staff: remove pet uploads" on storage.objects;
create policy "staff: remove pet uploads" on storage.objects for delete to authenticated
  using (bucket_id = 'pet-uploads' and (select private.is_staff()));

create table if not exists public.pet_uploads (
  id             uuid primary key default gen_random_uuid(),
  client_id      uuid not null references public.clients (id) on delete cascade,
  pet_id         uuid not null references public.pets (id) on delete cascade,
  appointment_id uuid references public.appointments (id) on delete set null,
  kind           text not null check (kind in ('note', 'photo', 'vaccine_proof', 'vet_call')),
  path           text,
  note           text,
  created_at     timestamptz not null default now(),
  seen_at        timestamptz,
  seen_by        uuid references public.staff (id) on delete set null
);
create index if not exists pet_uploads_pet_id_idx on public.pet_uploads (pet_id);
create index if not exists pet_uploads_appointment_id_idx on public.pet_uploads (appointment_id);
alter table public.pet_uploads enable row level security;
drop policy if exists "staff: full access" on public.pet_uploads;
create policy "staff: full access" on public.pet_uploads for all to authenticated
  using ((select private.is_staff())) with check ((select private.is_staff()));
drop policy if exists "client: see their own" on public.pet_uploads;
create policy "client: see their own" on public.pet_uploads for select to authenticated
  using (client_id = (select private.my_client_id()));
grant select, insert, update, delete on public.pet_uploads to authenticated;

-- Save a note, a photo (already uploaded to their folder), rabies proof, or "please call my vet".
create or replace function public.site_add_upload(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  pet public.pets;
  k text := p ->> 'kind';
  path text := nullif(btrim(coalesce(p ->> 'path', '')), '');
  note text := left(private.site_clean(p ->> 'note'), 1000);
  appt uuid; vet text;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if k not in ('note', 'photo', 'vaccine_proof', 'vet_call') then return jsonb_build_object('ok', false, 'error', 'kind'); end if;
  begin
    select * into pet from public.pets where id = (p ->> 'pet')::uuid and client_id = c.id and status = 'active';
  exception when others then return jsonb_build_object('ok', false, 'error', 'pet');
  end;
  if pet.id is null then return jsonb_build_object('ok', false, 'error', 'pet'); end if;
  if k in ('photo', 'vaccine_proof') then
    -- Files: only a signed-in client, and only from their own folder.
    if c.auth_user_id is null or c.auth_user_id is distinct from (select auth.uid()) then
      return jsonb_build_object('ok', false, 'error', 'signin');
    end if;
    if path is null or path not like c.id::text || '/' || pet.id::text || '/%' or path like '%..%' then
      return jsonb_build_object('ok', false, 'error', 'path');
    end if;
  elsif k = 'note' and note is null then
    return jsonb_build_object('ok', false, 'error', 'empty');
  end if;
  if (select count(*) from public.pet_uploads where client_id = c.id and created_at > now() - interval '1 day') >= 30 then
    return jsonb_build_object('ok', false, 'error', 'toomany');
  end if;
  select a.id into appt from public.appointments a join public.appointment_items i on i.appointment_id = a.id
   where i.pet_id = pet.id and a.status in ('booked', 'requested') and a.starts_at > now()
   order by a.starts_at limit 1;
  insert into public.pet_uploads (client_id, pet_id, appointment_id, kind, path, note)
  values (c.id, pet.id, appt, k, case when k in ('photo', 'vaccine_proof') then path end, note);
  if k in ('vaccine_proof', 'vet_call') then
    select vet_clinic into vet from public.pet_health where pet_id = pet.id;
    insert into public.requests (kind, client_id, status, details)
    values ('other', c.id, 'pending', jsonb_build_object('pet', pet.name,
      'notes', case k when 'vaccine_proof' then 'Uploaded rabies proof for ' || pet.name || ': please check it (pet''s file).'
                      else 'Please call ' || coalesce(vet, 'their vet') || ' to confirm ' || pet.name || '''s rabies vaccination and wellness.' end));
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

-- What they've sent us, per pet (newest first).
create or replace function public.site_uploads(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  return jsonb_build_object('ok', true, 'signedIn', c.auth_user_id is not null and c.auth_user_id = (select auth.uid()),
    'clientId', case when c.auth_user_id = (select auth.uid()) then c.id end,
    'items', coalesce((select jsonb_agg(jsonb_build_object('id', u.id, 'pet', u.pet_id, 'kind', u.kind, 'note', coalesce(u.note, ''),
               'path', case when c.auth_user_id = (select auth.uid()) then u.path end,
               'date', private.local_date(u.created_at)) order by u.created_at desc)
        from public.pet_uploads u where u.client_id = c.id and u.created_at > now() - interval '2 years'), '[]'::jsonb));
end;
$$;

revoke all on function public.site_add_upload(jsonb), public.site_uploads(text) from public;
grant execute on function public.site_add_upload(jsonb), public.site_uploads(text) to anon, authenticated;
