-- Tests: notice across a clock-change weekend is counted the kinder way.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
select pg_temp.check('NC a: March, clocks go forward: Sat 10 AM to Mon 10 AM counts as 48 hours (47 real)',
  private.notice_hours('2027-03-15 10:00 America/Toronto', '2027-03-13 10:00 America/Toronto') = 48);
select pg_temp.check('NC b: November, clocks go back: Sat 10 AM to Mon 10 AM counts as 49 hours (the real hours)',
  private.notice_hours('2027-11-08 10:00 America/Toronto', '2027-11-06 10:00 America/Toronto') = 49);
select pg_temp.check('NC c: an ordinary week is unchanged: 47 hours is 47 hours',
  private.notice_hours('2027-06-15 10:00 America/Toronto', '2027-06-13 11:00 America/Toronto') = 47);
insert into public.clients (id, first_name, last_name, phone) values ('49400000-0000-0000-0000-0000000000c1', 'TEST', 'Springforward', '+19055550195');
insert into public.pets (id, client_id, name, species) values ('49400000-0000-0000-0000-0000000000d1', '49400000-0000-0000-0000-0000000000c1', 'TEST Tulip', 'dog');
insert into public.appointments (id, client_id, starts_at, ends_at, status, source, allow_overlap, created_at) values
  ('49400000-0000-0000-0000-0000000000a1', '49400000-0000-0000-0000-0000000000c1', '2027-03-15 10:00 America/Toronto', '2027-03-15 12:00 America/Toronto', 'booked', 'staff', true, '2027-01-01 10:00 America/Toronto');
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values
  ('49400000-0000-0000-0000-0000000000a1', '49400000-0000-0000-0000-0000000000d1', 'Full Service', 100);
do $$ declare d jsonb; begin
  d := private.fee_decision('49400000-0000-0000-0000-0000000000a1', 'cancel', '2027-03-13 10:00 America/Toronto');
  perform pg_temp.check('NC d: told Saturday 10 AM about Monday 10 AM on the March weekend: no fee (' || (d ->> 'reason') || ')',
    (d ->> 'policy_percent')::int = 0 and (d ->> 'full_fee')::numeric = 0);
  d := private.fee_decision('49400000-0000-0000-0000-0000000000a1', 'cancel', '2027-03-13 10:30 America/Toronto');
  perform pg_temp.check('NC e: told half an hour later: the 50% rule still applies', (d ->> 'policy_percent')::int = 50);
end $$;
