-- Moved three times (Ellice, Dec 19: "go and yes").
-- Moves made 48 hours or more ahead are free, so one visit could be pushed out again and again.
--   1. The 3rd move of the same visit puts a "🔁 Moved 3 times" card on staff Notifications (once per visit).
--   2. Three or more moves of one visit start the VIP streak over, like a late move.
-- Moves we asked for ("We asked for this") and DaySmart refreshes never count.
-- Nothing is blocked and no text is sent. Fees and prices don't change.
-- To undo: re-run private.last_late_change from 20261219003000_first_time_courtesy.sql and
--          drop trigger visit_changes_moved_thrice on public.visit_changes; drop function private.moved_thrice_card();

-- When the 3rd counted move of each visit happened (only moves that count against the client).
create or replace function private.third_moves(p_client uuid)
returns table (appointment_id uuid, at timestamptz)
language sql stable security definer set search_path = '' as $$
  select x.appointment_id, x.at from (
    select c.appointment_id, c.at, row_number() over (partition by c.appointment_id order by c.at) n
      from public.visit_changes c
     where c.client_id = p_client and c.kind = 'moved' and not c.salon_asked and c.source <> 'daysmart') x
   where x.n = 3
$$;
revoke all on function private.third_moves(uuid) from public;

-- Copied from 20261219003000_first_time_courtesy.sql; adds the 3rd move of any one visit.
CREATE OR REPLACE FUNCTION private.last_late_change(p_client uuid)
 RETURNS timestamp with time zone
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select greatest(
   (select max(c.at) from public.visit_changes c
     where c.client_id = p_client and c.kind in ('cancelled', 'moved') and c.notice_hours < 48
       and not c.salon_asked and c.source <> 'daysmart'
       and not exists (select 1 from public.balances b where b.appointment_id = c.appointment_id and b.status = 'waived'
                        and (b.reason like 'VIP life happens pass%' or b.reason like 'One-time courtesy%'))),
   -- Three moves of one visit (Dec 19): counts like a late move for the VIP streak.
   (select max(t.at) from private.third_moves(p_client) t))
$function$;

create or replace function private.moved_thrice_card()
returns trigger language plpgsql security definer set search_path = '' as $$
declare n int; a record; pets text;
begin
  if new.kind <> 'moved' or new.salon_asked or new.source = 'daysmart' then return null; end if;
  select count(*) into n from public.visit_changes c
   where c.appointment_id = new.appointment_id and c.kind = 'moved' and not c.salon_asked and c.source <> 'daysmart';
  if n <> 3 or exists (select 1 from public.requests where kind = 'other' and details ->> 'movedThrice' = new.appointment_id::text) then
    return null;
  end if;
  select string_agg(distinct p.name, ' & ') into pets
    from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = new.appointment_id;
  insert into public.requests (kind, client_id, status, details)
  values ('other', new.client_id, 'pending', jsonb_build_object(
    'movedThrice', new.appointment_id, 'pet', pets,
    'summary', 'This visit has been moved 3 times. Now ' ||
       to_char(new.new_starts_at at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM'),
    'notes', 'Their VIP streak starts over. Worth a chat about a day and time that sticks.'));
  return null;
end;
$$;
revoke all on function private.moved_thrice_card() from public;
drop trigger if exists visit_changes_moved_thrice on public.visit_changes;
create trigger visit_changes_moved_thrice after insert on public.visit_changes
  for each row execute function private.moved_thrice_card();
