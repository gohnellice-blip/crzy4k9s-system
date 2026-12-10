-- Tests for booking: who gets booked, estimates, working-day rules, moving.
\set ON_ERROR_STOP on
update public.booking_rules set active = false where key = 'short_visits_beside';  -- basic booking mechanics; the rule has its own test (89)
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
create or replace function pg_temp.svc(n text) returns uuid language sql as $$ select id from public.services where name = n $$;
create or replace function pg_temp.at(d text) returns timestamptz language sql as $$ select (d::timestamp) at time zone 'America/Toronto' $$;
create or replace function pg_temp.fails(label text, stmt text, expect text) returns void language plpgsql as $$
begin
  execute stmt;
  raise notice 'FAIL %', label;
exception when others then
  raise notice '% % [%]', case when sqlerrm ilike '%' || expect || '%' then 'PASS' else 'FAIL' end, label, sqlerrm;
end $$;

-- Setup (as owner): hours Mon-Fri both, Sat Ellice; limits.
update public.staff set max_daily_minutes = case display_name when 'Ellice' then 480 else 360 end,
       max_cats_per_day = case display_name when 'Shauntra' then 8 end,
       max_days_per_week = case display_name when 'Ellice' then 4 end;
delete from public.staff_hours;
insert into public.staff_hours (staff_id, weekday, kind, start_time, end_time, effective_from)
select s.id, d, 'work', '09:00', '20:00', '2020-01-01' from public.staff s cross join generate_series(1, 6) d
 where s.display_name = 'Ellice' or d between 1 and 5;
select private.assign_service_staff();
insert into public.clients (id, first_name) values ('10000000-0000-0000-0000-0000000000b1', 'Booking Test');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-0000000000d1', '10000000-0000-0000-0000-0000000000b1', 'Dot', 'dog'),
  ('20000000-0000-0000-0000-0000000000c1', '10000000-0000-0000-0000-0000000000b1', 'Kit', 'cat');

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
-- 2030-03-04 is a Monday.
create temp table b1 as select public.book_appointment('20000000-0000-0000-0000-0000000000d1',
  pg_temp.svc('Full Service, up to 20 lb'), pg_temp.at('2030-03-04 09:00'), 2, 10) as id;
select pg_temp.check('a dog is booked with Ellice',
  (select array_agg(st.display_name) from public.appointment_staff ast join public.staff st on st.id = ast.staff_id
    where ast.appointment_id = (select id from b1)) = array['Ellice']);
select pg_temp.check('the estimate uses level and timing (small, Level 2, Catch-up = $183.99)',
  (select quoted_price from public.appointment_items where appointment_id = (select id from b1)) = 183.99);
select pg_temp.check('it ends after the booked time (66 min)',
  (select ends_at - starts_at from public.appointments where id = (select id from b1)) = interval '66 minutes');
create temp table b2 as select public.book_appointment('20000000-0000-0000-0000-0000000000c1',
  pg_temp.svc('Two-Groomer Matting Removal, Partial'), pg_temp.at('2030-03-04 13:00')) as id;
select pg_temp.check('matting removal books Shauntra and Ellice',
  (select count(*) from public.appointment_staff where appointment_id = (select id from b2)) = 2);
select pg_temp.fails('no double booking for Ellice',
  $q$select public.book_appointment('20000000-0000-0000-0000-0000000000d1', pg_temp.svc('Nail Trim, single'), pg_temp.at('2030-03-04 09:30'))$q$, 'already has an appointment');
select pg_temp.fails('full service must finish by 6 PM',
  $q$select public.book_appointment('20000000-0000-0000-0000-0000000000d1', pg_temp.svc('Full Service, up to 20 lb'), pg_temp.at('2030-03-04 17:30'))$q$, 'finish by');
select pg_temp.check('nails can be booked in the evening',
  public.book_appointment('20000000-0000-0000-0000-0000000000d1', pg_temp.svc('Nail Trim, single'), pg_temp.at('2030-03-04 19:00')) is not null);
select pg_temp.fails('nothing before 9 AM',
  $q$select public.book_appointment('20000000-0000-0000-0000-0000000000d1', pg_temp.svc('Nail Trim, single'), pg_temp.at('2030-03-04 08:45'))$q$, 'does not work');
select pg_temp.fails('Shauntra does not work Saturdays',
  $q$select public.book_appointment('20000000-0000-0000-0000-0000000000c1', pg_temp.svc('Long Haired Feline Full Service'), pg_temp.at('2030-03-09 10:00'))$q$, 'does not work');
select pg_temp.fails('a cat cannot get a dog service',
  $q$select public.book_appointment('20000000-0000-0000-0000-0000000000c1', pg_temp.svc('Full Service, up to 20 lb'), pg_temp.at('2030-03-05 10:00'))$q$, 'dog service');
create temp table b3 as select public.book_appointment('20000000-0000-0000-0000-0000000000c1', pg_temp.svc('Nail Trim, single'),
  pg_temp.at('2030-03-05 15:00'), 0, 0, '00000000-0000-0000-0000-00000000000e') as id;
select pg_temp.check('cat nails can be booked with Ellice when chosen',
  (select st.display_name from public.appointment_staff ast join public.staff st on st.id = ast.staff_id
    where ast.appointment_id = (select id from b3)) = 'Ellice');
select pg_temp.check('available times skip the booked morning and stop full service by 6 PM',
  not exists (select 1 from public.available_starts('20000000-0000-0000-0000-0000000000d1', pg_temp.svc('Full Service, up to 20 lb'), '2030-03-04')
               t where t = pg_temp.at('2030-03-04 09:30') or t = pg_temp.at('2030-03-04 17:00'))
  and exists (select 1 from public.available_starts('20000000-0000-0000-0000-0000000000d1', pg_temp.svc('Full Service, up to 20 lb'), '2030-03-04')
               t where t = pg_temp.at('2030-03-04 10:15')));
select public.move_appointment((select id from b1), pg_temp.at('2030-03-04 10:30'));
select pg_temp.check('an appointment can be moved',
  (select starts_at from public.appointments where id = (select id from b1)) = pg_temp.at('2030-03-04 10:30'));
select pg_temp.fails('a move is re-checked (onto the matting removal)',
  $q$select public.move_appointment((select id from b1), pg_temp.at('2030-03-04 13:30'))$q$, 'already has an appointment');
-- Ellice's 4-day week: book Tue, Wed, Thu (Mon already), then Fri must fail.
select public.book_appointment('20000000-0000-0000-0000-0000000000d1', pg_temp.svc('Nail Trim, single'), pg_temp.at('2030-03-06 10:00'));
select public.book_appointment('20000000-0000-0000-0000-0000000000d1', pg_temp.svc('Nail Trim, single'), pg_temp.at('2030-03-07 10:00'));
select pg_temp.fails('Ellice is kept to 4 days a week',
  $q$select public.book_appointment('20000000-0000-0000-0000-0000000000d1', pg_temp.svc('Nail Trim, single'), pg_temp.at('2030-03-08 10:00'))$q$, '4 working days');
-- Dec 6: a day she's already working is never blocked by the day limit (it doesn't add a day).
select public.book_appointment('20000000-0000-0000-0000-0000000000d1', pg_temp.svc('Nail Trim, single'), pg_temp.at('2030-03-06 16:00'));
select pg_temp.check('a 4-day week still takes more visits on a day she already works',
  exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
           where i.pet_id = '20000000-0000-0000-0000-0000000000d1' and a.starts_at = pg_temp.at('2030-03-06 16:00') and a.status = 'booked'));
-- Dec 6: the limit only starts on max_days_from (Ellice: Mar 1, 2027).
update public.staff set max_days_from = date '2027-03-01' where display_name = 'Ellice';
select pg_temp.fails('after the start date, the 4-day limit still applies',
  $q$select public.book_appointment('20000000-0000-0000-0000-0000000000d1', pg_temp.svc('Nail Trim, single'), pg_temp.at('2030-03-08 10:00'))$q$, '4 working days');
update public.staff set max_days_from = date '2031-01-01' where display_name = 'Ellice';
select public.book_appointment('20000000-0000-0000-0000-0000000000d1', pg_temp.svc('Nail Trim, single'), pg_temp.at('2030-03-08 10:00'));
select pg_temp.check('before the start date, a 5th day can be booked',
  exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
           where i.pet_id = '20000000-0000-0000-0000-0000000000d1' and a.starts_at = pg_temp.at('2030-03-08 10:00') and a.status = 'booked'));
update public.appointments set status = 'cancelled' where starts_at in (pg_temp.at('2030-03-08 10:00'), pg_temp.at('2030-03-06 16:00'));
update public.staff set max_days_from = date '2027-03-01' where display_name = 'Ellice';
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c1';
select pg_temp.fails('clients cannot book through this',
  $q$select public.book_appointment('20000000-0000-0000-0000-0000000000d1', pg_temp.svc('Nail Trim, single'), pg_temp.at('2030-03-11 10:00'))$q$, 'Only staff');
reset request.jwt.claim.sub;
reset role;
update public.booking_rules set active = true where key = 'short_visits_beside';
