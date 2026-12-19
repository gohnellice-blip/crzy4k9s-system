-- "Fill a test day" failed with a raw database error when the day already had a booking at one of its
-- five times (a real visit, or TEST data from another tool). Now a pretend visit whose time is taken is
-- skipped, and the rest are made. Found by the test suite: one test file errored on this every run.
--
-- To undo: re-run create_test_day from the migration that last defined it.

CREATE OR REPLACE FUNCTION public.create_test_day(p_day date)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  ellice   uuid := (select id from public.staff where display_name = 'Ellice');
  shauntra uuid := (select id from public.staff where display_name = 'Shauntra');
  c1 uuid; c2 uuid; c3 uuid;
  p1 uuid; p2 uuid; p3 uuid; p4 uuid;
  a uuid;
  made integer := 0;
  r record;
begin
  if not private.is_staff() then
    raise exception 'Only staff can create test appointments';
  end if;
  if ellice is null or shauntra is null then
    raise exception 'Staff are not set up yet';
  end if;

  -- The same three pretend households are reused every time.
  select id into c1 from public.clients where is_test and first_name = 'TEST Maple';
  if c1 is null then
    insert into public.clients (first_name, last_name, is_test) values ('TEST Maple', 'Household', true) returning id into c1;
    insert into public.pets (client_id, name, species) values (c1, 'Biscuit', 'dog') returning id into p1;
    insert into public.pets (client_id, name, species) values (c1, 'Juniper', 'cat') returning id into p2;
    insert into public.clients (first_name, last_name, is_test) values ('TEST Cedar', 'Household', true) returning id into c2;
    insert into public.pets (client_id, name, species) values (c2, 'Waffles', 'dog') returning id into p3;
    insert into public.clients (first_name, last_name, is_test) values ('TEST Willow', 'Household', true) returning id into c3;
    insert into public.pets (client_id, name, species) values (c3, 'Pepper', 'cat') returning id into p4;
  else
    select id into c2 from public.clients where is_test and first_name = 'TEST Cedar';
    select id into c3 from public.clients where is_test and first_name = 'TEST Willow';
    select id into p1 from public.pets where client_id = c1 and name = 'Biscuit';
    select id into p2 from public.pets where client_id = c1 and name = 'Juniper';
    select id into p3 from public.pets where client_id = c2 and name = 'Waffles';
    select id into p4 from public.pets where client_id = c3 and name = 'Pepper';
  end if;

  -- Don't double up: one test day per date.
  if exists (select 1 from public.appointments ap join public.clients c on c.id = ap.client_id
              where c.is_test and (ap.starts_at at time zone 'America/Toronto')::date = p_day) then
    return 0;
  end if;

  for r in
    select * from (values
      (c1, p1, 'Full Service, up to 20 lb',          ellice,   '09:30'::time),
      (c2, p3, 'Curly or Dense Coat, up to 30 lb',   ellice,   '11:00'::time),
      (c1, p2, 'Long Haired Feline Full Service',    shauntra, '10:00'::time),
      (c3, p4, 'Short Haired Feline Full Service',   shauntra, '11:30'::time),
      (c3, p4, 'Nail Trim, 4-week plan',             shauntra, '13:00'::time)
    ) as v(client_id, pet_id, service_name, staff_id, start_time)
  loop
    begin
      insert into public.appointments (client_id, starts_at, ends_at, status, source, notes)
      select r.client_id,
             (p_day + r.start_time) at time zone 'America/Toronto',
             (p_day + r.start_time + make_interval(mins => s.planned_minutes)) at time zone 'America/Toronto',
             'booked', 'staff', 'Test appointment'
        from public.services s where s.name = r.service_name
      returning id into a;

      insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, planned_minutes)
      select a, r.pet_id, s.id, s.name, public.quote_price(s.id, 0, 0), s.planned_minutes
        from public.services s where s.name = r.service_name;

      insert into public.appointment_staff (appointment_id, staff_id) values (a, r.staff_id);
      made := made + 1;
    exception when exclusion_violation then
      null;   -- that groomer already has a booking then: skip this pretend visit (its rows are undone)
    end;
  end loop;

  return made;
end;
$function$

;
