-- =====================================================================
-- Rabies records staff have verified (Ellice, Dec 16)
--
-- Plain English:
--   * A rabies record now counts only once staff verify it: by calling the
--     clinic, from a certificate photo, or seeing the certificate in person.
--     Staff enter the date it is valid until. A client's own "yes" is not enough.
--   * A vet's exemption note is verified the same way, with a review date.
--   * Every check is kept (who, how, when, valid until), so the record is clear.
--   * Each pet gets one status, worked out from those dates so it can't drift:
--       verified, exemption, to_verify (clinic named or photo sent, not checked),
--       missing (nothing on file), expired (runs out before the visit),
--       not_vaccinated.
--   * The stop is at the groom, not at booking (Ellice's choice): booking is
--     unchanged, but 🔔 Here can't be tapped until every pet on the visit is
--     verified (or has a verified exemption) through the visit date.
--   * Staff get a "Rabies to verify" list: photos and call requests first, then
--     pets with visits coming up, grouped by clinic so one call covers several,
--     then records that run out in the next 30 days.
--   * Nothing is texted or emailed. No prices or fees change.
-- =====================================================================

alter table public.pet_health
  add column if not exists rabies_verified_at  timestamptz,
  add column if not exists rabies_verified_by  uuid references public.staff (id) on delete set null,
  add column if not exists rabies_verified_how text
    check (rabies_verified_how in ('clinic_call', 'certificate_photo', 'in_person'));

-- Every check staff make, kept for the record.
create table if not exists public.rabies_checks (
  id          uuid primary key default gen_random_uuid(),
  pet_id      uuid not null references public.pets (id) on delete cascade,
  outcome     text not null check (outcome in ('verified', 'exemption', 'no_record')),
  how         text check (how in ('clinic_call', 'certificate_photo', 'in_person')),
  valid_until date,
  vet_clinic  text,
  note        text,
  checked_by  uuid references public.staff (id) on delete set null,
  checked_at  timestamptz not null default now(),
  check (outcome = 'no_record' or (how is not null and valid_until is not null))
);
create index if not exists rabies_checks_pet_idx on public.rabies_checks (pet_id, checked_at desc);
alter table public.rabies_checks enable row level security;
drop policy if exists "staff: read" on public.rabies_checks;
create policy "staff: read" on public.rabies_checks for select to authenticated using ((select private.is_staff()));
revoke all on public.rabies_checks from anon;
grant select on public.rabies_checks to authenticated;

-- One pet's rabies status on a given day.
create or replace function private.rabies_state(p_pet uuid, p_on date default null)
returns text language plpgsql stable security definer set search_path = '' as $$
declare
  h public.pet_health;
  d date := coalesce(p_on, private.local_date(now()));
begin
  select * into h from public.pet_health where pet_id = p_pet;
  if h.rabies_status = 'not_vaccinated' then return 'not_vaccinated'; end if;
  if h.rabies_verified_at is not null and h.rabies_expires is not null then
    if h.rabies_expires >= d then
      return case when h.rabies_status = 'vet_note' then 'exemption' else 'verified' end;
    end if;
    return 'expired';
  end if;
  if coalesce(btrim(h.vet_clinic), '') <> '' or h.rabies_status in ('vaccinated', 'vet_note')
     or exists (select 1 from public.pet_uploads u where u.pet_id = p_pet and u.kind in ('vaccine_proof', 'vet_call')) then
    return 'to_verify';
  end if;
  return 'missing';
end;
$$;
revoke all on function private.rabies_state(uuid, date) from public;

-- Staff: the status of many pets at once (for chips on visits, files and booking).
create or replace function public.staff_rabies_states(p_pets uuid[], p_on date default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return coalesce((select jsonb_object_agg(p.id, jsonb_build_object(
            'state', private.rabies_state(p.id, p_on),
            'until', h.rabies_expires,
            'clinic', coalesce(h.vet_clinic, ''),
            'checked_at', h.rabies_verified_at,
            'how', h.rabies_verified_how))
    from public.pets p left join public.pet_health h on h.pet_id = p.id
   where p.id = any(p_pets) and p.species in ('dog', 'cat')), '{}'::jsonb);
end;
$$;
revoke all on function public.staff_rabies_states(uuid[], date) from public, anon;
grant execute on function public.staff_rabies_states(uuid[], date) to authenticated;

-- Staff record a check.
--   p_outcome: verified (how + valid until), exemption (vet's note seen: how + review date),
--              no_record (the clinic has no record: stays unverified, the note is kept).
create or replace function public.staff_rabies_verify(p_pet uuid, p_outcome text, p_how text default null,
                                                      p_valid_until date default null, p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  pet public.pets;
  h public.pet_health;
  today date := private.local_date(now());
  note text := left(nullif(btrim(coalesce(p_note, '')), ''), 500);
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into pet from public.pets where id = p_pet;
  if pet.id is null then return jsonb_build_object('ok', false, 'message', 'That pet wasn''t found.'); end if;
  if p_outcome not in ('verified', 'exemption', 'no_record') then
    return jsonb_build_object('ok', false, 'message', 'Pick what you found.');
  end if;
  if p_outcome in ('verified', 'exemption') then
    if p_how is null or p_how not in ('clinic_call', 'certificate_photo', 'in_person') then
      return jsonb_build_object('ok', false, 'message', 'Pick how you confirmed it.');
    end if;
    if p_valid_until is null then
      return jsonb_build_object('ok', false, 'message', case when p_outcome = 'verified'
        then 'Enter the date the vaccination is valid until.' else 'Enter the date the vet''s note should be reviewed.' end);
    end if;
    if p_valid_until < today then
      return jsonb_build_object('ok', false, 'message', 'That date has already passed: the record has expired.');
    end if;
    if p_valid_until > today + interval '4 years' then
      return jsonb_build_object('ok', false, 'message', 'That date is more than 4 years away. Check it against the certificate.');
    end if;
  elsif note is null then
    return jsonb_build_object('ok', false, 'message', 'Add a short note on what the clinic said.');
  end if;

  select * into h from public.pet_health where pet_id = pet.id;
  insert into public.rabies_checks (pet_id, outcome, how, valid_until, vet_clinic, note, checked_by)
  values (pet.id, p_outcome, case when p_outcome <> 'no_record' then p_how end,
          case when p_outcome <> 'no_record' then p_valid_until end, h.vet_clinic, note, (select auth.uid()));

  if p_outcome <> 'no_record' then
    insert into public.pet_health (pet_id, rabies_status, rabies_expires, rabies_verified_at, rabies_verified_by, rabies_verified_how)
    values (pet.id, case when p_outcome = 'exemption' then 'vet_note' else 'vaccinated' end, p_valid_until, now(), (select auth.uid()), p_how)
    on conflict (pet_id) do update set
      rabies_status = excluded.rabies_status, rabies_expires = excluded.rabies_expires,
      rabies_verified_at = excluded.rabies_verified_at, rabies_verified_by = excluded.rabies_verified_by,
      rabies_verified_how = excluded.rabies_verified_how, updated_at = now();
    perform private.log_detail(pet.client_id, pet.id, 'Rabies',
      coalesce(h.rabies_status, 'unknown') || coalesce(' until ' || h.rabies_expires::text, ''),
      case when p_outcome = 'exemption' then 'vet exemption, review ' else 'verified until ' end || p_valid_until::text);
  end if;

  -- Whatever the client sent about rabies has now been looked at.
  update public.pet_uploads set seen_at = coalesce(seen_at, now()), seen_by = coalesce(seen_by, (select auth.uid()))
   where pet_id = pet.id and kind in ('vaccine_proof', 'vet_call') and seen_at is null;
  if p_outcome <> 'no_record' then
    update public.requests set done = true, handled_at = now(), handled_by = (select auth.uid())
     where client_id = pet.client_id and not done and kind = 'other'
       and details ->> 'pet' = pet.name
       and (details ->> 'notes' like 'Uploaded rabies proof%' or details ->> 'notes' like 'Please call % rabies %');
  end if;

  return jsonb_build_object('ok', true, 'state', private.rabies_state(pet.id));
end;
$$;
revoke all on function public.staff_rabies_verify(uuid, text, text, date, text) from public, anon;
grant execute on function public.staff_rabies_verify(uuid, text, text, date, text) to authenticated;

-- Staff: the "Rabies to verify" list.
--   section photos:   a certificate photo or a "please call my vet" not looked at yet
--   section visits:   a booked visit in the next 90 days and rabies not verified through it
--   section expiring: verified, but runs out within 30 days
-- soon = the visit is within 14 days, or something was sent (that's the number on the home screen).
create or replace function public.staff_rabies_queue()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare today date := private.local_date(now());
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return coalesce((
    with pets as (
      select p.id, p.name, p.species, c.id as client_id,
             btrim(c.first_name || ' ' || coalesce(c.last_name, '')) as client_name, c.phone,
             coalesce(nullif(btrim(h.vet_clinic), ''), '') as clinic, h.rabies_expires,
             h.rabies_verified_at,
             (select min(private.local_date(a.starts_at)) from public.appointments a
                join public.appointment_items i on i.appointment_id = a.id
               where i.pet_id = p.id and a.status = 'booked' and a.starts_at >= now() - interval '12 hours'
                 and a.starts_at < now() + interval '90 days') as next_visit,
             (select u.path from public.pet_uploads u where u.pet_id = p.id and u.kind = 'vaccine_proof'
                and u.seen_at is null order by u.created_at desc limit 1) as photo,
             exists (select 1 from public.pet_uploads u where u.pet_id = p.id and u.kind in ('vaccine_proof', 'vet_call')
                      and u.seen_at is null) as sent
        from public.pets p
        join public.clients c on c.id = p.client_id
        left join public.pet_health h on h.pet_id = p.id
       where p.status = 'active' and p.merged_into is null and p.species in ('dog', 'cat')
         and c.status = 'active' and c.merged_into is null
    ), rows as (
      select pets.*, private.rabies_state(pets.id, coalesce(next_visit, today)) as state from pets
    )
    select jsonb_agg(jsonb_build_object(
             'pet', id, 'name', name, 'species', species, 'client', client_id, 'client_name', client_name,
             'phone', coalesce(phone, ''), 'clinic', clinic, 'state', state, 'until', rabies_expires,
             'next_visit', next_visit, 'photo', photo,
             'section', case when sent then 'photos'
                             when next_visit is not null and state not in ('verified', 'exemption') then 'visits'
                             else 'expiring' end,
             'soon', sent or (next_visit is not null and next_visit <= today + 14 and state not in ('verified', 'exemption')))
           order by next_visit nulls last, clinic, name)
      from rows
     where state <> 'not_vaccinated' and (
           sent
        or (next_visit is not null and state not in ('verified', 'exemption'))
        or (state in ('verified', 'exemption') and rabies_expires <= today + 30))
  ), '[]'::jsonb);
end;
$$;
revoke all on function public.staff_rabies_queue() from public, anon;
grant execute on function public.staff_rabies_queue() to authenticated;

-- 🔔 Here: the stop at the groom. Everything else in this step is unchanged.
create or replace function public.staff_visit_step(p_appointment uuid, p_step text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.appointments; t timestamptz := now(); stopped text;
begin
  if not private.is_staff() then raise exception 'Only staff can record visit times.' using errcode = '42501'; end if;
  select * into a from public.appointments where id = p_appointment;
  if a.id is null then raise exception 'That appointment no longer exists.'; end if;
  if a.status not in ('booked', 'done') then raise exception 'This visit was cancelled.'; end if;
  if not exists (select 1 from public.appointment_staff s where s.appointment_id = a.id and private.may_track(s.staff_id)) then
    raise exception 'You can only record times on your own visits.';
  end if;

  if p_step = 'here' and a.arrived_at is null then
    -- Rabies first: every pet on the visit needs a verified record through the visit date.
    select string_agg(distinct p.name, ', ') into stopped
      from public.appointment_items i join public.pets p on p.id = i.pet_id
     where i.appointment_id = a.id and p.species in ('dog', 'cat')
       and private.rabies_state(p.id, private.local_date(a.starts_at)) not in ('verified', 'exemption');
    if stopped is not null then
      raise exception 'RABIES: Verify rabies for % before starting this visit.', stopped using errcode = 'P0001';
    end if;
  end if;

  if p_step = 'here' then
    update public.appointments set arrived_at = coalesce(arrived_at, t) where id = a.id;
    update public.appointment_staff s set actual_start = coalesce(s.actual_start, t)
     where s.appointment_id = a.id and private.may_track(s.staff_id) and s.actual_end is null;
  elsif p_step = 'ready' then
    update public.appointments set ready_at = coalesce(ready_at, t) where id = a.id;
    update public.appointment_staff s set actual_end = t
     where s.appointment_id = a.id and private.may_track(s.staff_id)
       and s.actual_start is not null and s.actual_end is null and s.actual_start < t;
  elsif p_step = 'picked_up' then
    update public.appointments set picked_up_at = coalesce(picked_up_at, t) where id = a.id;
  elsif p_step = 'undo_here' then
    update public.appointments set arrived_at = null, ready_at = null, picked_up_at = null where id = a.id;
    update public.appointment_staff s set actual_start = null, actual_end = null
     where s.appointment_id = a.id and private.may_track(s.staff_id);
  elsif p_step = 'undo_ready' then
    update public.appointments set ready_at = null, picked_up_at = null where id = a.id;
    update public.appointment_staff s set actual_end = null
     where s.appointment_id = a.id and private.may_track(s.staff_id);
  elsif p_step = 'undo_picked_up' then
    update public.appointments set picked_up_at = null where id = a.id;
  else
    raise exception 'Unknown step: %', p_step;
  end if;

  select * into a from public.appointments where id = p_appointment;
  return jsonb_build_object('arrived_at', a.arrived_at, 'ready_at', a.ready_at, 'picked_up_at', a.picked_up_at);
end;
$$;
revoke all on function public.staff_visit_step(uuid, text) from public;
grant execute on function public.staff_visit_step(uuid, text) to authenticated;
