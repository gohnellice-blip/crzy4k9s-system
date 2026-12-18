-- =====================================================================
-- Rabies booking stop, override, puppies/kittens and expired grace (SH-8 part 2)
--
-- Plain English (the rules themselves live in the private project docs):
--   * New setting "rabies_booking_stop", OFF when this is merged. While it is off,
--     booking works exactly as before. Turning it on is its own decision.
--   * When it is on, a STAFF booking stops for a pet with no rabies info at all, or
--     a pet that isn't vaccinated, unless staff type a one-line reason (override).
--     Online booking already needs the client's rabies answer; that is unchanged.
--   * 🔔 Here: staff can now override the rabies stop for one visit with a one-line
--     reason. Every override is kept (who, when, which pet and visit, why).
--   * Young pets (under 4 months on the visit date): the vet clinic + first set of
--     vaccines is enough. The owner's word books; staff confirm before Here.
--     From 4 months the adult rules apply; staff get a reminder 2 weeks before.
--     No age on file = adult rules.
--   * Expired record = grace for the first visit after it runs out (still flagged);
--     the visit after that needs the update (or an override).
--   * Nothing already booked is cancelled, moved or texted. No prices or fees change.
--
-- Undo (run in the SQL editor, in this order):
--   update public.app_settings set value = 'false' where key = 'rabies_booking_stop';
--   then re-run 20261217000100_rabies_verified.sql (restores rabies_state, the queue, Here)
--   and 20261214000300_rebook_rules.sql section for staff_book (or ask Claude for the undo file).
--   The new columns and the rabies_overrides table can stay; nothing else reads them.
-- =====================================================================

insert into public.app_settings (key, value) values ('rabies_booking_stop', 'false') on conflict (key) do nothing;

alter table public.pet_health
  add column if not exists first_vaccines_said_at     timestamptz,
  add column if not exists first_vaccines_verified_at timestamptz,
  add column if not exists first_vaccines_verified_by uuid references public.staff (id) on delete set null,
  add column if not exists first_vaccines_verified_how text
    check (first_vaccines_verified_how in ('clinic_call', 'certificate_photo', 'in_person'));

create table if not exists public.rabies_overrides (
  id             uuid primary key default gen_random_uuid(),
  pet_id         uuid not null references public.pets (id) on delete cascade,
  appointment_id uuid references public.appointments (id) on delete cascade,
  stage          text not null check (stage in ('booking', 'here')),
  state          text,
  reason         text not null check (length(btrim(reason)) > 0),
  by_staff       uuid references public.staff (id) on delete set null,
  at             timestamptz not null default now()
);
create index if not exists rabies_overrides_appt_idx on public.rabies_overrides (appointment_id);
create index if not exists rabies_overrides_pet_idx on public.rabies_overrides (pet_id, at desc);
alter table public.rabies_overrides enable row level security;
drop policy if exists "staff: read" on public.rabies_overrides;
create policy "staff: read" on public.rabies_overrides for select to authenticated using ((select private.is_staff()));
revoke all on public.rabies_overrides from anon;
grant select on public.rabies_overrides to authenticated;

-- Is the stop switched on?
create or replace function private.rabies_stop_on()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select (value)::text::boolean from public.app_settings where key = 'rabies_booking_stop'), false)
$$;
revoke all on function private.rabies_stop_on() from public;

-- The day a pet turns 4 months (birth date, or the "N months" age on file). Null = unknown (adult rules).
create or replace function private.pet_four_months(p_pet uuid)
returns date language plpgsql stable security definer set search_path = '' as $$
declare pet public.pets; m numeric;
begin
  select * into pet from public.pets where id = p_pet;
  if pet.id is null then return null; end if;
  if pet.birth_date is not null then return (pet.birth_date + interval '4 months')::date; end if;
  if coalesce(pet.age_note, '') !~* 'month|mo\M' or pet.age_note ~* '5 months and under' then return null; end if;
  m := private.pet_age_months(p_pet);
  if m is null or m >= 4 then return null; end if;
  return (coalesce(pet.created_at::date, current_date) + round((4 - m) * 30.44)::int);
end;
$$;
revoke all on function private.pet_four_months(uuid) from public;

-- One pet's rabies status on a given day.
--   verified / exemption     : good, no flag
--   young_ok                 : under 4 months, clinic + first vaccines confirmed by staff: good, no flag
--   young_to_verify          : under 4 months, owner says first vaccines done: books, flagged, Here stops
--   expired_grace            : verified record ran out, first visit since: grooms, flagged
--   expired                  : ran out and the grace visit was used: books, flagged, Here stops
--   to_verify                : something on file, not checked: books, flagged, Here stops
--   missing                  : nothing at all: booking stops (when switched on), Here stops
--   not_vaccinated           : booking stops, Here stops
create or replace function private.rabies_state(p_pet uuid, p_on date default null)
returns text language plpgsql stable security definer set search_path = '' as $$
declare
  h public.pet_health;
  d date := coalesce(p_on, private.local_date(now()));
  four date := private.pet_four_months(p_pet);
begin
  select * into h from public.pet_health where pet_id = p_pet;
  if h.rabies_status <> 'not_vaccinated' and h.rabies_verified_at is not null and h.rabies_expires is not null
     and h.rabies_expires >= d then
    return case when h.rabies_status = 'vet_note' then 'exemption' else 'verified' end;
  end if;
  if four is not null and d < four and (h.first_vaccines_said_at is not null or h.first_vaccines_verified_at is not null) then
    if h.first_vaccines_verified_at is not null and coalesce(btrim(h.vet_clinic), '') <> '' then return 'young_ok'; end if;
    return 'young_to_verify';
  end if;
  if h.rabies_status = 'not_vaccinated' then return 'not_vaccinated'; end if;
  if h.rabies_verified_at is not null and h.rabies_expires is not null then
    if not exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                    where i.pet_id = p_pet and a.status = 'done'
                      and private.local_date(a.starts_at) > h.rabies_expires and private.local_date(a.starts_at) < d) then
      return 'expired_grace';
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

create or replace function private.rabies_can_groom(p_state text)
returns boolean language sql immutable set search_path = '' as $$
  select p_state in ('verified', 'exemption', 'young_ok', 'expired_grace')
$$;
create or replace function private.rabies_flagged(p_state text)
returns boolean language sql immutable set search_path = '' as $$
  select p_state not in ('verified', 'exemption', 'young_ok')
$$;
revoke all on function private.rabies_can_groom(text) from public;
revoke all on function private.rabies_flagged(text) from public;

-- Staff: the status of many pets at once (adds the 4-month date).
create or replace function public.staff_rabies_states(p_pets uuid[], p_on date default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return coalesce((select jsonb_object_agg(p.id, jsonb_build_object(
            'state', private.rabies_state(p.id, p_on),
            'until', h.rabies_expires,
            'clinic', coalesce(h.vet_clinic, ''),
            'checked_at', h.rabies_verified_at,
            'how', h.rabies_verified_how,
            'four_months', private.pet_four_months(p.id),
            'first_vaccines', case when h.first_vaccines_verified_at is not null then 'verified'
                                   when h.first_vaccines_said_at is not null then 'said' end,
            'stop_on', private.rabies_stop_on()))
    from public.pets p left join public.pet_health h on h.pet_id = p.id
   where p.id = any(p_pets) and p.species in ('dog', 'cat')), '{}'::jsonb);
end;
$$;
revoke all on function public.staff_rabies_states(uuid[], date) from public, anon;
grant execute on function public.staff_rabies_states(uuid[], date) to authenticated;

-- Staff record a young pet's first set of vaccines.
--   p_outcome said     : the owner says they're done (books; Here still needs staff to confirm)
--   p_outcome verified : staff confirmed with the clinic / certificate (needs the clinic on file or given here)
create or replace function public.staff_first_vaccines(p_pet uuid, p_outcome text, p_how text default null, p_clinic text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare pet public.pets; clinic text := nullif(btrim(coalesce(p_clinic, '')), '');
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into pet from public.pets where id = p_pet;
  if pet.id is null then return jsonb_build_object('ok', false, 'message', 'That pet wasn''t found.'); end if;
  if p_outcome not in ('said', 'verified') then return jsonb_build_object('ok', false, 'message', 'Pick what you found.'); end if;
  if p_outcome = 'verified' and (p_how is null or p_how not in ('clinic_call', 'certificate_photo', 'in_person')) then
    return jsonb_build_object('ok', false, 'message', 'Pick how you confirmed it.');
  end if;
  if clinic is null and coalesce(btrim((select vet_clinic from public.pet_health where pet_id = pet.id)), '') = '' then
    return jsonb_build_object('ok', false, 'message', 'Enter the vet clinic.');
  end if;
  insert into public.pet_health (pet_id, vet_clinic, first_vaccines_said_at) values (pet.id, clinic, now())
  on conflict (pet_id) do update set vet_clinic = coalesce(clinic, public.pet_health.vet_clinic),
    first_vaccines_said_at = coalesce(public.pet_health.first_vaccines_said_at, now()), updated_at = now();
  if p_outcome = 'verified' then
    update public.pet_health set first_vaccines_verified_at = now(), first_vaccines_verified_by = (select auth.uid()),
           first_vaccines_verified_how = p_how
     where pet_id = pet.id;
  end if;
  perform private.log_detail(pet.client_id, pet.id, 'First vaccines', null,
    case when p_outcome = 'verified' then 'confirmed by staff' else 'owner says done' end);
  return jsonb_build_object('ok', true, 'state', private.rabies_state(pet.id));
end;
$$;
revoke all on function public.staff_first_vaccines(uuid, text, text, text) from public, anon;
grant execute on function public.staff_first_vaccines(uuid, text, text, text) to authenticated;

-- Staff override the rabies stop at 🔔 Here for one visit (one-line reason, kept).
create or replace function public.staff_rabies_override(p_appointment uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.appointments; why text := left(nullif(btrim(coalesce(p_reason, '')), ''), 300);
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into a from public.appointments where id = p_appointment;
  if a.id is null then return jsonb_build_object('ok', false, 'message', 'That visit wasn''t found.'); end if;
  if why is null then return jsonb_build_object('ok', false, 'message', 'Add a short reason.'); end if;
  insert into public.rabies_overrides (pet_id, appointment_id, stage, state, reason, by_staff)
  select distinct i.pet_id, a.id, 'here', private.rabies_state(i.pet_id, private.local_date(a.starts_at)), why, (select auth.uid())
    from public.appointment_items i join public.pets p on p.id = i.pet_id
   where i.appointment_id = a.id and p.species in ('dog', 'cat')
     and not private.rabies_can_groom(private.rabies_state(i.pet_id, private.local_date(a.starts_at)));
  return jsonb_build_object('ok', true);
end;
$$;
revoke all on function public.staff_rabies_override(uuid, text) from public, anon;
grant execute on function public.staff_rabies_override(uuid, text) to authenticated;

-- Staff: overrides on a visit (for the visit sheet).
create or replace function public.staff_rabies_overrides(p_appointment uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('pet', o.pet_id, 'stage', o.stage, 'reason', o.reason,
                    'by', s.display_name, 'at', o.at) order by o.at)
                     from public.rabies_overrides o left join public.staff s on s.id = o.by_staff
                    where o.appointment_id = p_appointment), '[]'::jsonb);
end;
$$;
revoke all on function public.staff_rabies_overrides(uuid) from public, anon;
grant execute on function public.staff_rabies_overrides(uuid) to authenticated;

-- Staff: the "Rabies to verify" list (adds young pets turning 4 months in the next 2 weeks).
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
             h.rabies_verified_at, private.pet_four_months(p.id) as four,
             (h.first_vaccines_said_at is not null or h.first_vaccines_verified_at is not null) as young_info,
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
      select pets.*, private.rabies_state(pets.id, coalesce(next_visit, today)) as state,
             (four is not null and four > today and four <= today + 14 and rabies_verified_at is null) as turning4
        from pets
    )
    select jsonb_agg(jsonb_build_object(
             'pet', id, 'name', name, 'species', species, 'client', client_id, 'client_name', client_name,
             'phone', coalesce(phone, ''), 'clinic', clinic, 'state', state, 'until', rabies_expires,
             'next_visit', next_visit, 'photo', photo, 'four_months', four,
             'section', case when sent then 'photos'
                             when next_visit is not null and private.rabies_flagged(state) then 'visits'
                             when turning4 then 'turning4'
                             else 'expiring' end,
             'soon', sent or turning4 or (next_visit is not null and next_visit <= today + 14 and private.rabies_flagged(state)))
           order by next_visit nulls last, clinic, name)
      from rows
     where state <> 'not_vaccinated' and (
           sent
        or turning4
        or (next_visit is not null and private.rabies_flagged(state))
        or (state in ('verified', 'exemption') and rabies_expires <= today + 30))
  ), '[]'::jsonb);
end;
$$;
revoke all on function public.staff_rabies_queue() from public, anon;
grant execute on function public.staff_rabies_queue() to authenticated;

-- 🔔 Here: the stop at the groom, now with the override and the young-pet / grace rules. Everything else unchanged.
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
    -- Rabies first: every pet needs a record good for the visit date (or a staff override for this visit).
    select string_agg(distinct p.name, ', ') into stopped
      from public.appointment_items i join public.pets p on p.id = i.pet_id
     where i.appointment_id = a.id and p.species in ('dog', 'cat')
       and not private.rabies_can_groom(private.rabies_state(p.id, private.local_date(a.starts_at)))
       and not exists (select 1 from public.rabies_overrides o where o.appointment_id = a.id and o.pet_id = p.id and o.stage = 'here');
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

-- Staff booking: the rabies stop (only while the setting is on), with an override reason.
drop function if exists public.staff_book(uuid, uuid, timestamptz, integer, integer, uuid, text, numeric, boolean);
create or replace function public.staff_book(p_pet uuid, p_service uuid, p_starts timestamptz, p_level integer,
  p_late integer, p_staff uuid, p_notes text, p_price numeric, p_anyway boolean default false, p_rabies_reason text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare appt uuid; st text; why text := left(nullif(btrim(coalesce(p_rabies_reason, '')), ''), 300);
begin
  if not private.is_staff() then raise exception 'Only staff can book appointments.' using errcode = '42501'; end if;
  if p_price < 0 or p_price > 5000 then raise exception 'Check the price.'; end if;
  st := private.rabies_state(p_pet, private.local_date(p_starts));
  if private.rabies_stop_on() and st in ('missing', 'not_vaccinated') and why is null then
    raise exception 'RABIES_BOOK: %', case when st = 'not_vaccinated' then 'Not vaccinated for rabies.' else 'No rabies info on file.' end
      using errcode = 'P0001';
  end if;
  if p_anyway then
    appt := public.book_appointment_anyway(p_pet, p_service, p_starts, p_level, p_late, p_staff, p_notes);
  else
    appt := public.book_appointment(p_pet, p_service, p_starts, p_level, p_late, p_staff, p_notes);
  end if;
  if private.rabies_stop_on() and st in ('missing', 'not_vaccinated') then
    insert into public.rabies_overrides (pet_id, appointment_id, stage, state, reason, by_staff)
    values (p_pet, appt, 'booking', st, why, (select auth.uid()));
  end if;
  if p_price is not null then
    perform set_config('crzy.price_reason', 'Price set when booking', true);
    update public.appointment_items set quoted_price = p_price
     where appointment_id = appt and quoted_price is distinct from p_price;
    perform set_config('crzy.price_reason', '', true);
  end if;
  return appt;
end;
$$;
revoke all on function public.staff_book(uuid, uuid, timestamptz, integer, integer, uuid, text, numeric, boolean, text) from public, anon;
grant execute on function public.staff_book(uuid, uuid, timestamptz, integer, integer, uuid, text, numeric, boolean, text) to authenticated;
