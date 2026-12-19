-- Tests: the look-only accountant login (SH-30). Pretend (TEST) household only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
create or replace function pg_temp.refused(label text, stmt text) returns void language plpgsql as $$
begin
  execute stmt;
  perform pg_temp.check(label, false);
exception when others then
  perform pg_temp.check(label, true);
end $$;
create temp table acct_r (r jsonb);
grant all on acct_r to authenticated;
reset role;
insert into public.clients (id, first_name, last_name, phone, email, address, link_code) values
  ('10000000-0000-0000-0000-000000ac0a01', 'TEST', 'Ledgerkeeper', '905-555-7001', 'acct@x.ca', '1 Main St, Holland Landing ON L9N 1A1', 'ACCT7001');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-000000ac0a01', '10000000-0000-0000-0000-000000ac0a01', 'TEST Abacus', 'dog');
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-000000ac0b01', '10000000-0000-0000-0000-000000ac0a01', now() + interval '1 hour', now() + interval '2 hours', 'booked', true);
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values
  ('30000000-0000-0000-0000-000000ac0b01', '20000000-0000-0000-0000-000000ac0a01', 'Full groom', 100);
insert into public.appointment_staff (appointment_id, staff_id) values
  ('30000000-0000-0000-0000-000000ac0b01', '00000000-0000-0000-0000-00000000000e');
set session_replication_role = origin;
insert into public.balances (id, client_id, kind, amount, reason) values
  ('40000000-0000-0000-0000-000000ac0c01', '10000000-0000-0000-0000-000000ac0a01', 'late_fee', 22.60, 'test (20 + HST)');
-- Logins: the accountant's, and an unrelated one.
insert into auth.users (id, email, email_confirmed_at) values
  ('7e570000-0000-0000-0000-0000000ac0f1', 'Books@Example.ca', now()),
  ('7e570000-0000-0000-0000-0000000ac0f2', 'second@example.ca', now());

-- ---------- as Ellice: a visit, a gift card, link the login ----------
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
select public.close_with_payment('30000000-0000-0000-0000-000000ac0b01', '[{"amount": 120, "method": "debit"}]');
select public.staff_sell_gift_card(50, '10000000-0000-0000-0000-000000ac0a01', null, 'TEST friend', '[{"amount": 50, "method": "cash"}]');
select pg_temp.refused('a non-email is refused', $$select public.staff_set_accountant('not an email')$$);
delete from acct_r;
insert into acct_r select public.staff_set_accountant('Waiting@Example.ca');
select pg_temp.check('an email with no login yet is kept, waiting for her first sign-in',
  (select r->>'waiting' from acct_r) = 'waiting@example.ca' and (select r->>'email' from acct_r) is null);
reset role;
insert into auth.users (id, email) values ('7e570000-0000-0000-0000-0000000ac0f3', 'waiting@example.ca');
select pg_temp.check('not linked until the emailed code is confirmed',
  not exists (select 1 from public.staff where id = '7e570000-0000-0000-0000-0000000ac0f3'));
update auth.users set email_confirmed_at = now() where id = '7e570000-0000-0000-0000-0000000ac0f3';
select pg_temp.check('her first sign-in with an emailed code links her as the accountant',
  exists (select 1 from public.staff where id = '7e570000-0000-0000-0000-0000000ac0f3' and role = 'accountant' and not active));
insert into auth.users (id, email, email_confirmed_at) values ('7e570000-0000-0000-0000-0000000ac0f4', 'stranger@example.ca', now());
select pg_temp.check('any other new login is not linked',
  not exists (select 1 from public.staff where id = '7e570000-0000-0000-0000-0000000ac0f4'));
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
delete from acct_r;
select pg_temp.refused('a staff login cannot be turned into the accountant',
  $$select public.staff_set_accountant((select email from auth.users where id = '00000000-0000-0000-0000-00000000000e'))$$);
insert into acct_r select public.staff_set_accountant('  books@example.ca ');
select pg_temp.check('staff link an existing login straight away (email in any case); names on by default',
  (select r->>'email' from acct_r) = 'Books@Example.ca' and (select (r->>'names')::boolean from acct_r) = true);
reset role;
select pg_temp.check('linking a new email replaces the waiting one (one accountant at a time)',
  not exists (select 1 from public.staff where id = '7e570000-0000-0000-0000-0000000ac0f3'));
select pg_temp.check('the accountant row is look-only: not active, not bookable, called Accountant',
  exists (select 1 from public.staff where id = '7e570000-0000-0000-0000-0000000ac0f1' and role = 'accountant' and not active and display_name = 'Accountant'));
select pg_temp.check('the accountant has no services or hours',
  not exists (select 1 from public.service_staff where staff_id = '7e570000-0000-0000-0000-0000000ac0f1')
  and not exists (select 1 from public.staff_hours where staff_id = '7e570000-0000-0000-0000-0000000ac0f1'));
-- Even if someone ticks "active" by mistake, she is still not staff.
update public.staff set active = true where id = '7e570000-0000-0000-0000-0000000ac0f1';

-- ---------- as the accountant ----------
set request.jwt.claim.sub = '7e570000-0000-0000-0000-0000000ac0f1';
set role authenticated;
select pg_temp.check('accountant is never staff (even if marked active)', not private.is_staff());
select pg_temp.check('accountant is the accountant', private.is_accountant());
select pg_temp.check('accountant sees only her own staff row', (select count(*) from public.staff) = 1);
select pg_temp.check('accountant sees no clients, pets or visits',
  (select count(*) from public.clients) = 0 and (select count(*) from public.pets) = 0 and (select count(*) from public.appointments) = 0);
select pg_temp.check('accountant sees no payment, balance or gift card rows directly',
  (select count(*) from public.payments) = 0 and (select count(*) from public.balances) = 0 and (select count(*) from public.gift_cards) = 0);
select pg_temp.check('accountant sees no settings', (select count(*) from public.app_settings) = 0);
select pg_temp.refused('accountant cannot record a refund', $$select public.staff_refund((select null::uuid), 1, 'cash', 'x')$$);
select pg_temp.refused('accountant cannot link or remove logins', $$select public.staff_remove_accountant()$$);
select pg_temp.refused('accountant cannot read the accountant settings', $$select public.staff_accountant()$$);
select pg_temp.refused('accountant cannot sell a product', $$select public.staff_sell(null, 'x', '[]', '[]')$$);
delete from acct_r;
insert into acct_r select public.staff_money_report(private.local_date(now()) - 1, private.local_date(now()) + 1);
select pg_temp.check('accountant can open Reports', (select r ? 'sales' from acct_r));
select pg_temp.check('accountant: client and pet names shown by default',
  not (select (r->>'names_hidden')::boolean from acct_r)
  and exists (select 1 from acct_r, jsonb_array_elements(r->'payments') p where p->>'client' = 'TEST Ledgerkeeper' and p->>'pets' = 'TEST Abacus'));
select pg_temp.check('accountant: each payment also has a reference',
  exists (select 1 from acct_r, jsonb_array_elements(r->'payments') p where p->>'client_ref' = 'C-100000'));
select pg_temp.check('accountant: gift card codes show only the last 4',
  exists (select 1 from acct_r, jsonb_array_elements(r->'payments') p where p->>'gift_card' like '…____')
  and not exists (select 1 from acct_r, jsonb_array_elements(r->'payments') p where p->>'gift_card' like 'CZ-%'));
select pg_temp.check('accountant: no phone, email or address anywhere in the report',
  (select r::text not like '%905-555-7001%' and r::text not like '%acct@x.ca%' and r::text not like '%Main St%' from acct_r));
select pg_temp.check('period end: the gift card with money left is listed (code shortened)',
  exists (select 1 from acct_r, jsonb_array_elements(r->'period_end'->'gift_cards') g where (g->>'balance')::numeric = 50 and g->>'card' like '…____'));
select pg_temp.check('period end: the open fee is listed with reference and name',
  exists (select 1 from acct_r, jsonb_array_elements(r->'period_end'->'owing') o
           where o->>'client_ref' = 'C-100000' and o->>'client' = 'TEST Ledgerkeeper' and (o->>'amount')::numeric = 22.60));
select pg_temp.check('goodwill visit list is there', (select jsonb_typeof(r->'goodwill'->'visits') = 'array' from acct_r));

-- ---------- Ellice switches names off, then on, then removes the login ----------
reset role;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
insert into public.app_settings (key, value) values ('accountant_sees_names', 'false') on conflict (key) do update set value = excluded.value;
set request.jwt.claim.sub = '7e570000-0000-0000-0000-0000000ac0f1';
delete from acct_r;
insert into acct_r select public.staff_money_report(private.local_date(now()) - 1, private.local_date(now()) + 1);
select pg_temp.check('names switched off: no client or pet names, references only',
  (select (r->>'names_hidden')::boolean from acct_r)
  and not exists (select 1 from acct_r, jsonb_array_elements(r->'payments') p where p->>'client' is not null or p->>'pets' is not null)
  and exists (select 1 from acct_r, jsonb_array_elements(r->'payments') p where p->>'client_ref' = 'C-100000')
  and not exists (select 1 from acct_r, jsonb_array_elements(r->'period_end'->'owing') o where o->>'client' is not null));
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
update public.app_settings set value = 'true' where key = 'accountant_sees_names';
set request.jwt.claim.sub = '7e570000-0000-0000-0000-0000000ac0f1';
delete from acct_r;
insert into acct_r select public.staff_money_report(private.local_date(now()) - 1, private.local_date(now()) + 1);
select pg_temp.check('names switched on: the accountant sees client names',
  exists (select 1 from acct_r, jsonb_array_elements(r->'payments') p where p->>'client' = 'TEST Ledgerkeeper'));
select pg_temp.check('names switched on: still no settings or client rows for her',
  (select count(*) from public.clients) = 0 and (select count(*) from public.app_settings) = 0);
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
delete from acct_r;
insert into acct_r select public.staff_money_report(private.local_date(now()) - 1, private.local_date(now()) + 1);
select pg_temp.check('staff still see names and full gift card codes',
  exists (select 1 from acct_r, jsonb_array_elements(r->'payments') p where p->>'client' = 'TEST Ledgerkeeper')
  and exists (select 1 from acct_r, jsonb_array_elements(r->'payments') p where p->>'gift_card' like 'CZ-%')
  and not (select (r->>'names_hidden')::boolean from acct_r));
delete from acct_r;
insert into acct_r select public.staff_set_accountant('second@example.ca');
select pg_temp.check('linking another login replaces the first (one accountant at a time)',
  (select r->>'email' from acct_r) = 'second@example.ca');
delete from acct_r;
insert into acct_r select public.staff_remove_accountant();
select pg_temp.check('remove: no accountant login left, nothing waiting', (select r->>'email' is null and r->>'waiting' is null from acct_r));
set request.jwt.claim.sub = '7e570000-0000-0000-0000-0000000ac0f2';
select pg_temp.refused('a removed accountant cannot open Reports',
  $$select public.staff_money_report(private.local_date(now()) - 1, private.local_date(now()) + 1)$$);
reset role;
delete from public.app_settings where key in ('accountant_sees_names', 'accountant_email');
