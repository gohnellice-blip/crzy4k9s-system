-- Tests: fees explained + VIP reliability (paste-in 93).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
-- Two VIP clients (6 on-schedule visits each) and one regular client.
insert into public.clients (id, first_name, phone, email, address, link_code) values
  ('10000000-0000-0000-0000-0000000093a1', 'TEST Vippy', '905-555-0931', 'v1@x.ca', '1 Main St, Holland Landing ON L9N 1A1', 'VIPPY93001'),
  ('10000000-0000-0000-0000-0000000093a2', 'TEST Mover', '905-555-0932', 'v2@x.ca', '2 Main St, Holland Landing ON L9N 1A1', 'VIPPY93002'),
  ('10000000-0000-0000-0000-0000000093a3', 'TEST Plain', '905-555-0933', 'v3@x.ca', '3 Main St, Holland Landing ON L9N 1A1', 'VIPPY93003');
-- The one-time courtesy (first short-notice change in 12 months) is already used by these clients,
-- so the checks below still test the fee rules themselves.
insert into public.appointments (client_id, starts_at, ends_at, status, source, allow_overlap)
select c, now() - interval '90 days', now() - interval '90 days' + interval '1 hour', 'cancelled', 'staff', true
  from unnest(array['10000000-0000-0000-0000-0000000093a1', '10000000-0000-0000-0000-0000000093a2', '10000000-0000-0000-0000-0000000093a3']::uuid[]) c;
insert into public.visit_changes (appointment_id, client_id, kind, at, notice_hours, source)
select a.id, a.client_id, 'moved', now() - interval '92 days', 10, 'staff' from public.appointments a
 where a.client_id = any(array['10000000-0000-0000-0000-0000000093a1', '10000000-0000-0000-0000-0000000093a2', '10000000-0000-0000-0000-0000000093a3']::uuid[]) and a.status = 'cancelled' and a.source = 'staff' and a.starts_at < now() - interval '80 days';
insert into public.balances (client_id, appointment_id, kind, amount, status, reason, resolved_at)
select a.client_id, a.id, 'cancellation_fee', 1, 'waived', 'One-time courtesy: used earlier (test set-up)', now() from public.appointments a
 where a.client_id = any(array['10000000-0000-0000-0000-0000000093a1', '10000000-0000-0000-0000-0000000093a2', '10000000-0000-0000-0000-0000000093a3']::uuid[]) and a.status = 'cancelled' and a.source = 'staff' and a.starts_at < now() - interval '80 days';
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-0000000093a1', '10000000-0000-0000-0000-0000000093a1', 'Ninety', 'dog'),
  ('20000000-0000-0000-0000-0000000093a2', '10000000-0000-0000-0000-0000000093a2', 'Three', 'dog'),
  ('20000000-0000-0000-0000-0000000093a3', '10000000-0000-0000-0000-0000000093a3', 'Plain', 'dog');
set session_replication_role = replica;   -- plain test rows: skip booking rules and texts
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap)
select ('30000000-0000-0000-0000-0000000093' || c || k)::uuid, ('10000000-0000-0000-0000-0000000093a' || c)::uuid,
       now() - (42 * k || ' days')::interval, now() - (42 * k || ' days')::interval + interval '30 minutes', 'done', true
  from generate_series(1, 2) c, generate_series(1, 6) k;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-0000000093b1', '10000000-0000-0000-0000-0000000093a1', now() + interval '20 hours', now() + interval '20 hours 30 minutes', 'booked', true),
  ('30000000-0000-0000-0000-0000000093b2', '10000000-0000-0000-0000-0000000093a1', now() + interval '30 hours', now() + interval '30 hours 30 minutes', 'booked', true),
  ('30000000-0000-0000-0000-0000000093b3', '10000000-0000-0000-0000-0000000093a2', now() + interval '20 hours', now() + interval '20 hours 30 minutes', 'booked', true),
  ('30000000-0000-0000-0000-0000000093b4', '10000000-0000-0000-0000-0000000093a2', now() + interval '10 days', now() + interval '10 days 30 minutes', 'booked', true),
  ('30000000-0000-0000-0000-0000000093b5', '10000000-0000-0000-0000-0000000093a3', now() + interval '20 hours', now() + interval '20 hours 30 minutes', 'booked', true);
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price)
select a.id, ('20000000-0000-0000-0000-0000000093a' || right(a.client_id::text, 1))::uuid, 'Nails', 25
  from public.appointments a where a.client_id::text like '10000000-0000-0000-0000-0000000093a_';
insert into public.appointment_staff (appointment_id, staff_id)
select id, '00000000-0000-0000-0000-00000000000e' from public.appointments where client_id::text like '10000000-0000-0000-0000-0000000093a_';
set session_replication_role = origin;
select pg_temp.check('93 set-up: the two test clients are VIPs with their pass ready',
  (private.client_rewards('10000000-0000-0000-0000-0000000093a1') ->> 'pass_ready')::boolean
  and (private.client_rewards('10000000-0000-0000-0000-0000000093a2') ->> 'pass_ready')::boolean);

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
-- The reason line says exactly why there's no fee.
create temp table p93 as select * from public.cancellation_preview('30000000-0000-0000-0000-0000000093b1');
select pg_temp.check('93a: under 24 h with the VIP pass: $0, full fee shown, reason says the pass covers it',
  (select fee_amount = 0 and full_fee = 28.25 and policy_percent = 100 and pass_available
          and reason like '% h notice: under 24 h = 100% of $25.00 = $25.00 + HST = $28.25. VIP life happens pass (unused this year) covers it: $0.' from p93));
-- "Charge the fee instead": staff can skip the pass; the fee is charged and the pass stays unused.
select public.cancel_appointment('30000000-0000-0000-0000-0000000093b1', 28.25, 'Test: charge instead', null, false);
select pg_temp.check('93b: "Charge the fee instead" records the full fee and says the pass wasn''t used',
  exists (select 1 from public.balances where appointment_id = '30000000-0000-0000-0000-0000000093b1' and status = 'open'
           and amount = 28.25 and reason like '%VIP pass not used%'));
reset role;
select pg_temp.check('93c: a late cancel that was charged breaks the VIP streak',
  not (private.client_rewards('10000000-0000-0000-0000-0000000093a1') ->> 'member')::boolean
  and private.client_rewards('10000000-0000-0000-0000-0000000093a1') ->> 'reset_by' = 'late_change');

-- Client 2: a late cancel covered by the pass keeps the streak; a late move breaks it; "We asked for this" undoes that.
set role authenticated;
select public.cancel_appointment('30000000-0000-0000-0000-0000000093b3', 0, 'Test: pass', null);
reset role;
select pg_temp.check('93d: a late cancel covered by the VIP pass is waived and keeps the streak',
  exists (select 1 from public.balances where appointment_id = '30000000-0000-0000-0000-0000000093b3' and status = 'waived')
  and (private.client_rewards('10000000-0000-0000-0000-0000000093a2') ->> 'member')::boolean);
set role authenticated;
update public.appointments set starts_at = starts_at + interval '1 day', ends_at = ends_at + interval '1 day'
 where id = '30000000-0000-0000-0000-0000000093b4';
reset role;
select pg_temp.check('93e: a move made 48 h+ ahead doesn''t count',
  (private.client_rewards('10000000-0000-0000-0000-0000000093a2') ->> 'member')::boolean);
set role authenticated;
update public.appointments set starts_at = now() + interval '40 hours', ends_at = now() + interval '40 hours 30 minutes'
 where id = '30000000-0000-0000-0000-0000000093b4';
update public.appointments set starts_at = now() + interval '50 hours', ends_at = now() + interval '50 hours 30 minutes'
 where id = '30000000-0000-0000-0000-0000000093b4';
reset role;
select pg_temp.check('93f: a move made with under 48 h notice breaks the streak',
  not (private.client_rewards('10000000-0000-0000-0000-0000000093a2') ->> 'member')::boolean);
set role authenticated;
select public.staff_change_ours(id, true) from public.visit_changes
 where appointment_id = '30000000-0000-0000-0000-0000000093b4' and kind = 'moved' and notice_hours < 48;
reset role;
select pg_temp.check('93g: "We asked for this" on that move gives the streak back',
  (private.client_rewards('10000000-0000-0000-0000-0000000093a2') ->> 'member')::boolean);

-- Plain client: the reason line works without VIP; 24–48 h band; no-show preview.
set role authenticated;
update public.appointments set starts_at = now() + interval '30 hours', ends_at = now() + interval '30 hours 30 minutes'
 where id = '30000000-0000-0000-0000-0000000093b5';
select pg_temp.check('93h: 24 to 48 h = 50%, said plainly',
  (select fee_amount = 14.13 and not pass_available and reason like '% h notice: 24 to 48 h = 50% of $25.00 = $12.50 + HST = $14.13.'
     from public.cancellation_preview('30000000-0000-0000-0000-0000000093b5')));
select pg_temp.check('93i: no-show preview gives the same kind of reason',
  public.no_show_preview('30000000-0000-0000-0000-0000000093b5') ->> 'reason' = 'No-show: 100% of $25.00 + HST = $28.25.');
select pg_temp.check('93j: the old way of cancelling (no pass choice) still works',
  public.cancel_appointment('30000000-0000-0000-0000-0000000093b5', 14.13, 'Test plain') = 14.13);
reset role;
reset request.jwt.claim.sub;
-- Visitors can't preview a no-show.
set role anon;
do $$ begin perform public.no_show_preview('30000000-0000-0000-0000-0000000093b2'); raise notice 'FAIL 93k: visitors cannot preview a no-show';
exception when others then raise notice 'PASS 93k: visitors cannot preview a no-show'; end $$;
reset role;
-- Tidy up the test clients' fees so other tests' totals aren't affected.
delete from public.balances where client_id::text like '10000000-0000-0000-0000-0000000093a_';
