-- Tests: "No fee this time" (cancel and no-show) and "We are cancelling".
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, last_name, phone) values ('49100000-0000-0000-0000-0000000000c1', 'TEST', 'Kindness', '+19055550191');
insert into public.pets (id, client_id, name, species) values ('49100000-0000-0000-0000-0000000000d1', '49100000-0000-0000-0000-0000000000c1', 'TEST Clover', 'dog');
insert into public.appointments (id, client_id, starts_at, ends_at, status, source, allow_overlap) values
  ('49100000-0000-0000-0000-0000000000a0', '49100000-0000-0000-0000-0000000000c1', now() - interval '40 days', now() - interval '40 days' + interval '2 hours', 'done', 'staff', true),
  ('49100000-0000-0000-0000-0000000000a1', '49100000-0000-0000-0000-0000000000c1', now() + interval '10 hours', now() + interval '12 hours', 'booked', 'staff', true),
  ('49100000-0000-0000-0000-0000000000a2', '49100000-0000-0000-0000-0000000000c1', now() + interval '1 day', now() + interval '1 day 2 hours', 'booked', 'staff', true),
  ('49100000-0000-0000-0000-0000000000a3', '49100000-0000-0000-0000-0000000000c1', now() + interval '2 hours', now() + interval '4 hours', 'booked', 'staff', true);
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values
  ('49100000-0000-0000-0000-0000000000a0', '49100000-0000-0000-0000-0000000000d1', 'Full Service', 100),
  ('49100000-0000-0000-0000-0000000000a1', '49100000-0000-0000-0000-0000000000d1', 'Full Service', 100),
  ('49100000-0000-0000-0000-0000000000a2', '49100000-0000-0000-0000-0000000000d1', 'Full Service', 100),
  ('49100000-0000-0000-0000-0000000000a3', '49100000-0000-0000-0000-0000000000d1', 'Full Service', 100);
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
do $$ declare m text; n int; begin
  begin perform public.staff_cancel_no_fee('49100000-0000-0000-0000-0000000000a1', '  '); m := 'no error';
  exception when others then m := sqlerrm; end;
  perform pg_temp.check('NF a: "No fee this time" needs a reason (' || m || ')', m = 'reason_needed');
  perform public.staff_cancel_no_fee('49100000-0000-0000-0000-0000000000a1', 'Pet''s health or surgery');
  perform pg_temp.check('NF b: the visit is cancelled',
    (select status from public.appointments where id = '49100000-0000-0000-0000-0000000000a1') = 'cancelled');
  select count(*) into n from public.balances where appointment_id = '49100000-0000-0000-0000-0000000000a1' and status = 'open';
  perform pg_temp.check('NF c: nothing is owing', n = 0);
  perform pg_temp.check('NF d: the fee that would have applied is saved as waived, with the reason',
    exists (select 1 from public.balances where appointment_id = '49100000-0000-0000-0000-0000000000a1' and status = 'waived'
             and amount = 113 and reason like 'No fee this time: Pet''s health or surgery%100% would have applied%'));

  perform public.staff_cancel_by_us('49100000-0000-0000-0000-0000000000a2', 'groomer ill');
  perform pg_temp.check('NF e: "We are cancelling" leaves no fee of any kind',
    not exists (select 1 from public.balances where appointment_id = '49100000-0000-0000-0000-0000000000a2'));
  perform pg_temp.check('NF f: it is recorded as the salon''s doing',
    exists (select 1 from public.visit_changes where appointment_id = '49100000-0000-0000-0000-0000000000a2' and kind = 'cancelled' and salon_asked));

  perform public.staff_no_show_no_fee('49100000-0000-0000-0000-0000000000a3', 'Family emergency');
  perform pg_temp.check('NF g: a no-show with no fee is a no-show with a waived fee and nothing owing',
    (select status from public.appointments where id = '49100000-0000-0000-0000-0000000000a3') = 'no_show'
    and exists (select 1 from public.balances where appointment_id = '49100000-0000-0000-0000-0000000000a3' and status = 'waived' and reason like 'No fee this time: Family emergency%')
    and not exists (select 1 from public.balances where appointment_id = '49100000-0000-0000-0000-0000000000a3' and status = 'open'));
end $$;
reset role;
do $$ declare body text; d date := (now() at time zone 'America/Toronto')::date; begin
  body := private.text_fill('cancelled', '49100000-0000-0000-0000-0000000000a1', '49100000-0000-0000-0000-0000000000c1');
  perform pg_temp.check('NF h: the cancel text has no fee line (' || left(coalesce(body, 'null'), 60) || ')', body is not null and body not ilike '%fee%');
  -- last groom 40 days ago; we cancelled tomorrow's visit (day 41, on time)
  perform pg_temp.check('NF i: rebooked 10 days later = still on schedule (' || private.days_late_for('49100000-0000-0000-0000-0000000000d1', d + 10) || ')',
    private.days_late_for('49100000-0000-0000-0000-0000000000d1', d + 10) = 0);
  perform pg_temp.check('NF j: rebooked 30 days later = lateness counts as usual (' || private.days_late_for('49100000-0000-0000-0000-0000000000d1', d + 30) || ')',
    private.days_late_for('49100000-0000-0000-0000-0000000000d1', d + 30) = 28);
  perform pg_temp.check('NF k: our cancel does not count as a missed visit; the two no-fee ones do',
    (private.missed_visits('49100000-0000-0000-0000-0000000000c1') ->> 'total')::int = 2);
end $$;
set request.jwt.claim.sub = '49100000-0000-0000-0000-0000000000c9';
set role authenticated;
do $$ begin
  perform public.staff_cancel_by_us('49100000-0000-0000-0000-0000000000a2', null);
  raise notice 'FAIL NF l: someone who is not staff cannot use these';
exception when others then raise notice 'PASS NF l: someone who is not staff cannot use these'; end $$;
reset role;
reset request.jwt.claim.sub;
