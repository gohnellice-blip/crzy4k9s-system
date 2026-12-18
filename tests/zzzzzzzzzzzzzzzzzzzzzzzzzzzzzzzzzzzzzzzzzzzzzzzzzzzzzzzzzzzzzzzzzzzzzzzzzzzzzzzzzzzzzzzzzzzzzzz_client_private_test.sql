-- Tests: a signed-in client can't read staff-only information from the tables. TEST data only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into auth.users (id, email, email_confirmed_at) values ('40100000-0000-0000-0000-0000000000c1', 'private-test@x.ca', now());
insert into public.clients (id, first_name, last_name, is_test, auth_user_id, staff_notes, blocked_at, link_code) values
  ('40100000-0000-0000-0000-000000000001', 'TEST Private', 'Client', true, '40100000-0000-0000-0000-0000000000c1', 'TEST staff-only note', now(), 'PRIVATE401');
insert into public.pets (id, client_id, name, species) values ('40100000-0000-0000-0000-0000000000a1', '40100000-0000-0000-0000-000000000001', 'TEST Pet', 'dog');
insert into public.appointments (id, client_id, starts_at, ends_at, notes, allow_overlap) values
  ('40100000-0000-0000-0000-0000000000b1', '40100000-0000-0000-0000-000000000001', '2031-05-05 14:00+00', '2031-05-05 15:00+00', 'TEST staff visit note', true);
create temp table t401 (label text, n bigint);
grant all on t401 to authenticated;
set request.jwt.claim.sub = '40100000-0000-0000-0000-0000000000c1';
set role authenticated;
insert into t401 select 'clients', count(*) from public.clients;
insert into t401 select 'appointments', count(*) from public.appointments;
insert into t401 select 'pets', count(*) from public.pets;
insert into t401 select 'items', count(*) from public.appointment_items;
insert into t401 select 'me', case when private.my_client_id() = '40100000-0000-0000-0000-000000000001' then 1 else 0 end;
insert into t401 select 'profile', case when (public.site_profile('PRIVATE401') ->> 'ok')::boolean then 1 else 0 end;
insert into t401 select 'profile_leak', case when public.site_profile('PRIVATE401')::text like '%staff-only%' then 1 else 0 end;
reset role;
select pg_temp.check('CP a: a signed-in client reads no client rows from the table (staff note and blocked date stay private)', (select n from t401 where label = 'clients') = 0);
select pg_temp.check('CP b: nor visit rows (visit notes stay private)', (select n from t401 where label = 'appointments') = 0 and (select n from t401 where label = 'items') = 0);
select pg_temp.check('CP c: nor pet rows (internal pet flags stay private)', (select n from t401 where label = 'pets') = 0);
select pg_temp.check('CP d: the client is still recognised as signed in', (select n from t401 where label = 'me') = 1);
select pg_temp.check('CP e: the client site still gets their details through its own function', (select n from t401 where label = 'profile') = 1);
select pg_temp.check('CP f: and that answer holds no staff note', (select n from t401 where label = 'profile_leak') = 0);
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
set role authenticated;
insert into t401 select 'staff', count(*) from public.clients where id = '40100000-0000-0000-0000-000000000001' and staff_notes is not null;
reset role;
select pg_temp.check('CP g: Shauntra still sees the client and the note', (select n from t401 where label = 'staff') = 1);
