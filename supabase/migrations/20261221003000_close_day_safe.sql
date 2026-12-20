-- Closing a day safely, for the whole salon or one groomer (Ellice, Dec 20: "yes lets fix these").
-- Plain English:
--   * Before: "Mark salon closed" cancelled EVERY visit still marked booked that day and texted each client
--     "we have to close today". A visit stays "booked" until Cash out, so a pet on the table, or groomed and
--     waiting for pickup, was cancelled and its family got that text.
--   * Now staff see the day's visits first (staff_close_day_preview) and only the ones they leave ticked are
--     cancelled. Ticked to start with: visits that start later than now and haven't checked in (Here) yet.
--     Visits that already started, checked in, or are ready are never cancelled here (refused in the database).
--   * One groomer can close just their own day (sick day): pass p_staff. Visits shared by both groomers show
--     up for either, unticked, so staff decide.
--   * Same protection as before: reason "Salon closed: ...", so no fee, never counts against the client, and a
--     rebook within 21 days keeps its price and VIP streak. Same "closed" text as before, no new wording.
--   * The rest of that day is blocked as personal time ("Closed: ...") for the groomer(s) closed, so the freed
--     times can't be booked online. Remove it from the calendar to open the day again.
-- Undo: drop the two functions and recreate staff_close_day(date, text) from 20261204002500_message_set.sql.

drop function if exists public.staff_close_day(date, text);

-- Staff: the day's visits, with what "Close" would do to each.
create or replace function public.staff_close_day_preview(p_day date, p_staff uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', a.id,
             'starts_at', a.starts_at,
             'client', btrim(coalesce(c.first_name, '') || ' ' || left(coalesce(c.last_name, ''), 1)),
             'pets', (select string_agg(distinct p.name, ' & ') from public.appointment_items i
                        join public.pets p on p.id = i.pet_id where i.appointment_id = a.id),
             'groomers', (select string_agg(s.display_name, ' + ' order by s.display_name) from public.appointment_staff x
                            join public.staff s on s.id = x.staff_id where x.appointment_id = a.id),
             'shared', (select count(*) from public.appointment_staff x where x.appointment_id = a.id) > 1,
             'in_salon', a.arrived_at is not null or a.ready_at is not null,
             'started', a.starts_at <= now(),
             'can_close', a.arrived_at is null and a.ready_at is null and a.starts_at > now(),
             'suggested', a.arrived_at is null and a.ready_at is null and a.starts_at > now()
                          and (p_staff is null or (select count(*) from public.appointment_staff x where x.appointment_id = a.id) = 1))
           order by a.starts_at)
      from public.appointments a
      join public.clients c on c.id = a.client_id
     where a.status = 'booked' and private.local_date(a.starts_at) = p_day
       and (p_staff is null or exists (select 1 from public.appointment_staff x where x.appointment_id = a.id and x.staff_id = p_staff))
  ), '[]'::jsonb);
end;
$$;

-- Staff: close the day (or one groomer's day). Cancels only the visits passed in, texts each family once.
create or replace function public.staff_close_day(p_day date, p_reason text, p_staff uuid default null,
                                                  p_appointments uuid[] default null)
returns integer language plpgsql security definer set search_path = '' as $$
declare a record; n integer := 0; why text := nullif(btrim(coalesce(p_reason, '')), '');
        day_end timestamptz := (p_day + 1)::timestamp at time zone 'America/Toronto';
        block_from timestamptz := greatest(now(), p_day::timestamp at time zone 'America/Toronto');
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  if why is null then raise exception 'Please give a short reason (e.g. snowstorm).'; end if;
  if p_day is null or p_day < private.local_date(now()) then raise exception 'Pick today or a later day.'; end if;
  if p_staff is not null and not exists (select 1 from public.staff s where s.id = p_staff) then
    raise exception 'Groomer not found.';
  end if;
  -- Nothing ticked: only the visits that are clearly safe (not started, not checked in).
  for a in select ap.* from public.appointments ap
            where ap.status = 'booked' and private.local_date(ap.starts_at) = p_day
              and (p_staff is null or exists (select 1 from public.appointment_staff x where x.appointment_id = ap.id and x.staff_id = p_staff))
              and (p_appointments is null or ap.id = any (p_appointments))
            for update loop
    if a.arrived_at is not null or a.ready_at is not null or a.starts_at <= now() then
      -- A pet may already be with us: never cancel it from here.
      if p_appointments is not null then
        raise exception 'A visit at % has already started or checked in, so it can''t be closed from here. Untick it.',
          lower(to_char(a.starts_at at time zone 'America/Toronto', 'FMHH12:MI AM'));
      end if;
      continue;
    end if;
    update public.appointments set status = 'cancelled', cancelled_at = now(), cancel_reason = left('Salon closed: ' || why, 500)
     where id = a.id;
    insert into public.requests (kind, client_id, appointment_id, status, details, handled_at)
    values ('cancel', a.client_id, a.id, 'done',
            jsonb_build_object('fee_percent', 0, 'fee_amount', 0, 'by_staff', true, 'by_us', true, 'reason', 'Closed: ' || why),
            now());
    update public.requests set status = 'approved', done = true, handled_at = now()
     where appointment_id = a.id and kind = 'cancel' and status = 'pending';
    perform private.queue_text('closed', a.id, a.client_id, now(), why);
    n := n + 1;
  end loop;
  -- Block the rest of the day so the freed times can't be booked online.
  if block_from < day_end then
    insert into public.time_off (staff_id, starts_at, ends_at, reason)
    select s.id, block_from, day_end, left('Closed: ' || why, 200)
      from public.staff s
     where s.active and s.role in ('owner', 'groomer') and (p_staff is null or s.id = p_staff)
       and not exists (select 1 from public.time_off t where t.staff_id = s.id and t.starts_at <= block_from
                         and t.ends_at >= day_end);
  end if;
  return n;
end;
$$;

revoke all on function public.staff_close_day_preview(date, uuid) from public, anon;
revoke all on function public.staff_close_day(date, text, uuid, uuid[]) from public, anon;
grant execute on function public.staff_close_day_preview(date, uuid) to authenticated;
grant execute on function public.staff_close_day(date, text, uuid, uuid[]) to authenticated;
