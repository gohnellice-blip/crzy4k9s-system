-- Tests: 3 moves of one visit = staff card + VIP streak starts over (Dec 19).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, email, address, link_code) values
  ('10000000-0000-0000-0000-0000000031a1', 'TEST Shuffle', '905-555-3101', 'm3@x.ca', '1 Main St, Holland Landing ON L9N 1A1', 'MOVE3X0001');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-0000000031a1', '10000000-0000-0000-0000-0000000031a1', 'Shuffle', 'dog');
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap)
select ('30000000-0000-0000-0000-00000000310' || k)::uuid, '10000000-0000-0000-0000-0000000031a1',
       now() - (42 * k || ' days')::interval, now() - (42 * k || ' days')::interval + interval '30 minutes', 'done', true
  from generate_series(1, 6) k;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-0000000031b1', '10000000-0000-0000-0000-0000000031a1', now() + interval '10 days', now() + interval '10 days 30 minutes', 'booked', true);
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price)
select a.id, '20000000-0000-0000-0000-0000000031a1', 'Nails', 25 from public.appointments a where a.client_id = '10000000-0000-0000-0000-0000000031a1';
insert into public.appointment_staff (appointment_id, staff_id)
select id, '00000000-0000-0000-0000-00000000000e' from public.appointments where client_id = '10000000-0000-0000-0000-0000000031a1';
set session_replication_role = origin;
select pg_temp.check('M3 set-up: the client is a VIP',
  (private.client_rewards('10000000-0000-0000-0000-0000000031a1') ->> 'member')::boolean);

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
update public.appointments set starts_at = starts_at + interval '3 days', ends_at = ends_at + interval '3 days' where id = '30000000-0000-0000-0000-0000000031b1';
update public.appointments set starts_at = starts_at + interval '3 days', ends_at = ends_at + interval '3 days' where id = '30000000-0000-0000-0000-0000000031b1';
reset role;
select pg_temp.check('M3a: two moves 48 h+ ahead: still VIP, no card',
  (private.client_rewards('10000000-0000-0000-0000-0000000031a1') ->> 'member')::boolean
  and not exists (select 1 from public.requests where details ->> 'movedThrice' = '30000000-0000-0000-0000-0000000031b1'));
set role authenticated;
update public.appointments set starts_at = starts_at + interval '3 days', ends_at = ends_at + interval '3 days' where id = '30000000-0000-0000-0000-0000000031b1';
reset role;
select pg_temp.check('M3b: the 3rd move puts one "Moved 3 times" card on Notifications',
  (select count(*) = 1 from public.requests where details ->> 'movedThrice' = '30000000-0000-0000-0000-0000000031b1'
     and details ->> 'pet' = 'Shuffle' and details ->> 'summary' like 'This visit has been moved 3 times. Now %'));
select pg_temp.check('M3c: the 3rd move starts the VIP streak over',
  not (private.client_rewards('10000000-0000-0000-0000-0000000031a1') ->> 'member')::boolean
  and private.client_rewards('10000000-0000-0000-0000-0000000031a1') ->> 'reset_by' = 'late_change');
set role authenticated;
update public.appointments set starts_at = starts_at + interval '3 days', ends_at = ends_at + interval '3 days' where id = '30000000-0000-0000-0000-0000000031b1';
reset role;
select pg_temp.check('M3d: a 4th move adds no second card',
  (select count(*) = 1 from public.requests where details ->> 'movedThrice' = '30000000-0000-0000-0000-0000000031b1'));
set role authenticated;
select public.staff_change_ours(id, true) from public.visit_changes
 where appointment_id = '30000000-0000-0000-0000-0000000031b1' and kind = 'moved' order by at limit 2;
reset role;
select pg_temp.check('M3e: "We asked for this" on two of the moves gives the streak back',
  (private.client_rewards('10000000-0000-0000-0000-0000000031a1') ->> 'member')::boolean);
