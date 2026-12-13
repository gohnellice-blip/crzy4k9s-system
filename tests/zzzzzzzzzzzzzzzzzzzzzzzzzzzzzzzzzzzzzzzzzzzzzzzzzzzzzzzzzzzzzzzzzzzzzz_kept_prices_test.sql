-- Tests: kept prices for monthly services; no price goes up without the client's OK (paste-in 108).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = '{"visitsBefore": "2000-01-01", "until": null}' where key = 'program_grace';
insert into public.clients (id, first_name, phone) values ('10000000-0000-0000-0000-000000108a01', 'TEST Kepty', '905-555-1081');
insert into public.pets (id, client_id, name, species, weight_lbs) values
  ('20000000-0000-0000-0000-000000108a01', '10000000-0000-0000-0000-000000108a01', 'Kept', 'dog', 20),
  ('20000000-0000-0000-0000-000000108a02', '10000000-0000-0000-0000-000000108a01', 'Salon', 'dog', 20),
  ('20000000-0000-0000-0000-000000108a03', '10000000-0000-0000-0000-000000108a01', 'Asked', 'dog', 20),
  ('20000000-0000-0000-0000-000000108a04', '10000000-0000-0000-0000-000000108a01', 'Kept2', 'dog', 20);
create temp table s108 as select
  (select id from public.services where name = 'Nail Trim and Then Some (nails, eyes, ears)') ts,
  (select id from public.services where name = 'Nail Trim Extraordinaire, dog up to 40 lb') ebb,
  (current_date + 40) d;

-- ---- Kept prices ----
select pg_temp.check('108a: kept prices can now be saved for monthly services (nails, Then Some, everything but the bath)',
  (select pg_get_constraintdef(oid) like '%ebb%' from pg_constraint where conname = 'pet_kept_prices_kind_check'));
insert into public.pet_kept_prices (pet_id, kind, price, source) values ('20000000-0000-0000-0000-000000108a01', 'ebb', 110, 'daysmart');
select pg_temp.check('108b: a pet''s kept price wins (no plan, would be $99 à la carte): $110, rule kept',
  (select (private.program_pick('20000000-0000-0000-0000-000000108a01', ebb, d) ->> 'price')::numeric = 110
      and private.program_pick('20000000-0000-0000-0000-000000108a01', ebb, d) ->> 'rule' = 'kept' from s108));
insert into public.appointments (id, client_id, starts_at, ends_at, status, source, allow_overlap)
select '30000000-0000-0000-0000-000000108c01', '10000000-0000-0000-0000-000000108a01',
       (d + time '10:00') at time zone 'America/Toronto', (d + time '10:30') at time zone 'America/Toronto', 'booked', 'staff', true from s108;
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select '30000000-0000-0000-0000-000000108c01', '20000000-0000-0000-0000-000000108a01', ebb, 'x', 1 from s108;
select pg_temp.check('108c: booking a kept-price pet saves the kept price ($110)',
  (select quoted_price = 110 and price_rule = 'kept' from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000108c01'));
insert into public.pet_kept_prices (pet_id, kind, price, source) values ('20000000-0000-0000-0000-000000108a04', 'nails', 50, 'daysmart');
select pg_temp.check('108d: a kept nail price keeps the program line name ("Nail Trim, 4-week plan") at the pet''s price',
  (select private.program_pick('20000000-0000-0000-0000-000000108a04', (select id from public.services where name = 'Nail Trim, single'), d) ->> 'name' = 'Nail Trim, 4-week plan'
      and (private.program_pick('20000000-0000-0000-0000-000000108a04', (select id from public.services where name = 'Nail Trim, single'), d) ->> 'price')::numeric = 50 from s108));

-- ---- No silent increases ----
-- Salon + Asked: on a 4-week Then Some plan, last visit 20 days before day d, next visit booked on d at $32.
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap)
select ('30000000-0000-0000-0000-000000108b0' || n)::uuid, '10000000-0000-0000-0000-000000108a01',
       ((select d from s108) - 20 + time '10:00') at time zone 'America/Toronto', ((select d from s108) - 20 + time '10:30') at time zone 'America/Toronto', 'booked', true
  from generate_series(2, 3) n;
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select ('30000000-0000-0000-0000-000000108b0' || n)::uuid, ('20000000-0000-0000-0000-000000108a0' || n)::uuid, (select ts from s108), 'Monthly', 32
  from generate_series(2, 3) n;
set session_replication_role = origin;
insert into public.schedule_plans (id, client_id, pet_id, service_id, interval_weeks, status)
select ('40000000-0000-0000-0000-000000108d0' || n)::uuid, '10000000-0000-0000-0000-000000108a01', ('20000000-0000-0000-0000-000000108a0' || n)::uuid, (select ts from s108), 4, 'approved'
  from generate_series(2, 3) n;
insert into public.schedule_plan_items (plan_id, starts_at)
select ('40000000-0000-0000-0000-000000108d0' || n)::uuid, ((select d from s108) + 28 * k + time '10:00') at time zone 'America/Toronto'
  from generate_series(2, 3) n, generate_series(0, 6) k;
insert into public.appointments (id, client_id, starts_at, ends_at, status, source, allow_overlap)
select ('30000000-0000-0000-0000-000000108e0' || n)::uuid, '10000000-0000-0000-0000-000000108a01',
       (d + time '14:00') at time zone 'America/Toronto', (d + time '14:30') at time zone 'America/Toronto', 'booked', 'staff', true
  from s108, generate_series(2, 3) n;
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select ('30000000-0000-0000-0000-000000108e0' || n)::uuid, ('20000000-0000-0000-0000-000000108a0' || n)::uuid, (select ts from s108),
       'Nail Trim and Then Some (nails, eyes, ears)', 1
  from generate_series(2, 3) n;
select pg_temp.check('108e set-up: both visits start at the program price $32',
  (select bool_and(quoted_price = 32) from public.appointment_items where appointment_id::text like '30000000-0000-0000-0000-000000108e0%'));

-- The salon closes on the earlier visit: the gap grows, but it's our doing, so nothing changes and nobody is asked.
update public.appointments set status = 'cancelled', cancel_reason = 'Salon closed (test)' where id = '30000000-0000-0000-0000-000000108b02';
select pg_temp.check('108e: the salon cancelled the visit before: price stays $32, nothing waiting, no Price check',
  (select quoted_price = 32 and price_pending is null from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000108e02')
  and not exists (select 1 from public.requests where details ->> 'pet' = 'Salon' and kind = 'other'));

-- The client cancels the earlier visit: the price stays, $59 waits, staff get a Price check with a ready text.
update public.appointments set status = 'cancelled', cancel_reason = 'Client cancelled (test)' where id = '30000000-0000-0000-0000-000000108b03';
select pg_temp.check('108f: the client''s own change: price stays $32 until they OK $59; a Price check with a ready text',
  (select quoted_price = 32 and price_pending = 59 from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000108e03')
  and exists (select 1 from public.requests where kind = 'other' and not done and details ->> 'pet' = 'Asked'
                and (details ->> 'pending')::numeric = 59 and details ->> 'draft' like 'Hi TEST Kepty, it''s Crzy4k9s & Cats 2.%'
                and details ->> 'draft' like '%Otherwise the regular price applies (starting at $59 plus HST).%'));
select pg_temp.check('108g: only one Price check per visit (a second change doesn''t pile up)',
  (select private.reprice_program('20000000-0000-0000-0000-000000108a03') >= 0)
  and (select count(*) = 1 from public.requests where kind = 'other' and details ->> 'pet' = 'Asked'));
select pg_temp.check('108h: clients never see Price checks (staff-only request kind)',
  (select kind = 'other' from public.requests where details ->> 'pet' = 'Asked'));

-- Staff answer: "Client OK'd the new price".
create temp table q108 as select id from public.requests where details ->> 'pet' = 'Asked' and kind = 'other';
grant select on q108 to authenticated;
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.price_check_answer((select id from q108), 'accept');
reset role;
select pg_temp.check('108i: "Client OK''d" applies $59, clears the waiting price, closes the Price check, logs the reason',
  (select quoted_price = 59 and price_pending is null and price_rule = 'regular' from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000108e03')
  and (select done and status = 'approved' from public.requests where id = (select id from q108))
  and exists (select 1 from public.price_changes where appointment_id = '30000000-0000-0000-0000-000000108e03' and reason = 'Client OK''d the regular price'));

-- Lower is automatic: Asked's visit moves back within 35 days of a booked visit → $32 again by itself.
set session_replication_role = replica;
update public.appointments set status = 'booked' where id = '30000000-0000-0000-0000-000000108b03';
set session_replication_role = origin;
update public.appointments set starts_at = starts_at - interval '1 day', ends_at = ends_at - interval '1 day' where id = '30000000-0000-0000-0000-000000108e03';
select pg_temp.check('108j: a LOWER price applies automatically when the criteria are met ($59 → $32)',
  (select quoted_price = 32 from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000108e03'));

-- Staff answer: "Keep the program price".
update public.appointments set status = 'cancelled', cancel_reason = 'Client cancelled again (test)' where id = '30000000-0000-0000-0000-000000108b03';
create temp table q108b as select id from public.requests where details ->> 'pet' = 'Asked' and kind = 'other' and not done;
grant select on q108b to authenticated;
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.price_check_answer((select id from q108b), 'keep');
reset role;
select pg_temp.check('108k: "Keep the program price": stays $32, nothing waiting, never re-priced automatically again',
  (select quoted_price = 32 and price_pending is null and price_rule = 'staff' from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000108e03')
  and (select done and status = 'denied' from public.requests where id = (select id from q108b)));
set role anon;
select pg_temp.check('108l: clients can''t answer Price checks', not has_function_privilege('anon', 'public.price_check_answer(uuid, text)', 'execute'));
reset role;
update public.app_settings set value = '{"visitsBefore": "2026-12-13", "until": null}' where key = 'program_grace';
