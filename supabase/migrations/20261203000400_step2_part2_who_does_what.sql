-- =====================================================================
-- STEP 2 · Part 2a: who does which service, and the day limits
--
-- Plain English:
-- - Dog services: Ellice.
-- - Full cat grooms, cat combing and the cat Nail Trim Extraordinaire: Shauntra.
-- - Two-Groomer Matting Removal: both of them, together.
-- - Nail trims, Nail Trim and Then Some, ear cleaning, balm, triple oil,
--   programs and consultations: either of them.
-- - Day limits: the salon opens no earlier than 9 AM and closes by 8 PM;
--   full service must finish by 8 PM; Ellice's own latest full-service
--   start is 4 PM (a setting she can change); Shauntra works up to
--   6 hours and up to 8 cats a day.
--
-- Weekly working hours, breaks and nail blocks come next, once the
-- days are confirmed.
-- =====================================================================

alter table public.staff
  add column earliest_start time not null default '09:00',
  add column latest_end time not null default '20:00',
  add column full_service_latest_start time,
  add column full_service_must_end_by time not null default '20:00';

comment on column public.staff.full_service_latest_start is 'Latest start time for a full-service groom (Ellice: 4 PM). Null = only the finish-by time applies.';

-- Fills in who does what. Safe to run again: it rebuilds the list from the rules above.
create or replace function private.assign_service_staff()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  ellice   uuid := (select id from public.staff where display_name = 'Ellice');
  shauntra uuid := (select id from public.staff where display_name = 'Shauntra');
begin
  if ellice is null or shauntra is null then
    return 0;
  end if;

  delete from public.service_staff;

  -- Dogs only: Ellice.
  insert into public.service_staff (service_id, staff_id)
  select id, ellice from public.services where species = 'dog';

  -- Full cat grooms, combing, Feline Nail Trim Extraordinaire: Shauntra.
  insert into public.service_staff (service_id, staff_id)
  select id, shauntra from public.services
   where species = 'cat' and name not like 'Two-Groomer Matting Removal%';

  -- Matting removal: both together (groomers_needed = 2).
  insert into public.service_staff (service_id, staff_id)
  select s.id, x.staff_id
    from public.services s
   cross join (values (ellice), (shauntra)) as x(staff_id)
   where s.name like 'Two-Groomer Matting Removal%';

  -- Everything else ("any" species): no rows, which means either groomer.
  return (select count(*) from public.service_staff);
end;
$$;
revoke all on function private.assign_service_staff() from public;

update public.staff
   set full_service_latest_start = '16:00'
 where display_name = 'Ellice';
update public.staff
   set max_daily_minutes = coalesce(max_daily_minutes, 360),
       max_cats_per_day = coalesce(max_cats_per_day, 8)
 where display_name = 'Shauntra';

select private.assign_service_staff();
