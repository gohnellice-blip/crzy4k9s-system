-- =====================================================================
-- Clients can move (reschedule) an appointment themselves (Ellice, Dec 3)
--
-- Plain English:
--   * "Move" on an upcoming appointment shows open times for the same pet and
--     service (every booking rule applies), and moves it in one step: the old
--     time is only let go once the new one is secured.
--   * Same notice rules as cancelling: under 48 hours (up to 50%) or under 24
--     hours (up to 100%), the client must acknowledge the fee, and the move
--     goes to staff as a request so you decide on the fee.
--   * Visits with more than one pet or service: "please call us".
-- =====================================================================

create or replace function public.site_move_options(p_code text, p_appt uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p_code);
  a public.appointments; i public.appointment_items; s public.services; pet public.pets;
  hrs numeric;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  select * into a from public.appointments where id = p_appt and client_id = c.id and status in ('booked', 'requested') and starts_at > now();
  if a.id is null then return jsonb_build_object('ok', false, 'error', 'noappointment'); end if;
  if (select count(*) from public.appointment_items where appointment_id = a.id) <> 1 then
    return jsonb_build_object('ok', false, 'error', 'call');
  end if;
  select * into i from public.appointment_items where appointment_id = a.id;
  select * into s from public.services where id = i.service_id and active;
  select * into pet from public.pets where id = i.pet_id and status = 'active';
  if s.id is null or pet.id is null or not s.online_bookable or s.needs_consult then
    return jsonb_build_object('ok', false, 'error', 'call');
  end if;
  hrs := extract(epoch from (a.starts_at - now())) / 3600;
  return jsonb_build_object('ok', true, 'ticket', a.id,
    'pet', jsonb_build_object('id', pet.id, 'name', pet.name, 'species', pet.species),
    'service', jsonb_build_object('id', s.id, 'name', coalesce(i.description, s.name)),
    'when', to_char(a.starts_at at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'notice', case when hrs < 24 then 'under24' when hrs < 48 then 'under48' else 'ok' end);
end;
$$;

create or replace function public.site_move(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  o jsonb;
  a public.appointments;
  starts timestamptz; d date; hrs numeric; mins integer;
  today date := (now() at time zone 'America/Toronto')::date;
  old_when text; new_when text; notice text;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  begin
    o := public.site_move_options(p ->> 'code', (p ->> 'ticket')::uuid);
    starts := ((p ->> 'start')::timestamp) at time zone 'America/Toronto';
  exception when others then return jsonb_build_object('ok', false, 'error', 'bad');
  end;
  if not (o ->> 'ok')::boolean then return o; end if;
  select * into a from public.appointments where id = (o ->> 'ticket')::uuid;
  hrs := extract(epoch from (a.starts_at - now())) / 3600;
  if hrs < 48 and (p ->> 'acknowledged') is distinct from 'true' then
    return jsonb_build_object('ok', false, 'error', 'acknowledge');
  end if;
  d := private.local_date(starts);
  if d <= today or d > today + 60 then return jsonb_build_object('ok', false, 'error', 'date'); end if;
  perform set_config('crzy.skip_rules', '', true);  -- clients never skip rules
  if not exists (select 1 from private.starts_for((o -> 'pet' ->> 'id')::uuid, (o -> 'service' ->> 'id')::uuid, d) t where t = starts) then
    return jsonb_build_object('ok', false, 'error', 'taken');
  end if;
  mins := extract(epoch from (a.ends_at - a.starts_at)) / 60;
  old_when := to_char(a.starts_at at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM');
  new_when := to_char(starts at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM');
  begin
    -- One step: the double-booking guard re-checks the new time as it moves.
    update public.appointments
       set starts_at = starts, ends_at = starts + make_interval(mins => mins),
           notes = concat_ws(E'\n', nullif(notes, ''), 'Moved online from ' || old_when)
     where id = a.id;
  exception when others then return jsonb_build_object('ok', false, 'error', 'taken');
  end;
  notice := case when hrs < 24 then 'LESS THAN 24 HRS NOTICE (up to 100% fee acknowledged)'
                 when hrs < 48 then 'LESS THAN 48 HRS NOTICE (up to 50% fee acknowledged)'
                 else '48+ hrs notice' end;
  insert into public.requests (kind, client_id, appointment_id, status, details)
  values ('appointment', c.id, a.id, case when hrs < 48 then 'pending' else 'approved' end, jsonb_build_object(
    'pet', o -> 'pet' ->> 'name', 'service', o -> 'service' ->> 'name',
    'summary', 'Moved from ' || old_when || ' to ' || new_when, 'notice', notice, 'online', true,
    'booked', case when hrs < 48 then 'Moved online, short notice: decide on the fee' else 'Moved online' end));
  return jsonb_build_object('ok', true, 'when', to_char(starts at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'pet', o -> 'pet' ->> 'name', 'service', o -> 'service' ->> 'name', 'shortNotice', hrs < 48);
end;
$$;

revoke all on function public.site_move_options(text, uuid), public.site_move(jsonb) from public;
grant execute on function public.site_move_options(text, uuid), public.site_move(jsonb) to anon, authenticated;
