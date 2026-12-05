-- Tests: e-Transfers close visits by themselves; To close tools; backlog clean-up.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, last_name, phone, link_code) values
  ('10000000-0000-0000-0000-0000000ec001', 'Dana', 'Morrow', '905-555-0301', 'DANAMORRO2'),
  ('10000000-0000-0000-0000-0000000ec002', 'Bea', 'Carver', '905-555-0302', 'BEACARVER2'),
  ('10000000-0000-0000-0000-0000000ec003', 'Sam', 'Lane', '905-555-0303', 'SAMLANESA2'),
  ('10000000-0000-0000-0000-0000000ec004', 'Amy', 'Lane', '905-555-0304', 'AMYLANEAM2');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-0000000ec001', '10000000-0000-0000-0000-0000000ec001', 'Biscuit', 'dog'),
  ('20000000-0000-0000-0000-0000000ec002', '10000000-0000-0000-0000-0000000ec002', 'Rocket', 'dog'),
  ('20000000-0000-0000-0000-0000000ec003', '10000000-0000-0000-0000-0000000ec003', 'Pepper', 'dog'),
  ('20000000-0000-0000-0000-0000000ec004', '10000000-0000-0000-0000-0000000ec004', 'Juno', 'dog');
insert into public.appointments (id, client_id, starts_at, ends_at, status, source, allow_overlap) values
  ('30000000-0000-0000-0000-0000000ec001', '10000000-0000-0000-0000-0000000ec001', now() - interval '3 days', now() - interval '3 days' + interval '2 hours', 'booked', 'staff', true),
  ('30000000-0000-0000-0000-0000000ec002', '10000000-0000-0000-0000-0000000ec002', now() - interval '2 days', now() - interval '2 days' + interval '2 hours', 'booked', 'staff', true),
  ('30000000-0000-0000-0000-0000000ec003', '10000000-0000-0000-0000-0000000ec003', now() - interval '2 days', now() - interval '2 days' + interval '2 hours', 'booked', 'staff', true),
  ('30000000-0000-0000-0000-0000000ec004', '10000000-0000-0000-0000-0000000ec004', now() - interval '2 days', now() - interval '2 days' + interval '2 hours', 'booked', 'staff', true),
  ('30000000-0000-0000-0000-0000000ec005', '10000000-0000-0000-0000-0000000ec001', now() - interval '40 days', now() - interval '40 days' + interval '2 hours', 'booked', 'daysmart', true),
  ('30000000-0000-0000-0000-0000000ec006', '10000000-0000-0000-0000-0000000ec002', now() - interval '45 days', now() - interval '45 days' + interval '2 hours', 'booked', 'daysmart', true);
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values
  ('30000000-0000-0000-0000-0000000ec001', '20000000-0000-0000-0000-0000000ec001', 'Full groom', 159.99),
  ('30000000-0000-0000-0000-0000000ec002', '20000000-0000-0000-0000-0000000ec002', 'Full groom', 282),
  ('30000000-0000-0000-0000-0000000ec003', '20000000-0000-0000-0000-0000000ec003', 'Full groom', 209.99),
  ('30000000-0000-0000-0000-0000000ec004', '20000000-0000-0000-0000-0000000ec004', 'Full groom', 209.99),
  ('30000000-0000-0000-0000-0000000ec005', '20000000-0000-0000-0000-0000000ec001', 'Full groom', 159.99),
  ('30000000-0000-0000-0000-0000000ec006', '20000000-0000-0000-0000-0000000ec002', 'Full groom', 282);

select pg_temp.check('a visit that happened but is not closed counts for catch-up timing',
  private.days_late_for('20000000-0000-0000-0000-0000000ec001', private.local_date(now())) = 0);

create temp table secret as select value from private.settings where key = 'etransfer_secret';
grant select on secret to anon;
set role anon;
do $$ begin
  perform public.etransfers_incoming('wrong', '[]'::jsonb);
  raise notice 'FAIL a wrong secret is refused';
exception when others then raise notice 'PASS a wrong secret is refused';
end $$;
select public.etransfers_incoming((select value from secret), jsonb_build_array(
  jsonb_build_object('id', 'm1', 'at', now() - interval '2 days', 'amount', 200.79, 'sender', 'DANA E MORROW'),
  jsonb_build_object('id', 'm2', 'at', now() - interval '1 day', 'amount', 330.00, 'sender', 'DAN P CARVER'),
  jsonb_build_object('id', 'm3', 'at', now() - interval '1 day', 'amount', 237.29, 'sender', 'S LANE'),
  jsonb_build_object('id', 'm4', 'at', now() - interval '1 day', 'amount', 60.00, 'sender', 'Bea'),
  jsonb_build_object('id', 'm1', 'at', now() - interval '2 days', 'amount', 200.79, 'sender', 'DANA E MORROW')));
reset role;
select pg_temp.check('an e-Transfer with a tip closes the right visit as paid by e-Transfer and notes the tip',
  (select status = 'done' from public.appointments where id = '30000000-0000-0000-0000-0000000ec001')
  and exists (select 1 from public.payments where appointment_id = '30000000-0000-0000-0000-0000000ec001' and method = 'etransfer'
              and amount = 200.79 and note like '%includes $20.00 tip%')
  and (select status = 'matched' and tip = 20.00 from public.etransfers where id = 'm1'));
select pg_temp.check('a partner paying (same last name) matches, and the name is remembered',
  (select status = 'done' from public.appointments where id = '30000000-0000-0000-0000-0000000ec002')
  and (select 'DAN P CARVER' = any (payer_names) from public.clients where id = '10000000-0000-0000-0000-0000000ec002'));
select pg_temp.check('two clients with the same last name: nothing is guessed, it waits to be checked',
  (select status = 'check' and note like 'More than one client%' from public.etransfers where id = 'm3')
  and (select status = 'booked' from public.appointments where id = '30000000-0000-0000-0000-0000000ec003'));
select pg_temp.check('a first name only, or the wrong amount: waits to be checked',
  (select status = 'check' from public.etransfers where id = 'm4'));
select pg_temp.check('the same email sent twice is kept once', (select count(*) = 1 from public.etransfers where id = 'm1'));

set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';  -- Ellice
select public.staff_etransfer_assign('m3', '30000000-0000-0000-0000-0000000ec004');
select public.staff_etransfer_ignore('m4', 'Deposit');
select public.staff_didnt_happen('30000000-0000-0000-0000-0000000ec003');
select pg_temp.check('staff can match an e-Transfer by hand, ignore one, and mark a visit that never happened',
  (select status = 'done' from public.appointments where id = '30000000-0000-0000-0000-0000000ec004')
  and (select 'S LANE' = any (payer_names) from public.clients where id = '10000000-0000-0000-0000-0000000ec004')
  and (select status = 'ignored' from public.etransfers where id = 'm4')
  and (select status = 'cancelled' and cancel_reason like 'Didn''t happen%' from public.appointments where id = '30000000-0000-0000-0000-0000000ec003'));
select public.staff_close_backlog(private.local_date(now()) - 30);
select pg_temp.check('backlog clean-up closes old DaySmart visits only, as paid outside the system',
  (select status = 'cancelled' from public.appointments where id = '30000000-0000-0000-0000-0000000ec003')
  and (select bool_and(p.method = 'other' and p.note like 'Backlog clean-up%') from public.payments p
        where p.appointment_id in ('30000000-0000-0000-0000-0000000ec005', '30000000-0000-0000-0000-0000000ec006')));
reset role;
select pg_temp.check('the public website cannot read e-Transfers or the secret',
  not has_table_privilege('anon', 'public.etransfers', 'select') and not has_table_privilege('anon', 'private.settings', 'select'));
