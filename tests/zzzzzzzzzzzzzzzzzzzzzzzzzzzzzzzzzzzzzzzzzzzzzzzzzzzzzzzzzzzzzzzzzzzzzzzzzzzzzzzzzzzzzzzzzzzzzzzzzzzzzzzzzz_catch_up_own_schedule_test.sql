-- Tests: Catch-up pricing counts from each pet's own schedule, with one week of leeway.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, last_name, phone) values
  ('49500000-0000-0000-0000-0000000000c1', 'TEST', 'Sixweeks', '+19055550196'),
  ('49500000-0000-0000-0000-0000000000c2', 'TEST', 'Fourweeks', '+19055550197');
insert into public.pets (id, client_id, name, species, strict_schedule) values
  ('49500000-0000-0000-0000-0000000000d1', '49500000-0000-0000-0000-0000000000c1', 'TEST Six', 'dog', false),
  ('49500000-0000-0000-0000-0000000000d2', '49500000-0000-0000-0000-0000000000c2', 'TEST Four', 'dog', false),
  ('49500000-0000-0000-0000-0000000000d3', '49500000-0000-0000-0000-0000000000c1', 'TEST Strict', 'dog', true);
insert into public.client_preferences (client_id, how_often) values ('49500000-0000-0000-0000-0000000000c2', '4');
-- Each pet was last groomed today.
insert into public.appointments (id, client_id, starts_at, ends_at, status, source, allow_overlap) values
  ('49500000-0000-0000-0000-0000000000a1', '49500000-0000-0000-0000-0000000000c1', now() - interval '3 hours', now() - interval '1 hour', 'done', 'staff', true),
  ('49500000-0000-0000-0000-0000000000a2', '49500000-0000-0000-0000-0000000000c2', now() - interval '3 hours', now() - interval '1 hour', 'done', 'staff', true);
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values
  ('49500000-0000-0000-0000-0000000000a1', '49500000-0000-0000-0000-0000000000d1', 'Full Service', 100),
  ('49500000-0000-0000-0000-0000000000a1', '49500000-0000-0000-0000-0000000000d3', 'Full Service', 100),
  ('49500000-0000-0000-0000-0000000000a2', '49500000-0000-0000-0000-0000000000d2', 'Full Service', 100);
do $$ declare d date := private.local_date(now() - interval '3 hours');
  six uuid := '49500000-0000-0000-0000-0000000000d1'; four uuid := '49500000-0000-0000-0000-0000000000d2'; strictpet uuid := '49500000-0000-0000-0000-0000000000d3';
begin
  perform pg_temp.check('CU a: schedules read as 6 (nothing set), 4 (How often) and 6',
    private.pet_schedule_weeks(six) = 6 and private.pet_schedule_weeks(four) = 4 and private.pet_schedule_weeks(strictpet) = 6);
  perform pg_temp.check('CU b: 6-week pet is unchanged: on schedule to day 49, Catch-up from day 50',
    private.days_late_for(six, d + 49) <= 7 and private.days_late_for(six, d + 50) = 8);
  perform pg_temp.check('CU c: 4-week pet: on schedule to day 35 (one week past), Catch-up from day 36',
    private.days_late_for(four, d + 35) <= 7 and private.days_late_for(four, d + 36) = 8);
  perform pg_temp.check('CU d: strict 6-week pet: on schedule to day 42, Catch-up from day 43',
    private.days_late_for(strictpet, d + 42) <= 7 and private.days_late_for(strictpet, d + 43) = 8);
  perform pg_temp.check('CU e: Reset is unchanged for every pet: Catch-up at day 70, Reset from day 71',
    private.days_late_for(four, d + 70) = 28 and private.days_late_for(four, d + 71) = 29
    and private.days_late_for(strictpet, d + 70) = 28 and private.days_late_for(six, d + 71) = 29);
  perform pg_temp.check('CU f: a pet with no groom on file is never late', private.days_late_for(gen_random_uuid(), d + 90) = 0);
end $$;
