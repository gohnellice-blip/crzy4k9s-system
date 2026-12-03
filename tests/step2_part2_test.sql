-- Tests for Step 2, Part 2a: who does which service.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
select private.assign_service_staff();
select pg_temp.check('every dog service is Ellice only',
  not exists (select 1 from public.services s where s.species = 'dog' and s.sort_order >= 100
              and (select array_agg(st.display_name) from public.service_staff ss join public.staff st on st.id = ss.staff_id where ss.service_id = s.id) is distinct from array['Ellice']));
select pg_temp.check('full cat grooms are Shauntra only',
  (select array_agg(st.display_name) from public.service_staff ss join public.staff st on st.id = ss.staff_id
    join public.services s on s.id = ss.service_id where s.name = 'Long Haired Feline Full Service') = array['Shauntra']);
select pg_temp.check('matting removal is booked with both groomers',
  (select count(*) from public.service_staff ss join public.services s on s.id = ss.service_id
    where s.name = 'Two-Groomer Matting Removal, Full') = 2);
select pg_temp.check('nail trims can be done by either (no restriction)',
  not exists (select 1 from public.service_staff ss join public.services s on s.id = ss.service_id where s.name = 'Nail Trim, single'));
select pg_temp.check('running it twice gives the same result',
  private.assign_service_staff() = private.assign_service_staff());
select pg_temp.check('day limits default to 9 AM to 8 PM',
  (select bool_and(earliest_start = '09:00' and latest_end = '20:00') from public.staff));
