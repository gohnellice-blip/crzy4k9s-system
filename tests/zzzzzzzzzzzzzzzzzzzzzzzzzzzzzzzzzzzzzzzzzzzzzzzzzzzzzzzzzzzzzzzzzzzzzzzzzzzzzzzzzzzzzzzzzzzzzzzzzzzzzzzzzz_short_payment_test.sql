-- Tests: a short payment at Cash out can be left owing, and collecting it later does not count HST twice.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, link_code, is_test) values
  ('43100000-0000-0000-0000-0000000000c1', 'TEST Short Pay', '905-555-0432', 'SHORTPAY23', true);
insert into public.appointments (id, client_id, starts_at, ends_at, status, source) values
  ('43100000-0000-0000-0000-0000000000a1', '43100000-0000-0000-0000-0000000000c1', now() - interval '2 hours', now() - interval '1 hour', 'booked', 'staff'),
  ('43100000-0000-0000-0000-0000000000a2', '43100000-0000-0000-0000-0000000000c1', now() - interval '50 minutes', now() - interval '10 minutes', 'booked', 'staff'),
  ('43100000-0000-0000-0000-0000000000a3', '43100000-0000-0000-0000-0000000000c1', now() - interval '9 minutes', now() - interval '1 minutes', 'booked', 'staff');
insert into public.appointment_items (appointment_id, description, quoted_price) values
  ('43100000-0000-0000-0000-0000000000a1', 'Full groom', 100), ('43100000-0000-0000-0000-0000000000a2', 'Full groom', 100),
  ('43100000-0000-0000-0000-0000000000a3', 'Full groom', 100);

set request.jwt.claim.sub = '43100000-0000-0000-0000-0000000000c9';
set role authenticated;
do $$ begin
  perform public.close_with_payment_owing('43100000-0000-0000-0000-0000000000a1', '[{"amount": 100, "method": "debit"}]');
  raise notice 'FAIL SP2 a: someone who is not staff is refused';
exception when others then raise notice 'PASS SP2 a: someone who is not staff is refused'; end $$;
reset role;

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
set role authenticated;
select pg_temp.check('SP2 b: $100 on a $113 bill, left owing: the answer says $13.00 is owing',
  (public.close_with_payment_owing('43100000-0000-0000-0000-0000000000a1', '[{"amount": 100, "method": "debit"}]') ->> 'owing')::numeric = 13.00);
reset role;
select pg_temp.check('SP2 c: one open $13.00 balance, marked as the unpaid part of that visit, in plain words',
  (select count(*) = 1 and min(amount) = 13.00 and bool_and(unpaid_of = '43100000-0000-0000-0000-0000000000a1' and kind = 'other')
          and bool_and(reason like 'Unpaid part of the visit on %: paid $100.00 of $113.00')
     from public.balances where client_id = '43100000-0000-0000-0000-0000000000c1' and status = 'open'));
select pg_temp.check('SP2 d: the visit keeps its full sale and HST on the day ($100 services, $13 HST)',
  (select sum(services) = 100 and sum(hst) = 13 from public.payments where appointment_id = '43100000-0000-0000-0000-0000000000a1'));

set role authenticated;
select pg_temp.check('SP2 e: next visit, the $13 is ticked and $126 paid: nothing new is owing',
  (public.close_with_payment_owing('43100000-0000-0000-0000-0000000000a2', '[{"amount": 126, "method": "debit"}]',
     array(select id from public.balances where client_id = '43100000-0000-0000-0000-0000000000c1' and status = 'open')) ->> 'owing')::numeric = 0);
reset role;
select pg_temp.check('SP2 f: collecting the unpaid part counts $13 as money in but no HST a second time',
  (select sum(services) = 100 and sum(fees) = 13 and sum(hst) = 13 and sum(tip) = 0 from public.payments where appointment_id = '43100000-0000-0000-0000-0000000000a2')
  and not exists (select 1 from public.balances where client_id = '43100000-0000-0000-0000-0000000000c1' and status = 'open'));

set role authenticated;
select pg_temp.check('SP2 g: paid in full with a typed tip: nothing owing, the tip is not mistaken for a shortfall',
  (public.close_with_payment_owing('43100000-0000-0000-0000-0000000000a3', '[{"amount": 123, "method": "debit", "tip": 10}]') ->> 'owing')::numeric = 0);
reset role;
reset request.jwt.claim.sub;
