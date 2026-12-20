-- Gaps found Dec 20, approved by Ellice ("yes lets fix these"; her answers 5-8, Dec 20):
--   1. Incident record (staff only): what happened on a visit, whether a vet was needed, when and how the family
--      was told. Written once, never deleted: a record for the insurer and for the family's file.
--   2. Left-behind items: a note on the visit ("blue leash"), a staff chip on the family's next visit until it's
--      given back, and an optional text in her approved words (template left_behind).
--   3. Photo yes list: a family can tick that we may share photos of their pet on our website and social media
--      (never pre-ticked; they can untick any time). Staff see who said yes.
--   4. The unused "Cancellation, specialist" price rule is switched off: it was never read by the fee rules and
--      contradicted her rule that specialist visits follow the same cancellation fees as every visit.
-- No prices or fees change. Nothing is texted unless staff tap Send. Safe to run twice.

-- 1. Incidents -------------------------------------------------------------------------------------------
create table if not exists public.incidents (
  id              uuid primary key default gen_random_uuid(),
  appointment_id  uuid references public.appointments (id) on delete set null,
  client_id       uuid not null references public.clients (id) on delete cascade,
  pet_id          uuid references public.pets (id) on delete set null,
  happened_at     timestamptz not null default now(),
  what            text not null check (length(btrim(what)) between 3 and 2000),
  vet_needed      boolean not null default false,
  told_how        text check (told_how in ('in_person', 'phone', 'text')),
  told_at         timestamptz,
  recorded_by     uuid default auth.uid(),
  created_at      timestamptz not null default now()
);
comment on table public.incidents is 'Staff-only incident record (Dec 20): what happened on a visit, vet needed, when/how the family was told. Never deleted.';
create index if not exists incidents_client_idx on public.incidents (client_id, happened_at desc);
alter table public.incidents enable row level security;
drop policy if exists "staff: read" on public.incidents;
create policy "staff: read" on public.incidents for select to authenticated
  using ((select private.is_staff()) and not (select private.is_reviewer()));
revoke all on public.incidents from anon, authenticated;
grant select on public.incidents to authenticated;

create or replace function public.staff_incident_add(p_appointment uuid, p_pet uuid, p_what text, p_vet_needed boolean default false,
                                                     p_told_how text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare a public.appointments; new_id uuid; how text := nullif(btrim(coalesce(p_told_how, '')), '');
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  select * into a from public.appointments where id = p_appointment;
  if a.id is null then raise exception 'Visit not found.'; end if;
  if length(btrim(coalesce(p_what, ''))) < 3 then raise exception 'Write what happened.'; end if;
  if how is not null and how not in ('in_person', 'phone', 'text') then raise exception 'Pick how the family was told.'; end if;
  if p_pet is not null and not exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.pet_id = p_pet) then
    raise exception 'That pet isn''t on this visit.';
  end if;
  insert into public.incidents (appointment_id, client_id, pet_id, what, vet_needed, told_how, told_at)
  values (a.id, a.client_id, p_pet, left(btrim(p_what), 2000), coalesce(p_vet_needed, false), how, case when how is not null then now() end)
  returning id into new_id;
  return new_id;
end;
$$;

-- Told the family later: fill in when and how (once).
create or replace function public.staff_incident_told(p_incident uuid, p_told_how text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  if p_told_how not in ('in_person', 'phone', 'text') then raise exception 'Pick how the family was told.'; end if;
  update public.incidents set told_how = p_told_how, told_at = now() where id = p_incident and told_at is null;
end;
$$;

-- 2. Left behind ----------------------------------------------------------------------------------------
alter table public.appointments add column if not exists left_behind text;
alter table public.appointments add column if not exists left_behind_at timestamptz;
alter table public.appointments add column if not exists left_behind_returned_at timestamptz;
comment on column public.appointments.left_behind is 'Something the family left with us on this visit (e.g. "blue leash"); cleared by left_behind_returned_at.';

-- Her approved words (Dec 20), plus the business name and STOP line every text carries. A Settings edit is kept.
update public.app_settings
   set value = value || jsonb_build_object('left_behind',
     'Hi {first}, {pets} left their {item} with us. We''ll keep it safe for your next visit, or pick it up anytime we''re open. - Crzy4k9s & Cats 2. Reply STOP to opt out.')
 where key = 'text_templates' and not (value ? 'left_behind');

create or replace function public.staff_left_behind(p_appointment uuid, p_item text, p_text boolean default false)
returns uuid language plpgsql security definer set search_path = '' as $$
declare a public.appointments; item text := nullif(btrim(coalesce(p_item, '')), ''); body text; msg uuid;
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  select * into a from public.appointments where id = p_appointment for update;
  if a.id is null then raise exception 'Visit not found.'; end if;
  if item is null then raise exception 'Say what was left (e.g. blue leash).'; end if;
  update public.appointments set left_behind = left(item, 120), left_behind_at = now(), left_behind_returned_at = null where id = a.id;
  if p_text then
    body := replace(private.text_fill('left_behind', a.id, a.client_id), '{item}', left(item, 120));
    msg := public.staff_send_text(a.client_id, body, null, a.id);
    update public.messages set template = 'left_behind' where id = msg;
  end if;
  return msg;
end;
$$;

create or replace function public.staff_left_behind_returned(p_appointment uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  update public.appointments set left_behind_returned_at = now()
   where id = p_appointment and left_behind is not null and left_behind_returned_at is null;
end;
$$;

-- 3. Photo yes list ------------------------------------------------------------------------------------
alter table public.clients add column if not exists photo_ok boolean;
alter table public.clients add column if not exists photo_ok_at timestamptz;
alter table public.clients add column if not exists photo_ok_by text check (photo_ok_by in ('client', 'staff'));
comment on column public.clients.photo_ok is 'Family said yes (true) or no (false) to sharing photos of their pet on our website and social media. Null = never asked. Never pre-ticked.';

-- Client site: read (no "on") or save their answer.
create or replace function public.site_photo_ok(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p ->> 'code'); turn_on boolean := (p ->> 'on')::boolean;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if p ? 'on' and turn_on is not null and c.photo_ok is distinct from turn_on then
    update public.clients set photo_ok = turn_on, photo_ok_at = now(), photo_ok_by = 'client' where id = c.id;
    c.photo_ok := turn_on;
  end if;
  return jsonb_build_object('ok', true, 'on', coalesce(c.photo_ok, false));
end;
$$;

-- Staff: a family said yes or no in person.
create or replace function public.staff_photo_ok(p_client uuid, p_on boolean)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  update public.clients set photo_ok = p_on, photo_ok_at = now(), photo_ok_by = 'staff'
   where id = p_client and photo_ok is distinct from p_on;
end;
$$;

-- Staff: who said yes (with their pets), newest first.
create or replace function public.staff_photo_ok_list()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', c.id, 'name', btrim(coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, '')),
             'since', c.photo_ok_at, 'by', c.photo_ok_by,
             'pets', (select string_agg(p.name, ', ' order by p.name) from public.pets p
                       where p.client_id = c.id and p.status = 'active' and p.merged_into is null))
           order by c.photo_ok_at desc)
      from public.clients c
     where c.photo_ok and c.merged_into is null and not coalesce(c.is_test, false)
  ), '[]'::jsonb);
end;
$$;

-- 4. Retire the unused specialist cancellation row (kept, switched off) ---------------------------------
update public.price_rules set active = false, updated_at = now()
 where name = 'Cancellation, specialist' and active;

revoke all on function public.staff_incident_add(uuid, uuid, text, boolean, text), public.staff_incident_told(uuid, text),
  public.staff_left_behind(uuid, text, boolean), public.staff_left_behind_returned(uuid),
  public.site_photo_ok(jsonb), public.staff_photo_ok(uuid, boolean), public.staff_photo_ok_list() from public, anon;
grant execute on function public.staff_incident_add(uuid, uuid, text, boolean, text), public.staff_incident_told(uuid, text),
  public.staff_left_behind(uuid, text, boolean), public.staff_left_behind_returned(uuid),
  public.staff_photo_ok(uuid, boolean), public.staff_photo_ok_list() to authenticated;
grant execute on function public.site_photo_ok(jsonb) to anon, authenticated;
