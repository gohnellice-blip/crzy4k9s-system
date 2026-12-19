-- Tests: VIP "on time" follows the pet's own annual schedule (Dec 19).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, email, address, link_code)
values ('10000000-0000-0000-0000-0000000c5e01', 'Rhythm', '905-555-0181', 'rh@x.ca', '6 Main St, Holland Landing ON L9N 1A1', 'RHYTHM2345');
insert into public.pets (id, client_id, name, species, breed, weight_lbs) values
  ('20000000-0000-0000-0000-0000000c5d01', '10000000-0000-0000-0000-0000000c5e01', 'Dog One', 'dog', 'Poodle', 18);
insert into public.client_preferences (client_id, how_often) values ('10000000-0000-0000-0000-0000000c5e01', '2');
insert into public.appointments (id, client_id, starts_at, ends_at, status)
select ('30000000-0000-0000-0000-000000c5a0' || lpad(g::text, 2, '0'))::uuid, '10000000-0000-0000-0000-0000000c5e01',
       now() - make_interval(days => 35 * g) - interval '2 hours', now() - make_interval(days => 35 * g) - interval '1 hour', 'done'
  from generate_series(1, 7) g;
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select ('30000000-0000-0000-0000-000000c5a0' || lpad(g::text, 2, '0'))::uuid, '20000000-0000-0000-0000-0000000c5d01',
       (select id from public.services where name = 'Full Service, up to 20 lb'), 'Full Service, up to 20 lb', 109.99
  from generate_series(1, 7) g;
select pg_temp.check('no schedule: "How often" (2 weeks) still decides, so 5-week gaps are late',
  (select not (r ->> 'member')::boolean and (r ->> 'plan_weeks')::int = 2 from (select private.client_rewards('10000000-0000-0000-0000-0000000c5e01') r) x));
insert into public.schedule_plans (client_id, pet_id, service_id, staff_id, interval_weeks, status)
values ('10000000-0000-0000-0000-0000000c5e01', '20000000-0000-0000-0000-0000000c5d01', (select id from public.services where name = 'Full Service, up to 20 lb'),
        '00000000-0000-0000-0000-00000000000e', 5, 'approved');
select pg_temp.check('on a 5-week annual schedule, 7 visits 5 weeks apart = VIP (on time = up to 6 weeks)',
  (select (r ->> 'member')::boolean and (r ->> 'kept')::int = 7 and (r ->> 'plan_weeks')::int = 5 from (select private.client_rewards('10000000-0000-0000-0000-0000000c5e01') r) x));
update public.schedule_plans set status = 'sent' where client_id = '10000000-0000-0000-0000-0000000c5e01';
select pg_temp.check('a schedule only sent (not approved) doesn''t count yet',
  (select (r ->> 'plan_weeks')::int = 2 from (select private.client_rewards('10000000-0000-0000-0000-0000000c5e01') r) x));
delete from public.client_preferences where client_id = '10000000-0000-0000-0000-0000000c5e01';
select pg_temp.check('nothing set: 6 weeks, as before',
  (select (r ->> 'plan_weeks')::int = 6 from (select private.client_rewards('10000000-0000-0000-0000-0000000c5e01') r) x));
