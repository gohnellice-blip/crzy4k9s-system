-- Tests: fees can be cleared: cash-out adds them to the bill, Mark paid, Waive (paste-in 100).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, email, address, link_code) values
  ('10000000-0000-0000-0000-000000100a01', 'TEST Feeby', '905-555-1001', 'f@x.ca', '1 Main St, Holland Landing ON L9N 1A1', 'FEEBY10001');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-000000100a01', '10000000-0000-0000-0000-000000100a01', 'Feeby', 'dog');
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-000000100b01', '10000000-0000-0000-0000-000000100a01', now() - interval '20 days', now() - interval '20 days' + interval '1 hour', 'cancelled', true),
  ('30000000-0000-0000-0000-000000100b02', '10000000-0000-0000-0000-000000100a01', now() + interval '2 hours', now() + interval '3 hours', 'booked', true);
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values
  ('30000000-0000-0000-0000-000000100b01', '20000000-0000-0000-0000-000000100a01', 'Full groom', 100),
  ('30000000-0000-0000-0000-000000100b02', '20000000-0000-0000-0000-000000100a01', 'Full groom', 100);
insert into public.appointment_staff (appointment_id, staff_id) values
  ('30000000-0000-0000-0000-000000100b02', '00000000-0000-0000-0000-00000000000e');
set session_replication_role = origin;
insert into public.balances (id, client_id, appointment_id, kind, amount, reason) values
  ('40000000-0000-0000-0000-000000100c01', '10000000-0000-0000-0000-000000100a01', '30000000-0000-0000-0000-000000100b01', 'cancellation_fee', 50, 'test'),
  ('40000000-0000-0000-0000-000000100c02', '10000000-0000-0000-0000-000000100a01', '30000000-0000-0000-0000-000000100b01', 'no_show_fee', 100, 'test'),
  ('40000000-0000-0000-0000-000000100c03', '10000000-0000-0000-0000-000000100a01', '30000000-0000-0000-0000-000000100b01', 'late_fee', 20, 'test');

select pg_temp.check('100a: the "ready" total is the visit with HST plus the fees as-is ($113 + $170 = $283)',
  private.text_fill('ready', '30000000-0000-0000-0000-000000100b02', '10000000-0000-0000-0000-000000100a01') like '%Total: $283.00%');

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
create temp table t100 (label text, ok boolean);
do $$ begin
  begin perform public.staff_fee_paid('40000000-0000-0000-0000-000000100c02', 'cheque'); insert into t100 values ('b', false);
  exception when others then insert into t100 values ('b', sqlerrm = 'bad_method'); end;
  begin perform public.staff_fee_waive('40000000-0000-0000-0000-000000100c03', ' '); insert into t100 values ('c', false);
  exception when others then insert into t100 values ('c', sqlerrm = 'reason_needed'); end;
end $$;
select pg_temp.check('100b: Mark paid takes only e-Transfer, debit, credit or cash (a cheque is refused)', (select ok from t100 where label = 'b'));
select pg_temp.check('100c: Waive needs a reason', (select ok from t100 where label = 'c'));
select public.staff_fee_paid('40000000-0000-0000-0000-000000100c02', 'etransfer');
select public.staff_fee_waive('40000000-0000-0000-0000-000000100c03', 'Goodwill');
-- Cash out with the late-cancel fee ticked.
select public.close_with_payment('30000000-0000-0000-0000-000000100b02', '[{"amount": 163, "method": "debit"}]',
  array['40000000-0000-0000-0000-000000100c01']::uuid[]);
reset role;
reset request.jwt.claim.sub;
select pg_temp.check('100d: Mark paid clears the no-show fee, with how it was paid',
  (select status = 'paid' and paid_method = 'etransfer' and resolved_at is not null from public.balances where id = '40000000-0000-0000-0000-000000100c02'));
select pg_temp.check('100e: Waive clears the late fee and keeps the reason',
  (select status = 'waived' and reason like '%Waived: Goodwill' from public.balances where id = '40000000-0000-0000-0000-000000100c03'));
select pg_temp.check('100f: a ticked fee is added to the visit at cash out (cleared, linked to that visit)',
  (select status = 'applied' and applied_to = '30000000-0000-0000-0000-000000100b02' from public.balances where id = '40000000-0000-0000-0000-000000100c01'));
select pg_temp.check('100g: nothing owing afterwards, and the visit is closed',
  not exists (select 1 from public.balances where client_id = '10000000-0000-0000-0000-000000100a01' and status = 'open')
  and (select status = 'done' from public.appointments where id = '30000000-0000-0000-0000-000000100b02'));
