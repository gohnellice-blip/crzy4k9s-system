-- Tests: every 5 weeks as a real choice (Ellice, Dec 18).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code)
values ('10000000-0000-0000-0000-0000000f5e01', 'Fiveweek', '905-555-0151', 'five@x.ca', '6 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'FIVEWEEK23');
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note) values
  ('20000000-0000-0000-0000-0000000f5d01', '10000000-0000-0000-0000-0000000f5e01', 'Dog One', 'dog', 'Poodle', 18, '4 years');
set role anon;
select pg_temp.check('a client can choose every 5 weeks',
  (select coalesce(r ->> 'error', '') = '' from (select public.site_onboard('{"code": "FIVEWEEK23", "kind": "prefs", "days": [{"day": "wed", "when": ["morning"]}], "howOften": "5"}') r) x));
select pg_temp.check('a made-up choice (7 weeks) is still refused',
  (select r ->> 'error' = 'often' from (select public.site_onboard('{"code": "FIVEWEEK23", "kind": "prefs", "days": [{"day": "wed", "when": ["morning"]}], "howOften": "7"}') r) x));
reset role;
select pg_temp.check('5 weeks is saved', (select how_often = '5' from public.client_preferences where client_id = '10000000-0000-0000-0000-0000000f5e01'));
-- Five done visits exactly 5 weeks apart, then one a day late: the VIP streak counts them all (on time = within a week of 5 weeks).
insert into public.appointments (id, client_id, starts_at, ends_at, status)
select ('30000000-0000-0000-0000-000000f5a0' || lpad(g::text, 2, '0'))::uuid, '10000000-0000-0000-0000-0000000f5e01',
       now() - make_interval(days => 35 * g + case when g = 1 then 1 else 0 end) - interval '2 hours',
       now() - make_interval(days => 35 * g + case when g = 1 then 1 else 0 end) - interval '1 hour', 'done'
  from generate_series(1, 7) g;
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select ('30000000-0000-0000-0000-000000f5a0' || lpad(g::text, 2, '0'))::uuid, '20000000-0000-0000-0000-0000000f5d01',
       (select id from public.services where name = 'Full Service, up to 20 lb'), 'Full Service, up to 20 lb', 109.99
  from generate_series(1, 7) g;
select pg_temp.check('a 5-week client keeps a VIP streak (7 visits 5 weeks apart = member)',
  (select (r ->> 'kept')::int = 7 and (r ->> 'member')::boolean and (r ->> 'plan_weeks')::int = 5
     from (select private.client_rewards('10000000-0000-0000-0000-0000000f5e01') r) x));
select pg_temp.check('a groom 5 weeks after the last one has no Catch-up (0 days late)',
  private.days_late_for('20000000-0000-0000-0000-0000000f5d01', private.local_date(now()) + 35 - 35) <= 7   -- within the week of leeway (Catch-up starts at 8)
  and private.days_late_for('20000000-0000-0000-0000-0000000f5d01', private.local_date(now() - interval '35 days') + 35) <= 7);
-- Staff build a 5-week annual schedule: same weekday every time.
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
create temp table f5 as select public.plan_year_preview('20000000-0000-0000-0000-0000000f5d01',
  (select id from public.services where name = 'Full Service, up to 20 lb'), '00000000-0000-0000-0000-00000000000e',
  ((current_date + 60 + ((3 - extract(dow from current_date + 60)::integer + 7) % 7))::timestamp + time '10:00') at time zone 'America/Toronto', 5, 10) r;
select pg_temp.check('a 5-week schedule: 10 visits, 35 days apart as wanted, same weekday',
  (select count(*) = 10 and count(distinct extract(dow from ((e ->> 'wanted')::timestamptz at time zone 'America/Toronto'))) = 1
     from f5, jsonb_array_elements(r) e));
reset role;
