-- Tests for the access rules and the scheduling, cancellation and checkout rules.
-- Run on a plain local Postgres after supabase_shim.sql and every migration.
-- Each check prints PASS or FAIL; the script stops on any unexpected error.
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
create or replace function pg_temp.expect_error(label text, stmt text, code text) returns void language plpgsql as $$
begin
  execute stmt;
  perform pg_temp.check(label, false);
exception when others then
  perform pg_temp.check(label || ' [' || sqlerrm || ']', sqlstate = code or sqlerrm = code);
end $$;

-- ---------- data (as the database owner) ----------
insert into auth.users values
  ('00000000-0000-0000-0000-00000000000e','ellice@test'),
  ('00000000-0000-0000-0000-00000000000a','shauntra@test'),
  ('00000000-0000-0000-0000-0000000000c1','c1@test'),
  ('00000000-0000-0000-0000-0000000000c2','c2@test');
insert into public.staff(id,display_name,role,receives_requests) values
  ('00000000-0000-0000-0000-00000000000e','Ellice','owner',true),
  ('00000000-0000-0000-0000-00000000000a','Shauntra','groomer',false);
insert into public.clients(id,first_name,auth_user_id) values
  ('10000000-0000-0000-0000-000000000001','Client One','00000000-0000-0000-0000-0000000000c1'),
  ('10000000-0000-0000-0000-000000000002','Client Two','00000000-0000-0000-0000-0000000000c2');
insert into public.pets(id,client_id,name,species) values
  ('20000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','Rex','dog'),
  ('20000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000002','Luna','cat');
insert into public.pet_care_notes(pet_id,kind,body) values ('20000000-0000-0000-0000-000000000001','groomer_note','private');
insert into public.client_reports(pet_id,body,status) values
  ('20000000-0000-0000-0000-000000000001','sent report','sent'),
  ('20000000-0000-0000-0000-000000000001','draft report','draft'),
  ('20000000-0000-0000-0000-000000000002','other client report','sent');
insert into public.services(name,species,base_price,planned_minutes) values ('Nail trim','any',25,10);

-- A: client 1 in 72h, B: client 1 in 36h, C: client 1 in 12h, D: client 2 in 72h (same time as A). All $100.
insert into public.appointments(id,client_id,starts_at,ends_at) values
  ('a0000000-0000-0000-0000-00000000000a','10000000-0000-0000-0000-000000000001',now()+interval '72 hours',now()+interval '73 hours'),
  ('a0000000-0000-0000-0000-00000000000b','10000000-0000-0000-0000-000000000001',now()+interval '36 hours',now()+interval '37 hours'),
  ('a0000000-0000-0000-0000-00000000000c','10000000-0000-0000-0000-000000000001',now()+interval '12 hours',now()+interval '13 hours'),
  ('a0000000-0000-0000-0000-00000000000d','10000000-0000-0000-0000-000000000002',now()+interval '72 hours',now()+interval '73 hours'),
  ('a0000000-0000-0000-0000-0000000000ee','10000000-0000-0000-0000-000000000002',now()-interval '3 hours',now()-interval '2 hours');
insert into public.appointment_items(appointment_id,quoted_price) select id, 100 from public.appointments;

-- ---------- 1. Double bookings ----------
insert into public.appointment_staff(appointment_id,staff_id) values ('a0000000-0000-0000-0000-00000000000a','00000000-0000-0000-0000-00000000000e');
select pg_temp.expect_error('double booking the same groomer is refused',
  $$insert into public.appointment_staff(appointment_id,staff_id) values ('a0000000-0000-0000-0000-00000000000d','00000000-0000-0000-0000-00000000000e')$$, '23P01');
insert into public.appointment_staff(appointment_id,staff_id) values ('a0000000-0000-0000-0000-00000000000d','00000000-0000-0000-0000-00000000000a');
select pg_temp.check('the other groomer can take the same time', true);
delete from public.appointment_staff where appointment_id = 'a0000000-0000-0000-0000-00000000000d';
update public.appointments set allow_overlap = true where id = 'a0000000-0000-0000-0000-00000000000d';
insert into public.appointment_staff(appointment_id,staff_id) values ('a0000000-0000-0000-0000-00000000000d','00000000-0000-0000-0000-00000000000e');
select pg_temp.check('nail-day overlap is allowed when marked', true);
select pg_temp.expect_error('un-marking an overlap that clashes is refused',
  $$update public.appointments set allow_overlap = false where id = 'a0000000-0000-0000-0000-00000000000d'$$, '23P01');
insert into public.appointment_staff(appointment_id,staff_id) values ('a0000000-0000-0000-0000-00000000000b','00000000-0000-0000-0000-00000000000e');
select pg_temp.expect_error('moving an appointment onto a booked time is refused',
  $$update public.appointments set starts_at = now()+interval '72 hours', ends_at = now()+interval '73 hours' where id = 'a0000000-0000-0000-0000-00000000000b'$$, '23P01');

-- ---------- 2. Booking year ----------
select pg_temp.check('March 1 2026 is in booking year 2026-27', public.booking_year_label('2026-03-01 10:00 America/Toronto') = '2026-27');
select pg_temp.check('Feb 28 2027 is in booking year 2026-27', public.booking_year_label('2027-02-28 10:00 America/Toronto') = '2026-27');
select pg_temp.check('Feb 28 2026 is in booking year 2025-26', public.booking_year_label('2026-02-28 23:30 America/Toronto') = '2025-26');

-- ---------- as client 1 ----------
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000c1',false);
select pg_temp.check('client reads no client rows straight from the table (the site functions serve their details)', (select count(*) from public.clients) = 0);
select pg_temp.check('client sees no staff notes', (select count(*) from public.pet_care_notes) = 0);
select pg_temp.check('client reads no report rows straight from the table (the site serves sent ones)', (select count(*) from public.client_reports) = 0);
select pg_temp.check('client sees no staff list', (select count(*) from public.staff) = 0);
select pg_temp.check('client sees the service menu (active services only)', (select count(*) from public.services) = 94   -- 113: the up-to-8-week nail plan is retired; SH-25: +Touch-Up Visit; SH-27: +3 add-ons; Dec 20: +2 matting removal lines, +Spa Upgrade (Large or Heavy Coat); Dec 20: +18 therapy lines, +Take-Home Skin Kit; simpler menu: -3 visit, -3 Extra Care, -3 Recovery Finish (switched off); +3 Skin Therapy Visit back on
  and not exists (select 1 from public.services where not active));

-- Cancellation fees
select pg_temp.check('72h notice: free', (select fee_percent = 0 and fee_amount = 0 from public.cancellation_preview('a0000000-0000-0000-0000-00000000000a')));
select pg_temp.check('36h notice: 50% = $50 + HST = $56.50', (select fee_percent = 50 and fee_amount = 56.50 from public.cancellation_preview('a0000000-0000-0000-0000-00000000000b')));
select pg_temp.check('12h notice: 100% = $100 + HST = $113', (select fee_percent = 100 and fee_amount = 113 from public.cancellation_preview('a0000000-0000-0000-0000-00000000000c')));
select pg_temp.expect_error('client cannot preview another client''s appointment',
  $$select * from public.cancellation_preview('a0000000-0000-0000-0000-00000000000d')$$, '42501');
select pg_temp.expect_error('a fee the client did not see is refused',
  $$select public.cancel_appointment('a0000000-0000-0000-0000-00000000000b', 0)$$, 'fee_changed');
select pg_temp.check('cancelling with 36h notice records $56.50', public.cancel_appointment('a0000000-0000-0000-0000-00000000000b', 56.50, 'sick dog') = 56.50);
select pg_temp.check('client sees their $56.50 balance', (select count(*) = 1 and sum(amount) = 56.50 from public.balances));
reset role;  -- clients no longer read the appointments table directly
select pg_temp.check('appointment shows cancelled', (select status = 'cancelled' from public.appointments where id = 'a0000000-0000-0000-0000-00000000000b'));
set role authenticated;
select pg_temp.check('free cancel records no fee', public.cancel_appointment('a0000000-0000-0000-0000-00000000000a', 0) = 0);
select pg_temp.check('still only one balance', (select count(*) = 1 from public.balances));
select pg_temp.expect_error('client cannot mark a no-show',
  $$select public.mark_no_show('a0000000-0000-0000-0000-00000000000c')$$, '42501');
select pg_temp.expect_error('client cannot close an appointment',
  $$select public.close_appointment('a0000000-0000-0000-0000-00000000000c', '[]'::jsonb)$$, '42501');
select pg_temp.rows_changed('client cannot waive their own balance',
  $$update public.balances set status = 'waived'$$, 0);

-- ---------- as Shauntra ----------
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-00000000000a',false);
insert into public.appointments(id,client_id,starts_at,ends_at) values
  ('a0000000-0000-0000-0000-0000000000ff','10000000-0000-0000-0000-000000000002',now()+interval '36 hours',now()+interval '37 hours');
insert into public.appointment_staff(appointment_id,staff_id) values ('a0000000-0000-0000-0000-0000000000ff','00000000-0000-0000-0000-00000000000e');
select pg_temp.check('a cancelled appointment frees the time for a new booking', true);
select pg_temp.check('staff see every client', (select count(*) from public.clients) = 2);
select pg_temp.check('staff see every report, drafts included', (select count(*) from public.client_reports) = 3);
select pg_temp.rows_changed('staff can waive a fee',
  $$update public.balances set status = 'waived', resolved_at = now()$$, 1);
select pg_temp.check('no-show records 100% + HST', public.mark_no_show('a0000000-0000-0000-0000-00000000000c') = 113);
select pg_temp.check('finished-but-not-closed list shows the past appointment', (select count(*) = 1 from public.unclosed_appointments));
select pg_temp.check('checkout records two payments totalling $100',
  public.close_appointment('a0000000-0000-0000-0000-0000000000ee', '[{"amount": 80, "method": "debit"}, {"amount": 20, "method": "cash"}]') = 100);
select pg_temp.check('closed appointment leaves the unclosed list', (select count(*) = 0 from public.unclosed_appointments));
select pg_temp.rows_changed('Shauntra cannot make herself owner',
  $$update public.staff set role = 'owner' where id = '00000000-0000-0000-0000-00000000000a'$$, 0);

-- ---------- visitor ----------
reset role;
set role anon;
select pg_temp.expect_error('visitors are refused', $$select count(*) from public.clients$$, '42501');
select pg_temp.expect_error('visitors cannot preview a cancellation',
  $$select * from public.cancellation_preview('a0000000-0000-0000-0000-00000000000a')$$, '42501');
reset role;

-- Fable round 3, L1 (Dec 20): a "told us" time in the future counts as now.
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('L1: a future "told us" time never cuts the notice',
  (select told_at <= now() + interval '1 second' from public.cancellation_preview(
     (select id from public.appointments where status = 'booked' and starts_at > now() order by starts_at limit 1), now() + interval '30 hours')));
reset request.jwt.claim.sub;
