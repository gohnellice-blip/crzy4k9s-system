-- Tests: step 8 checks (paste-in 110).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.booking_rules set active = false where key in ('condense_days', 'short_visits_beside');
update public.app_settings set value = '{"visitsBefore": "2000-01-01", "until": null}' where key = 'program_grace';
insert into public.clients (id, first_name, phone, email, address, alternate_contact, link_code) values
  ('10000000-0000-0000-0000-000000110a01', 'TEST Eight', '905-555-1101', 'e@x.ca', '1 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'EIGHTY1101'),
  ('10000000-0000-0000-0000-000000110a02', 'TEST Later', '905-555-1102', 'l@x.ca', '1 Main St, Holland Landing ON L9N 1A1', 'Sam, 905-555-0100', 'LATERY1102');
-- The one-time courtesy (first short-notice change in 12 months) is already used by these clients,
-- so the checks below still test the fee rules themselves.
insert into public.appointments (client_id, starts_at, ends_at, status, source, allow_overlap)
select c, now() - interval '90 days', now() - interval '90 days' + interval '1 hour', 'cancelled', 'staff', true
  from unnest(array['10000000-0000-0000-0000-000000110a01', '10000000-0000-0000-0000-000000110a02']::uuid[]) c;
insert into public.visit_changes (appointment_id, client_id, kind, at, notice_hours, source)
select a.id, a.client_id, 'moved', now() - interval '92 days', 10, 'staff' from public.appointments a
 where a.client_id = any(array['10000000-0000-0000-0000-000000110a01', '10000000-0000-0000-0000-000000110a02']::uuid[]) and a.status = 'cancelled' and a.source = 'staff' and a.starts_at < now() - interval '80 days';
insert into public.balances (client_id, appointment_id, kind, amount, status, reason, resolved_at)
select a.client_id, a.id, 'cancellation_fee', 1, 'waived', 'One-time courtesy: used earlier (test set-up)', now() from public.appointments a
 where a.client_id = any(array['10000000-0000-0000-0000-000000110a01', '10000000-0000-0000-0000-000000110a02']::uuid[]) and a.status = 'cancelled' and a.source = 'staff' and a.starts_at < now() - interval '80 days';
insert into public.pets (id, client_id, name, species, breed, weight_lbs, age_note, coat_type) values
  ('20000000-0000-0000-0000-000000110a01', '10000000-0000-0000-0000-000000110a01', 'Eighty', 'dog', 'Beagle', 15, '3 years', 'short'),
  ('20000000-0000-0000-0000-000000110a02', '10000000-0000-0000-0000-000000110a02', 'Laterpup', 'dog', 'Beagle', 15, '3 years', 'short');
insert into public.pet_health (pet_id, vet_clinic, rabies_status)
  select id, 'HLAH', 'vaccinated' from public.pets where client_id in ('10000000-0000-0000-0000-000000110a01', '10000000-0000-0000-0000-000000110a02');
insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
select x, private.current_policy_version(), private.required_policies(), 'Test', true
  from unnest(array['10000000-0000-0000-0000-000000110a01', '10000000-0000-0000-0000-000000110a02']::uuid[]) x;
create temp table s110 as select
  (select id from public.services where name = 'Short Coat, up to 20 lb') groom,
  (select id from public.services where name = 'Nail Trim, single') nails,
  '00000000-0000-0000-0000-00000000000e'::uuid ellice;
grant select on s110 to anon;
-- Two free 10 am slots a week apart (days Ellice works and nothing is booked).
create temp table day110 as
select g::date d from generate_series(current_date + 5, current_date + 40, interval '1 day') g
 where private.slot_free(array[(select ellice from s110)], (g::date + time '10:00') at time zone 'America/Toronto', 60, 'groom', false)
   and private.slot_free(array[(select ellice from s110)], (g::date + 7 + time '10:00') at time zone 'America/Toronto', 60, 'groom', false)
 order by 1 limit 1;
select pg_temp.check('110 set-up: found two free 10 am times a week apart', (select count(*) = 1 from day110));
grant select on day110 to anon;

-- ---- 1. Requests hold their time ----
insert into public.appointments (id, client_id, starts_at, ends_at, status, source, last_spot)
select '30000000-0000-0000-0000-000000110b01', '10000000-0000-0000-0000-000000110a01',
       (d + time '10:00') at time zone 'America/Toronto', (d + time '10:40') at time zone 'America/Toronto', 'requested', 'client', true from day110;
insert into public.appointment_staff (appointment_id, staff_id) select '30000000-0000-0000-0000-000000110b01', ellice from s110;
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select '30000000-0000-0000-0000-000000110b01', '20000000-0000-0000-0000-000000110a01', groom, 'Short Coat, up to 20 lb', 65.99 from s110;
insert into public.requests (kind, client_id, appointment_id, status, details)
values ('appointment', '10000000-0000-0000-0000-000000110a01', '30000000-0000-0000-0000-000000110b01', 'pending', '{"online": true}');
select pg_temp.check('110a: a request holds its time on the calendar',
  (select blocks_time from public.appointment_staff where appointment_id = '30000000-0000-0000-0000-000000110b01'));
select pg_temp.check('110b: nobody else is offered that time',
  not private.slot_free(array[(select ellice from s110)], ((select d from day110) + time '10:15') at time zone 'America/Toronto', 30, 'nails', false));
create temp table e110 as select 1 x;
do $$ begin
  perform private.check_slot('00000000-0000-0000-0000-00000000000e', ((select d from day110) + time '10:15') at time zone 'America/Toronto',
                             ((select d from day110) + time '10:45') at time zone 'America/Toronto', 'nails', false);
  update e110 set x = 0;
exception when others then
  update e110 set x = case when sqlerrm like '%has a booking request waiting at that time%' then 2 else 3 end;
end $$;
select pg_temp.check('110c: staff are told clearly: "has a booking request waiting at that time. Approve or decline it first."', (select x = 2 from e110));
select pg_temp.check('110d: a held last spot counts as that day''s last spot',
  not private.last_spot_ok(array[(select ellice from s110)], ((select d from day110) + time '16:00') at time zone 'America/Toronto', (select d from day110)));
-- ---- 2. The visit being moved never blocks itself ----
select pg_temp.check('110e: moving a visit: its own time and last spot don''t count against it',
  (select set_config('crzy.moving', '30000000-0000-0000-0000-000000110b01', false) is not null)
  and private.slot_free(array[(select ellice from s110)], ((select d from day110) + time '10:15') at time zone 'America/Toronto', 30, 'nails', false)
  and (select set_config('crzy.moving', '', false) = ''));
-- Declined: the time is free again.
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.answer_client_booking((select id from public.requests where appointment_id = '30000000-0000-0000-0000-000000110b01'), false, null);
select pg_temp.check('110f: declined: the hold is released',
  not (select blocks_time from public.appointment_staff where appointment_id = '30000000-0000-0000-0000-000000110b01')
  and private.slot_free(array[(select ellice from s110)], ((select d from day110) + time '10:15') at time zone 'America/Toronto', 30, 'nails', false));

-- ---- 3 + 4. Move price and late-move fee ----
-- Eighty was groomed 40 days before day d (on schedule); a groom booked on d. Moving it 30 days later = Catch-up.
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status) values
  ('30000000-0000-0000-0000-000000110c01', '10000000-0000-0000-0000-000000110a01',
   ((select d from day110) - 40 + time '10:00') at time zone 'America/Toronto', ((select d from day110) - 40 + time '11:00') at time zone 'America/Toronto', 'done');
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select '30000000-0000-0000-0000-000000110c01', '20000000-0000-0000-0000-000000110a01', groom, 'Short Coat, up to 20 lb', 65.99 from s110;
set session_replication_role = origin;
insert into public.appointments (id, client_id, starts_at, ends_at, status, source)
select '30000000-0000-0000-0000-000000110c02', '10000000-0000-0000-0000-000000110a01',
       (d + time '10:00') at time zone 'America/Toronto', (d + time '10:40') at time zone 'America/Toronto', 'booked', 'client' from day110;
insert into public.appointment_staff (appointment_id, staff_id) select '30000000-0000-0000-0000-000000110c02', ellice from s110;
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select '30000000-0000-0000-0000-000000110c02', '20000000-0000-0000-0000-000000110a01', groom, 'Short Coat, up to 20 lb', 65.99 from s110;
select pg_temp.check('110g: move price: 30 days later the groom has Catch-up pricing ($65.99 → $80.99), and says why',
  (select (m ->> 'current')::numeric = 65.99 and (m ->> 'price')::numeric = 80.99 and m ->> 'timing' = 'Catch-up' and m ->> 'why' like 'Catch-up pricing%'
     from (select private.move_price('30000000-0000-0000-0000-000000110c02', (select d from day110) + 30) m) x));
select pg_temp.check('110h: move price: same day, same price',
  (select (private.move_price('30000000-0000-0000-0000-000000110c02', (select d from day110)) ->> 'price')::numeric = 65.99));
-- Short notice: the same fee rule as a cancel.
update public.appointments set starts_at = now() + interval '30 hours', ends_at = now() + interval '30 hours 40 minutes'
 where id = '30000000-0000-0000-0000-000000110c02';
set role anon;
create temp table mo110 as select public.site_move_options('EIGHTY1101', '30000000-0000-0000-0000-000000110c02') r;
reset role;
select pg_temp.check('110i: move options show the exact short-notice fee: 50% of $65.99 = $33.00 + HST = $37.29',
  (select (r ->> 'feePercent')::int = 50 and (r ->> 'fee')::numeric = 37.29 and not (r ->> 'pass')::boolean and (r ->> 'price')::numeric = 65.99 from mo110));

-- ---- 5. Catch-up / Reset ticked before booking ----
set role anon;
-- A time that's really offered, 10+ days after day d (so Eighty is 8+ days past the 6-week schedule = Catch-up).
create temp table pk110 as select d -> 'times' ->> 0 t
  from jsonb_array_elements(public.site_available('EIGHTY1101', '20000000-0000-0000-0000-000000110a01', (select groom from s110),
                                                  (select d from day110) + 10, 14) -> 'days') d
 where jsonb_array_length(d -> 'times') > 0 order by d ->> 'date' limit 1;
create temp table t110 as select
  public.site_book(jsonb_build_object('code', 'EIGHTY1101', 'pet', '20000000-0000-0000-0000-000000110a01',
    'service', (select groom from s110), 'start', (select t from pk110))) r1,
  public.site_book(jsonb_build_object('code', 'EIGHTY1101', 'pet', '20000000-0000-0000-0000-000000110a01',
    'service', (select groom from s110), 'start', (select t from pk110), 'timingOk', true)) r2;
reset role;
select pg_temp.check('110j set-up: found an offered time', (select count(*) = 1 from pk110));
select pg_temp.check('110j: a groom with Catch-up pricing isn''t booked until the client ticks it',
  (select r1 ->> 'error' = 'timing' and r1 ->> 'timing' = 'Catch-up' and (r1 ->> 'estimate')::numeric = 80.99 from t110));
select pg_temp.check('110k0: ticked: it goes through at the Catch-up estimate',
  (select (r2 ->> 'ok')::boolean and (r2 ->> 'estimate')::numeric = 80.99 from t110));
-- (Free that time again for the next checks.)
update public.appointments set status = 'cancelled', cancel_reason = 'Salon closed (test cleanup)'
 where client_id = '10000000-0000-0000-0000-000000110a01' and status in ('booked', 'requested')
   and starts_at > ((select d from day110) + 9)::timestamp at time zone 'America/Toronto';

-- ---- 6. A cancelled time opens: staff get a list ----
insert into public.appointments (id, client_id, starts_at, ends_at, status, source, notes)
select '30000000-0000-0000-0000-000000110d02', '10000000-0000-0000-0000-000000110a02',
       (d + 7 + time '10:00') at time zone 'America/Toronto', (d + 7 + time '10:40') at time zone 'America/Toronto', 'booked', 'client',
       'Wants an earlier time if one opens up' from day110;
insert into public.appointment_staff (appointment_id, staff_id) select '30000000-0000-0000-0000-000000110d02', ellice from s110;
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select '30000000-0000-0000-0000-000000110d02', '20000000-0000-0000-0000-000000110a02', groom, 'Short Coat, up to 20 lb', 65.99 from s110;
insert into public.appointments (id, client_id, starts_at, ends_at, status, source)
select '30000000-0000-0000-0000-000000110d01', '10000000-0000-0000-0000-000000110a01',
       (d + time '13:00') at time zone 'America/Toronto', (d + time '13:40') at time zone 'America/Toronto', 'booked', 'client' from day110;
insert into public.appointment_staff (appointment_id, staff_id) select '30000000-0000-0000-0000-000000110d01', ellice from s110;
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price)
select '30000000-0000-0000-0000-000000110d01', '20000000-0000-0000-0000-000000110a01', groom, 'Short Coat, up to 20 lb', 65.99 from s110;
update public.appointments set status = 'cancelled', cancel_reason = 'Cancelled online by client', cancelled_at = now()
 where id = '30000000-0000-0000-0000-000000110d01';
select pg_temp.check('110k: a cancelled time makes a staff "time opened" card listing who could move up (asked-for-earlier first)',
  exists (select 1 from public.requests r where r.kind = 'other' and not r.done and r.details ? 'timeOpened'
           and r.client_id = '10000000-0000-0000-0000-000000110a01'
           and r.details -> 'candidates' -> 0 ->> 'appt' = '30000000-0000-0000-0000-000000110d02'
           and (r.details -> 'candidates' -> 0 ->> 'wants')::boolean));
select pg_temp.check('110l: nothing is texted by itself (staff tap Offer)',
  not exists (select 1 from public.messages m where m.client_id = '10000000-0000-0000-0000-000000110a02' and m.template = 'earlier'));
-- The salon closing never makes a card.
update public.appointments set status = 'cancelled', cancel_reason = 'Salon closed (test)', cancelled_at = now()
 where id = '30000000-0000-0000-0000-000000110c02';
select pg_temp.check('110m: a salon-closed cancel makes no "time opened" card',
  (select count(*) = 1 from public.requests r where r.kind = 'other' and r.details ? 'timeOpened' and r.client_id = '10000000-0000-0000-0000-000000110a01'));

update public.app_settings set value = '{"visitsBefore": "2026-12-13", "until": null}' where key = 'program_grace';
update public.booking_rules set active = true where key in ('condense_days', 'short_visits_beside');
