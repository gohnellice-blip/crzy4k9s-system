-- =====================================================================
-- Rabies grace: how many visits after a record runs out (SH-8 follow-up)
--
-- Plain English:
--   * An expired rabies record (verified before, then ran out) NEVER stops or blocks
--     anything: booking and Here go ahead, nothing is changed or cancelled. It is a
--     notice only (Ellice, Dec 18).
--   * New setting "rabies_grace_visits", 2 when merged: for that many visits after it
--     ran out the flag is a gentle "expired (grace visit)"; after that it reads
--     "Rabies expired: update needed". Still only a notice.
--   * Ellice can change the number in More > Settings (0 to 6).
--   * Nothing is cancelled, moved or texted. No prices or fees change.
--
-- Undo: re-run 20261218003000_rabies_booking_stop.sql (rabies_state and rabies_can_groom).
-- =====================================================================

insert into public.app_settings (key, value) values ('rabies_grace_visits', '2') on conflict (key) do nothing;

create or replace function private.rabies_grace_visits()
returns integer language sql stable security definer set search_path = '' as $$
  select greatest(0, least(6, coalesce((select (value #>> '{}')::integer from public.app_settings where key = 'rabies_grace_visits'), 1)))
$$;
revoke all on function private.rabies_grace_visits() from public;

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
    if (select count(distinct a.id) from public.appointments a join public.appointment_items i on i.appointment_id = a.id
         where i.pet_id = p_pet and a.status = 'done'
           and private.local_date(a.starts_at) > h.rabies_expires and private.local_date(a.starts_at) < d)
       < private.rabies_grace_visits() then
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

-- Expired is a notice, never a stop (Here goes ahead; booking was never stopped for it).
create or replace function private.rabies_can_groom(p_state text)
returns boolean language sql immutable set search_path = '' as $$
  select p_state in ('verified', 'exemption', 'young_ok', 'expired_grace', 'expired')
$$;
revoke all on function private.rabies_can_groom(text) from public;
