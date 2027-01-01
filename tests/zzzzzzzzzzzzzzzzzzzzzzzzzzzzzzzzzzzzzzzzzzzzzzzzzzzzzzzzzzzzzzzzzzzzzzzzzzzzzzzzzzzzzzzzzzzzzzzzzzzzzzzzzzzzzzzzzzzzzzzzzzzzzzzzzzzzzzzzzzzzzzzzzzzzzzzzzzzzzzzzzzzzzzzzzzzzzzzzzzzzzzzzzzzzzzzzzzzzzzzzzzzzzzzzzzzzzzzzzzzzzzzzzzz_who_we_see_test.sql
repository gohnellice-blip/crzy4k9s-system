-- Tests: "Who we see" (staff only) and the details on staff's own appointments.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
create or replace function pg_temp.try(q text) returns text language plpgsql as
  $$ begin execute q; return 'ok'; exception when others then return sqlstate; end $$;
create temp table t (k text, v text); grant all on t to anon, authenticated;
insert into public.clients (id, first_name, last_name) values ('10000000-0000-0000-0000-0000c5ee0001', 'Own', 'Record');
insert into public.appointments (id, client_id, starts_at, ends_at, status) values ('20000000-0000-0000-0000-0000c5ee0001', '10000000-0000-0000-0000-0000c5ee0001', now() + interval '400 days', now() + interval '400 days 30 minutes', 'booked');
select pg_temp.check('WS a: the list starts empty (names never come from the repo)', not exists (select 1 from public.providers));
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
insert into t values ('add', pg_temp.try($$insert into public.providers (id, name, kind) values ('30000000-0000-0000-0000-0000c5ee0001', 'Test Dental', 'Dentist')$$));
insert into t values ('twice', pg_temp.try($$insert into public.providers (name) values (' test dental ')$$));
insert into t values ('fill', pg_temp.try($$insert into public.personal_details (appointment_id, provider_id, for_who, what) values ('20000000-0000-0000-0000-0000c5ee0001', '30000000-0000-0000-0000-0000c5ee0001', '{Own}', 'Cleaning')$$));
reset role;
select pg_temp.check('WS b: staff can add someone and fill in an appointment', (select count(*) = 2 from t where k in ('add', 'fill') and v = 'ok'));
select pg_temp.check('WS c: the same name can''t be added twice', (select v = '23505' from t where k = 'twice'));
set request.jwt.claim.sub = '10000000-0000-0000-0000-0000c3a00001';
set role authenticated;
insert into t select 'client', (select count(*) from public.providers) + (select count(*) from public.personal_details);
insert into t values ('clientadd', pg_temp.try($$insert into public.providers (name) values ('x')$$));
reset role; set role anon;
insert into t values ('anon', pg_temp.try('select * from public.providers')), ('anon2', pg_temp.try('select * from public.personal_details'));
reset role; reset request.jwt.claim.sub;
select pg_temp.check('WS d: a signed-in client sees nothing and adds nothing', (select v = '0' from t where k = 'client') and (select v = '42501' from t where k = 'clientadd'));
select pg_temp.check('WS e: visitors are refused', (select bool_and(v = '42501') from t where k like 'anon%'));
delete from public.appointments where id = '20000000-0000-0000-0000-0000c5ee0001';
select pg_temp.check('WS f: the details go with the appointment, the list stays', not exists (select 1 from public.personal_details) and exists (select 1 from public.providers));
delete from public.providers; delete from public.clients where id = '10000000-0000-0000-0000-0000c5ee0001';
