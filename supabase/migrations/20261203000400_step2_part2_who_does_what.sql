-- =====================================================================
-- STEP 2 · Part 2a: who does which service, and the day limits
--
-- Plain English:
-- - Dogs: Ellice. Cats: Shauntra. Services for both species (nails,
--   Then Some, the Nail Trim Extraordinaire, programs, consultations,
--   ear cleaning, balm, triple oil) follow the pet: dogs with Ellice,
--   cats with Shauntra. Cat nail trims can be done by either of them.
-- - Two-Groomer Matting Removal: Shauntra works, Ellice holds. Both booked.
-- - Day limits: open no earlier than 9 AM, closed by 8 PM, full service
--   finished by 6 PM (evenings are planned separately). Shauntra works up
--   to 6 hours and 8 cats a day.
-- - Available days: Monday to Friday for both, Saturday for Ellice only.
--   No planned breaks. Which days are actually worked is set by demand.
-- =====================================================================

alter table public.staff
  add column earliest_start time not null default '09:00',
  add column latest_end time not null default '20:00',
  add column full_service_latest_start time,
  add column full_service_must_end_by time not null default '18:00',
  add column max_days_per_week integer check (max_days_per_week is null or max_days_per_week between 1 and 7);

comment on column public.staff.full_service_latest_start is 'Optional latest start for a full-service groom. Null = only the finish-by time applies.';
comment on column public.staff.full_service_must_end_by is 'Full service must be finished by this time (6 PM). Evenings are for nails and short services.';

-- Who does a service can depend on the pet: dogs with Ellice, cats with Shauntra.
-- Role: 'lead' does the work; 'assist' is the second experienced groomer (matting removal).
alter table public.service_staff
  add column pet_species text not null default 'any' check (pet_species in ('dog', 'cat', 'any')),
  add column role text not null default 'lead' check (role in ('lead', 'assist'));
alter table public.service_staff drop constraint service_staff_pkey;
alter table public.service_staff add primary key (service_id, staff_id, pet_species);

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

  -- Dog-only services: Ellice.
  insert into public.service_staff (service_id, staff_id, pet_species)
  select id, ellice, 'dog' from public.services where species = 'dog';

  -- Cat-only services: Shauntra (matting removal handled below).
  insert into public.service_staff (service_id, staff_id, pet_species)
  select id, shauntra, 'cat' from public.services
   where species = 'cat' and name not like 'Two-Groomer Matting Removal%';

  -- Matting removal: Shauntra works, Ellice holds.
  insert into public.service_staff (service_id, staff_id, pet_species, role)
  select id, shauntra, 'cat', 'lead' from public.services where name like 'Two-Groomer Matting Removal%'
  union all
  select id, ellice, 'cat', 'assist' from public.services where name like 'Two-Groomer Matting Removal%';

  -- Services for both species follow the pet (retail: anyone).
  insert into public.service_staff (service_id, staff_id, pet_species)
  select id, ellice, 'dog' from public.services where species = 'any' and category <> 'retail'
  union all
  select id, shauntra, 'cat' from public.services where species = 'any' and category <> 'retail';

  -- Cat nail trims: Ellice can do them too.
  insert into public.service_staff (service_id, staff_id, pet_species)
  select id, ellice, 'cat' from public.services where species = 'any' and is_nail_service;

  return (select count(*) from public.service_staff);
end;
$$;
revoke all on function private.assign_service_staff() from public;

update public.staff set max_days_per_week = 4 where display_name = 'Ellice';

-- Available days (weekday 0 = Sunday): Monday to Friday for both, Saturday for Ellice.
-- No planned breaks; which of these days are worked is decided by bookings.
insert into public.staff_hours (staff_id, weekday, kind, start_time, end_time)
select s.id, d.weekday, 'work', '09:00', '20:00'
  from public.staff s
 cross join generate_series(1, 6) as d(weekday)
 where s.display_name = 'Ellice'
    or (s.display_name = 'Shauntra' and d.weekday between 1 and 5);
update public.staff
   set max_daily_minutes = coalesce(max_daily_minutes, 360),
       max_cats_per_day = coalesce(max_cats_per_day, 8)
 where display_name = 'Shauntra';

select private.assign_service_staff();
