-- Tests: merging duplicate clients and pets, and keeping duplicates from coming back.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;

insert into public.clients (id, first_name, last_name, phone, status) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'Merge', 'Keep', '(905) 555-0101', 'active'),
  ('aaaaaaaa-0000-0000-0000-000000000002', 'Merge', 'Keep', '905-555-0101', 'archived');
update public.clients set email = 'dup@example.com' where id = 'aaaaaaaa-0000-0000-0000-000000000002';
insert into public.pets (id, client_id, name, species, breed) values
  ('bbbbbbbb-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'Rex', 'other', null),
  ('bbbbbbbb-0000-0000-0000-000000000002', 'aaaaaaaa-0000-0000-0000-000000000002', 'Rex', 'dog', 'Beagle');
insert into public.appointments (id, client_id, starts_at, ends_at, status, source)
values ('cccccccc-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000002',
        now() - interval '30 days', now() - interval '30 days' + interval '1 hour', 'done', 'daysmart');
insert into public.appointment_items (appointment_id, pet_id, description)
values ('cccccccc-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000002', 'Bath');

select private.merge_clients('aaaaaaaa-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000002');

select pg_temp.check('duplicate client archived and points to the kept one',
  (select status = 'archived' and merged_into = 'aaaaaaaa-0000-0000-0000-000000000001' from public.clients where id = 'aaaaaaaa-0000-0000-0000-000000000002'));
select pg_temp.check('kept client gets the missing email',
  (select email = 'dup@example.com' from public.clients where id = 'aaaaaaaa-0000-0000-0000-000000000001'));
select pg_temp.check('appointment moved to the kept client',
  (select client_id = 'aaaaaaaa-0000-0000-0000-000000000001' from public.appointments where id = 'cccccccc-0000-0000-0000-000000000001'));
select pg_temp.check('same-named pets merged into one (the dog with visits is kept)',
  (select count(*) = 1 from public.pets where client_id = 'aaaaaaaa-0000-0000-0000-000000000001' and merged_into is null)
  and (select merged_into = 'bbbbbbbb-0000-0000-0000-000000000002' from public.pets where id = 'bbbbbbbb-0000-0000-0000-000000000001'));

insert into public.appointments (id, client_id, starts_at, ends_at, status, source)
values ('cccccccc-0000-0000-0000-000000000002', 'aaaaaaaa-0000-0000-0000-000000000002',
        now() + interval '30 days', now() + interval '30 days' + interval '1 hour', 'booked', 'daysmart');
insert into public.appointment_items (appointment_id, pet_id, description)
values ('cccccccc-0000-0000-0000-000000000002', 'bbbbbbbb-0000-0000-0000-000000000001', 'Bath');
select pg_temp.check('a new booking for the merged client lands on the kept client',
  (select client_id = 'aaaaaaaa-0000-0000-0000-000000000001' from public.appointments where id = 'cccccccc-0000-0000-0000-000000000002'));
select pg_temp.check('a new line for the merged pet lands on the kept pet',
  (select pet_id = 'bbbbbbbb-0000-0000-0000-000000000002' from public.appointment_items where appointment_id = 'cccccccc-0000-0000-0000-000000000002'));

select private.merge_clients('aaaaaaaa-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000002');
select pg_temp.check('merging again changes nothing',
  (select count(*) = 1 from public.clients where merged_into = 'aaaaaaaa-0000-0000-0000-000000000001'));
