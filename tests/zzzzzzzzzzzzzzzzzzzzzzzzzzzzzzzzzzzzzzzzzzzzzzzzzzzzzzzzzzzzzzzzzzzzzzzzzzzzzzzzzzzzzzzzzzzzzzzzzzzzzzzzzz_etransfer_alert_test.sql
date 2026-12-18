-- Tests: staff (not just the database owner) can read the "e-Transfer never arrived" list.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, link_code, is_test) values
  ('43000000-0000-0000-0000-0000000000c1', 'TEST Etr Alert', '905-555-0431', 'ETRALERT23', true);
insert into public.appointments (id, client_id, starts_at, ends_at, status) values
  ('43000000-0000-0000-0000-0000000000a1', '43000000-0000-0000-0000-0000000000c1', now() - interval '9 days', now() - interval '9 days' + interval '1 hour', 'done');
insert into public.payments (id, appointment_id, client_id, amount, method, taken_at) values
  ('43000000-0000-0000-0000-0000000000b1', '43000000-0000-0000-0000-0000000000a1', '43000000-0000-0000-0000-0000000000c1', 113, 'etransfer', now() - interval '9 days');
update private.settings set value = (now() - interval '30 days')::text where key = 'etransfer_confirm_since';

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
set role authenticated;
select pg_temp.check('EA a: Shauntra can read the never-arrived list, and the old unpaid e-Transfer is on it',
  exists (select 1 from public.etransfers_not_received where payment_id = '43000000-0000-0000-0000-0000000000b1'));
select pg_temp.check('EA b: staff still cannot read the private settings table',
  not has_table_privilege('authenticated', 'private.settings', 'select'));
reset role;

set request.jwt.claim.sub = '40100000-0000-0000-0000-0000000000c1';
set role authenticated;
select pg_temp.check('EA c: a signed-in client gets nothing from the list and no date from the function',
  not exists (select 1 from public.etransfers_not_received) and private.etransfer_confirm_since() is null);
reset role;
reset request.jwt.claim.sub;
