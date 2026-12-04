-- Tests: house booking rules (nail trims grouped).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
create or replace function pg_temp.svc(n text) returns uuid language sql as $$ select id from public.services where name = n $$;
create or replace function pg_temp.at(d text) returns timestamptz language sql as $$ select (d::timestamp) at time zone 'America/Toronto' $$;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
insert into public.clients (id, first_name) values ('10000000-0000-0000-0000-0000000000a9', 'Rules Test');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-0000000000a9', '10000000-0000-0000-0000-0000000000a9', 'Rex', 'dog'),
  ('20000000-0000-0000-0000-0000000000a8', '10000000-0000-0000-0000-0000000000a9', 'Pip', 'dog');
-- 2030-04-02 (Tuesday): full grooms 9:00 and 1:00 for Ellice.
select public.book_appointment('20000000-0000-0000-0000-0000000000a9', pg_temp.svc('Full Service, up to 20 lb'), pg_temp.at('2030-04-02 09:00'));
select public.book_appointment('20000000-0000-0000-0000-0000000000a9', pg_temp.svc('Full Service, up to 20 lb'), pg_temp.at('2030-04-02 13:00'));
create temp table t as select * from public.available_starts('20000000-0000-0000-0000-0000000000a8', pg_temp.svc('Nail Trim, single'), '2030-04-02') s;
select pg_temp.check('no nail trim offered between the two full grooms',
  not exists (select 1 from t where s >= pg_temp.at('2030-04-02 11:00') and s < pg_temp.at('2030-04-02 13:00')));
select pg_temp.check('nail trims offered at the end of the day',
  exists (select 1 from t where s >= pg_temp.at('2030-04-02 15:00')));
select public.book_appointment('20000000-0000-0000-0000-0000000000a8', pg_temp.svc('Nail Trim, single'), (select min(s) from t where s >= pg_temp.at('2030-04-02 15:00')));
select pg_temp.check('staff can ignore the rules and see the in-between times',
  exists (select 1 from public.available_starts_any('20000000-0000-0000-0000-0000000000a8', pg_temp.svc('Nail Trim, single'), '2030-04-02') s
           where s >= pg_temp.at('2030-04-02 11:00') and s < pg_temp.at('2030-04-02 12:50')));
update public.booking_rules set active = false where key = 'nails_grouped';
select pg_temp.check('switching the rule off offers the in-between times again',
  exists (select 1 from public.available_starts('20000000-0000-0000-0000-0000000000a8', pg_temp.svc('Nail Trim, single'), '2030-04-02') s
           where s >= pg_temp.at('2030-04-02 11:00') and s < pg_temp.at('2030-04-02 12:50')));
update public.booking_rules set active = true where key = 'nails_grouped';
