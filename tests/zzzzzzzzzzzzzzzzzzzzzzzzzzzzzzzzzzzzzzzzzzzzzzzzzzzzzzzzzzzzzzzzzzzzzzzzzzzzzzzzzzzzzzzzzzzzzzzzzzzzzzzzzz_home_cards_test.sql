-- Tests: client Home "Updates" cards after a cancelled visit and after a pet has passed away.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, link_code, is_test) values
  ('43200000-0000-0000-0000-0000000000c1', 'TEST Home Cards', '905-555-0433', 'HOMECARDS2', true);
insert into public.pets (id, client_id, name, species) values
  ('43200000-0000-0000-0000-0000000000b1', '43200000-0000-0000-0000-0000000000c1', 'TEST Asha', 'dog'),
  ('43200000-0000-0000-0000-0000000000b2', '43200000-0000-0000-0000-0000000000c1', 'TEST Birch', 'dog');
insert into public.appointments (id, client_id, starts_at, ends_at, status, source) values
  ('43200000-0000-0000-0000-0000000000a0', '43200000-0000-0000-0000-0000000000c1', now() + interval '3 days', now() + interval '3 days 1 hour', 'booked', 'staff'),
  ('43200000-0000-0000-0000-0000000000a1', '43200000-0000-0000-0000-0000000000c1', now() + interval '10 days', now() + interval '10 days 1 hour', 'booked', 'staff'),
  ('43200000-0000-0000-0000-0000000000a2', '43200000-0000-0000-0000-0000000000c1', now() + interval '11 days', now() + interval '11 days 1 hour', 'booked', 'staff'),
  ('43200000-0000-0000-0000-0000000000a3', '43200000-0000-0000-0000-0000000000c1', now() + interval '12 days', now() + interval '12 days 1 hour', 'booked', 'staff');
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values
  ('43200000-0000-0000-0000-0000000000a0', '43200000-0000-0000-0000-0000000000b2', 'Nails', 20),
  ('43200000-0000-0000-0000-0000000000a1', '43200000-0000-0000-0000-0000000000b1', 'Groom', 100),
  ('43200000-0000-0000-0000-0000000000a1', '43200000-0000-0000-0000-0000000000b2', 'Groom', 100),
  ('43200000-0000-0000-0000-0000000000a2', '43200000-0000-0000-0000-0000000000b1', 'Groom', 100),
  ('43200000-0000-0000-0000-0000000000a3', '43200000-0000-0000-0000-0000000000b2', 'Groom', 100);
insert into public.requests (client_id, appointment_id, kind, status, handled_at, details) values
  ('43200000-0000-0000-0000-0000000000c1', '43200000-0000-0000-0000-0000000000a1', 'appointment', 'approved', now(), '{"pet":"TEST Asha"}'),
  ('43200000-0000-0000-0000-0000000000c1', '43200000-0000-0000-0000-0000000000a2', 'appointment', 'approved', now(), '{"pet":"TEST Asha"}'),
  ('43200000-0000-0000-0000-0000000000c1', '43200000-0000-0000-0000-0000000000a3', 'appointment', 'approved', now(), '{"pet":"TEST Birch"}');

create or replace function pg_temp.cards() returns jsonb language sql as
  $$ select coalesce(public.site_get('HOMECARDS2') -> 'notifications', '[]'::jsonb) $$;

select pg_temp.check('HC a: before anything changes, the three booked cards show',
  jsonb_array_length(pg_temp.cards()) = 3);

update public.appointments set status = 'cancelled', cancelled_at = now() where id = '43200000-0000-0000-0000-0000000000a3';
select pg_temp.check('HC b: a cancelled visit loses its "is booked" card',
  jsonb_array_length(pg_temp.cards()) = 2
  and not exists (select 1 from jsonb_array_elements(pg_temp.cards()) c where c -> 'pet_names' = '["TEST Birch"]'::jsonb));

update public.pets set status = 'passed_away' where id = '43200000-0000-0000-0000-0000000000b1';
select pg_temp.check('HC c: after a pet has passed away, the card for their own visit is gone',
  jsonb_array_length(pg_temp.cards()) = 1);
select pg_temp.check('HC d: the visit they shared still has its card, naming only the other pet',
  pg_temp.cards() -> 0 -> 'pet_names' = '["TEST Birch"]'::jsonb);

update public.pets set status = 'passed_away' where id = '43200000-0000-0000-0000-0000000000b2';
select pg_temp.check('HC e: with no active pet on any card, no cards are shown',
  jsonb_array_length(pg_temp.cards()) = 0);
