-- =====================================================================
-- Who can tap Start and Done for whom
--
-- Plain English: each groomer taps Start and Done on their own
-- appointments. Ellice can also tap them for Shauntra's appointments;
-- Shauntra can't for Ellice's. The database enforces this, so it holds
-- even if a screen gets it wrong.
-- =====================================================================

alter table public.staff
  add column can_track_others boolean not null default false;

update public.staff set can_track_others = true where display_name = 'Ellice';

create or replace function private.guard_time_taps()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if (new.actual_start is distinct from old.actual_start or new.actual_end is distinct from old.actual_end)
     and (select auth.uid()) is not null
     and new.staff_id <> (select auth.uid())
     and not exists (select 1 from public.staff s
                      where s.id = (select auth.uid()) and s.active and s.can_track_others) then
    raise exception 'You can only record times on your own appointments';
  end if;
  return new;
end;
$$;
revoke all on function private.guard_time_taps() from public;

create trigger appointment_staff_guard_time_taps
  before update on public.appointment_staff
  for each row execute function private.guard_time_taps();
