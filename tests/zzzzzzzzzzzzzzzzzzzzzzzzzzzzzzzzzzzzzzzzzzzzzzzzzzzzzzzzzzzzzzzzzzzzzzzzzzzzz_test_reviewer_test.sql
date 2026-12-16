-- Tests for the TEST reviewer login: look-only, pretend (TEST) clients only.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
create or replace function pg_temp.rows_changed(label text, stmt text, expected integer) returns void language plpgsql as $$
declare n integer;
begin
  execute stmt;
  get diagnostics n = row_count;
  perform pg_temp.check(label, n = expected);
end $$;
create or replace function pg_temp.refused(label text, stmt text) returns void language plpgsql as $$
begin
  execute stmt;
  perform pg_temp.check(label, false);
exception when others then
  perform pg_temp.check(label, true);
end $$;

-- ---------- data (as the database owner) ----------
insert into public.clients (id, first_name, is_test) values
  ('7e570000-0000-0000-0000-000000000001', 'TEST Reviewer Household', true),
  ('7e570000-0000-0000-0000-000000000002', 'Real Person', false);
insert into public.pets (id, client_id, name, species) values
  ('7e570000-0000-0000-0000-0000000000a1', '7e570000-0000-0000-0000-000000000001', 'Pretend Dog', 'dog'),
  ('7e570000-0000-0000-0000-0000000000a2', '7e570000-0000-0000-0000-000000000002', 'Real Dog', 'dog');
insert into public.appointments (id, client_id, starts_at, ends_at) values
  ('7e570000-0000-0000-0000-0000000000b1', '7e570000-0000-0000-0000-000000000001', '2031-03-03 14:00+00', '2031-03-03 15:00+00'),
  ('7e570000-0000-0000-0000-0000000000b2', '7e570000-0000-0000-0000-000000000002', '2031-03-04 14:00+00', '2031-03-04 15:00+00');
insert into public.appointment_items (appointment_id, pet_id, quoted_price) values
  ('7e570000-0000-0000-0000-0000000000b1', '7e570000-0000-0000-0000-0000000000a1', 50),
  ('7e570000-0000-0000-0000-0000000000b2', '7e570000-0000-0000-0000-0000000000a2', 50);
insert into public.pet_care_notes (pet_id, kind, body) values
  ('7e570000-0000-0000-0000-0000000000a1', 'groomer_note', 'pretend note'),
  ('7e570000-0000-0000-0000-0000000000a2', 'groomer_note', 'real note');

-- ---------- linking the login ----------
insert into auth.users (id, email) values ('7e570000-0000-0000-0000-0000000000f1', 'Fable-Test@crzy4k9s.ca');
select pg_temp.check('an unconfirmed reviewer email is not linked',
  not exists (select 1 from public.staff where id = '7e570000-0000-0000-0000-0000000000f1'));
update auth.users set email_confirmed_at = now() where id = '7e570000-0000-0000-0000-0000000000f1';
select pg_temp.check('the confirmed reviewer email becomes a TEST reviewer, not active, not bookable',
  exists (select 1 from public.staff where id = '7e570000-0000-0000-0000-0000000000f1'
           and role = 'reviewer' and not active and display_name like 'TEST Reviewer%'));
insert into auth.users (id, email, email_confirmed_at) values ('7e570000-0000-0000-0000-0000000000f2', 'someone@crzy4k9s.ca', now());
select pg_temp.check('any other email is not linked',
  not exists (select 1 from public.staff where id = '7e570000-0000-0000-0000-0000000000f2'));

-- ---------- as the reviewer ----------
set role authenticated;
select set_config('request.jwt.claim.sub', '7e570000-0000-0000-0000-0000000000f1', false);
select pg_temp.check('reviewer is not staff', not private.is_staff());
select pg_temp.check('reviewer sees only their own staff row', (select count(*) from public.staff) = 1);
select pg_temp.check('reviewer sees only TEST clients',
  (select count(*) from public.clients) > 0 and not exists (select 1 from public.clients where not is_test));
select pg_temp.check('reviewer cannot see the real household',
  not exists (select 1 from public.clients where id = '7e570000-0000-0000-0000-000000000002'));
select pg_temp.check('reviewer sees the pretend pet but not the real one',
  exists (select 1 from public.pets where id = '7e570000-0000-0000-0000-0000000000a1')
  and not exists (select 1 from public.pets where id = '7e570000-0000-0000-0000-0000000000a2'));
select pg_temp.check('reviewer sees the pretend visit but not the real one',
  exists (select 1 from public.appointments where id = '7e570000-0000-0000-0000-0000000000b1')
  and not exists (select 1 from public.appointments where id = '7e570000-0000-0000-0000-0000000000b2'));
select pg_temp.check('reviewer sees only pretend visit lines',
  not exists (select 1 from public.appointment_items where appointment_id = '7e570000-0000-0000-0000-0000000000b2'));
select pg_temp.check('reviewer sees only pretend pet notes',
  (select count(*) from public.pet_care_notes where body = 'real note') = 0
  and (select count(*) from public.pet_care_notes where body = 'pretend note') = 1);
select pg_temp.check('reviewer sees the service menu', (select count(*) from public.services) > 0);
select pg_temp.check('reviewer cannot see the texting settings (phone numbers)',
  not exists (select 1 from public.app_settings where key = 'texting'));
select pg_temp.check('reviewer sees no texts', (select count(*) from public.messages) = 0);
select pg_temp.check('reviewer sees no staff time off', (select count(*) from public.time_off) = 0);

select pg_temp.rows_changed('reviewer cannot edit a TEST client',
  $$update public.clients set first_name = 'changed' where id = '7e570000-0000-0000-0000-000000000001'$$, 0);
select pg_temp.rows_changed('reviewer cannot delete a TEST visit',
  $$delete from public.appointments where id = '7e570000-0000-0000-0000-0000000000b1'$$, 0);
select pg_temp.rows_changed('reviewer cannot change a price',
  $$update public.services set base_price = base_price + 1$$, 0);
select pg_temp.rows_changed('reviewer cannot change settings',
  $$update public.app_settings set value = value$$, 0);
select pg_temp.refused('reviewer cannot add a client',
  $$insert into public.clients (first_name, is_test) values ('TEST sneaky', true)$$);
select pg_temp.rows_changed('reviewer cannot make themselves staff',
  $$update public.staff set role = 'owner', active = true where id = '7e570000-0000-0000-0000-0000000000f1'$$, 0);
select pg_temp.refused('reviewer cannot fill a test day', $$select public.create_test_day('2031-05-05')$$);
select pg_temp.refused('reviewer cannot send a text',
  $$select public.staff_send_text('7e570000-0000-0000-0000-000000000001', 'hello')$$);
reset role;
select pg_temp.check('reviewer row is unchanged after the attempts',
  exists (select 1 from public.staff where id = '7e570000-0000-0000-0000-0000000000f1' and role = 'reviewer' and not active));

-- Even if the row is switched on by mistake, a reviewer is still not staff.
update public.staff set active = true where id = '7e570000-0000-0000-0000-0000000000f1';
set role authenticated;
select pg_temp.check('an active reviewer is still not staff', not private.is_staff());
select pg_temp.check('an active reviewer still cannot see the real household',
  not exists (select 1 from public.clients where id = '7e570000-0000-0000-0000-000000000002'));
reset role;
update public.staff set active = false where id = '7e570000-0000-0000-0000-0000000000f1';

-- ---------- real staff are unaffected ----------
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000e', false);
select pg_temp.check('staff still see real clients',
  exists (select 1 from public.clients where id = '7e570000-0000-0000-0000-000000000002'));
select pg_temp.check('staff can see the reviewer on the team list',
  exists (select 1 from public.staff where id = '7e570000-0000-0000-0000-0000000000f1'));
reset role;

-- ---------- turning it off ----------
delete from auth.users where id = '7e570000-0000-0000-0000-0000000000f1';
select pg_temp.check('deleting the login removes the reviewer',
  not exists (select 1 from public.staff where id = '7e570000-0000-0000-0000-0000000000f1'));

-- tidy up
delete from auth.users where id = '7e570000-0000-0000-0000-0000000000f2';
delete from public.appointments where id in ('7e570000-0000-0000-0000-0000000000b1', '7e570000-0000-0000-0000-0000000000b2');
delete from public.clients where id in ('7e570000-0000-0000-0000-000000000001', '7e570000-0000-0000-0000-000000000002');
