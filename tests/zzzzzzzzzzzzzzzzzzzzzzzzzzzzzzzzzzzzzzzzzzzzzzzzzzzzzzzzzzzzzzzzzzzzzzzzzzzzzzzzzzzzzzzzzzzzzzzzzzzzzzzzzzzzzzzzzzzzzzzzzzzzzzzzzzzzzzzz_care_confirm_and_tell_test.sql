-- Tests: Care Within Reach visits must be confirmed by 48 hours before; every miss, release and place ending is texted (Dec 20).
-- Pretend (TEST) households only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
create temp table keepct as select key, value from public.app_settings where key in ('texting', 'care_program');
create temp table keepss3 as select * from public.service_staff;
select private.assign_service_staff();
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into public.clients (id, first_name, phone, link_code, text_consent) values
  ('10000000-0000-0000-0000-0000000c0001', 'TEST Confirm', '905-555-7941', 'CONFIRM7941', true),
  ('10000000-0000-0000-0000-0000000c0002', 'TEST Waiter', '905-555-7942', 'WAITER7942', true);
insert into public.pets (id, client_id, name, species, weight_lbs) values
  ('20000000-0000-0000-0000-0000000c0001', '10000000-0000-0000-0000-0000000c0001', 'TEST Purr', 'cat', 10),
  ('20000000-0000-0000-0000-0000000c0002', '10000000-0000-0000-0000-0000000c0002', 'TEST Mitt', 'cat', 10);
create temp table ict (k text, id uuid);
create temp table rct (k text, v jsonb);
grant all on ict, rct to authenticated;

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
set role authenticated;
insert into ict select 'm', public.staff_care_save('{"pet": "20000000-0000-0000-0000-0000000c0001", "need": "maintenance", "pick": 0, "staff": "00000000-0000-0000-0000-00000000000a"}');
insert into ict select 'w', public.staff_care_save('{"pet": "20000000-0000-0000-0000-0000000c0002", "need": "overdue", "pick": 0, "staff": "00000000-0000-0000-0000-00000000000a"}');
select public.staff_care_action((select id from ict where k = 'm'), 'ongoing');
select public.staff_care_action((select id from ict where k = 'w'), 'waiting');
reset role;

-- A program visit for a member, booked long ago (so it needs confirming), with no texts from the insert.
create or replace function pg_temp.visit(p_id uuid, p_member text, p_client uuid, p_pet uuid, p_hours int, p_kind text, p_made interval default interval '9 days')
returns void language plpgsql as $$ begin
  set session_replication_role = replica;
  insert into public.appointments (id, client_id, starts_at, ends_at, status, created_at)
  values (p_id, p_client, now() + make_interval(hours => p_hours), now() + make_interval(hours => p_hours, mins => 30), 'booked', now() - p_made);
  insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values (p_id, p_pet, 'Touch-Up', 50);
  insert into public.appointment_staff values (p_id, '00000000-0000-0000-0000-00000000000a');
  insert into public.care_visits (appointment_id, member_id, kind, staff_id)
  values (p_id, (select id from ict where k = p_member), p_kind, '00000000-0000-0000-0000-00000000000a');
  set session_replication_role = origin;
end $$;

-- Switch off: nothing happens.
select pg_temp.visit('30000000-0000-0000-0000-0000000c0a01', 'm', '10000000-0000-0000-0000-0000000c0001', '20000000-0000-0000-0000-0000000c0001', 30, 'maintenance');
select pg_temp.check('CT1: with the switch off (the default), an unconfirmed visit is left alone',
  (select coalesce((value ->> 'confirm_release')::boolean, false) = false from public.app_settings where key = 'care_program')
  and private.care_confirm_tick() = 0
  and (select status = 'booked' from public.appointments where id = '30000000-0000-0000-0000-0000000c0a01'));
set session_replication_role = replica;
delete from public.care_visits where appointment_id = '30000000-0000-0000-0000-0000000c0a01';
delete from public.appointment_staff where appointment_id = '30000000-0000-0000-0000-0000000c0a01';
delete from public.appointment_items where appointment_id = '30000000-0000-0000-0000-0000000c0a01';
delete from public.appointments where id = '30000000-0000-0000-0000-0000000c0a01';
set session_replication_role = origin;
-- These checks use 60 h / 48 h; the live times (48 h / 24 h, 20261220091000) are checked in the late-arrivals test.
update public.app_settings set value = value || '{"confirm_release": true, "nudge_hours": 60, "confirm_hours": 48}' where key = 'care_program';

-- 60 hours out: one reminder, once.
select pg_temp.visit('30000000-0000-0000-0000-0000000c0a02', 'm', '10000000-0000-0000-0000-0000000c0001', '20000000-0000-0000-0000-0000000c0001', 55, 'maintenance');
select private.care_confirm_tick();
select private.care_confirm_tick();
select pg_temp.check('CT2: 60 hours out, one "please reply C" text that says the reply-by time and what happens',
  (select count(*) from public.messages where appointment_id = '30000000-0000-0000-0000-0000000c0a02' and template = 'care_confirm_nudge') = 1
  and exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000c0a02' and template = 'care_confirm_nudge'
               and body like 'Hi Confirm! Please reply C by % to confirm TEST Purr''s Care Within Reach visit on %If we don''t hear back by then, the spot goes to the next pet waiting and it counts as a missed visit.%')
  and (select status = 'booked' from public.appointments where id = '30000000-0000-0000-0000-0000000c0a02'));
set role service_role;
select public.texts_incoming('+19055557941', 'C', 'CT-in-1');
reset role;
select pg_temp.check('CT3: replying C confirms the program visit',
  (select confirmed_at is not null from public.care_visits where appointment_id = '30000000-0000-0000-0000-0000000c0a02'));
set session_replication_role = replica;
update public.appointments set starts_at = now() + interval '30 hours', ends_at = now() + interval '30 hours 30 minutes' where id = '30000000-0000-0000-0000-0000000c0a02';
set session_replication_role = origin;
select private.care_confirm_tick();
select pg_temp.check('CT4: a confirmed visit stays booked inside 48 hours',
  (select status = 'booked' from public.appointments where id = '30000000-0000-0000-0000-0000000c0a02'));

-- Not confirmed by 48 hours: released, one miss, our own text (not the usual "cancelled" one).
select pg_temp.visit('30000000-0000-0000-0000-0000000c0a03', 'm', '10000000-0000-0000-0000-0000000c0001', '20000000-0000-0000-0000-0000000c0001', 40, 'maintenance');
select private.care_confirm_tick();
select pg_temp.check('CT5: not confirmed by 48 hours: the visit is released and counts as one missed visit',
  (select status = 'cancelled' and cancel_reason like 'Care Within Reach: not confirmed by 48%' from public.appointments where id = '30000000-0000-0000-0000-0000000c0a03')
  and (select released_at is not null and miss_counted from public.care_visits where appointment_id = '30000000-0000-0000-0000-0000000c0a03')
  and (select misses = 1 and status = 'ongoing' from public.care_members where id = (select id from ict where k = 'm')));
select pg_temp.check('CT6: the family is texted why, what it means and how to tell us about an emergency, with no second "cancelled" text',
  exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000c0a03' and template = 'care_missed'
           and body like 'Hi Confirm! We didn''t hear back to confirm TEST Purr''s Care Within Reach visit on %, so the spot has gone to the next pet waiting. This counts as a missed visit, so one more missed visit would end TEST Purr''s place in the program. If something truly beyond your control kept you from coming or from letting us know in time, you''re welcome to tell us. - Crzy4k9s & Cats 2')
  and not exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000c0a03' and template = 'cancelled'));
select pg_temp.visit('30000000-0000-0000-0000-0000000c0a04', 'm', '10000000-0000-0000-0000-0000000c0001', '20000000-0000-0000-0000-0000000c0001', 30, 'maintenance', interval '1 hour');
select pg_temp.check('CT7: a visit booked less than 48 hours ahead counts as confirmed',
  (select private.care_confirm_tick() = 0)
  and (select status = 'booked' from public.appointments where id = '30000000-0000-0000-0000-0000000c0a04'));

-- Forgive, with the reason kept.
set role authenticated;
select public.staff_care_action((select id from ict where k = 'm'), 'forgive', 'TEST vet emergency');
reset role;
select pg_temp.check('CT8: Forgive takes the miss off and keeps the reason on file',
  (select misses = 0 from public.care_members where id = (select id from ict where k = 'm'))
  and exists (select 1 from public.care_forgives where member_id = (select id from ict where k = 'm') and reason = 'TEST vet emergency'
               and by_staff = '00000000-0000-0000-0000-00000000000a'));

-- A no-show is texted; then a second miss (a release) ends the place with one text that says so.
set role authenticated;
update public.appointments set status = 'no_show' where id = '30000000-0000-0000-0000-0000000c0a04';
reset role;
select pg_temp.check('CT9: a no-show ends the place right away (no fee), with its own text listing the visits being cancelled',
  (select status = 'ended' and ended_reason = 'Missed visit (no-show)' and hold_until is not null from public.care_members where id = (select id from ict where k = 'm'))
  and not exists (select 1 from public.balances where appointment_id = '30000000-0000-0000-0000-0000000c0a04')
  and exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000c0a04' and template = 'care_missed'
           and body like 'Hi Confirm! We missed TEST Purr today. Because there was no notice, TEST Purr''s place in the Care Within Reach program has ended, and these visits are cancelled: %. If something truly beyond your control%'));
set role authenticated;
select public.staff_care_action((select id from ict where k = 'm'), 'forgive', 'TEST hospital');
reset role;
select pg_temp.check('CT9b: Forgive inside the 2 days puts a no-show place back as it was',
  (select status = 'ongoing' and misses = 0 and hold_until is null from public.care_members where id = (select id from ict where k = 'm')));
-- One earlier late cancel on file, so the next miss is the second.
update public.care_members set misses = 1 where id = (select id from ict where k = 'm');
select pg_temp.visit('30000000-0000-0000-0000-0000000c0a05', 'm', '10000000-0000-0000-0000-0000000c0001', '20000000-0000-0000-0000-0000000c0001', 40, 'maintenance');
select pg_temp.visit('30000000-0000-0000-0000-0000000c0a06', 'm', '10000000-0000-0000-0000-0000000c0001', '20000000-0000-0000-0000-0000000c0001', 24 * 28, 'maintenance');
select private.care_confirm_tick();
select pg_temp.check('CT10: the second miss ends the place with one text that lists the visits being cancelled; they are held 2 days',
  (select status = 'ended' and misses = 2 and hold_until > now() + interval '47 hours' and status_before_end = 'ongoing' from public.care_members where id = (select id from ict where k = 'm'))
  and (select status = 'booked' from public.appointments where id = '30000000-0000-0000-0000-0000000c0a06')
  and (select count(*) from public.messages where client_id = '10000000-0000-0000-0000-0000000c0001' and template = 'care_missed'
         and appointment_id = '30000000-0000-0000-0000-0000000c0a05'
         and body like 'Hi Confirm! We didn''t hear back to confirm TEST Purr''s % This counts as a second missed visit, so TEST Purr''s place in the program has ended, and these visits are cancelled: %' || trim(to_char((now() + interval '28 days') at time zone 'America/Toronto', 'Mon FMDD')) || '. If something truly beyond your control%') = 1
  and not exists (select 1 from public.messages where appointment_id in ('30000000-0000-0000-0000-0000000c0a05', '30000000-0000-0000-0000-0000000c0a06')
                   and template = 'cancelled'));
set role authenticated;
select public.staff_care_action((select id from ict where k = 'm'), 'forgive', 'TEST family emergency');
reset role;
select pg_temp.check('CT11: Forgive inside the 2 days puts the place back as it was, with its visits still booked',
  (select status = 'ongoing' and misses = 1 and ended_reason is null and hold_until is null from public.care_members where id = (select id from ict where k = 'm'))
  and (select status = 'booked' from public.appointments where id = '30000000-0000-0000-0000-0000000c0a06'));
-- Another miss ends it again; this time nobody forgives, and after 2 days the visits are cancelled quietly.
set role authenticated;
update public.appointments set status = 'no_show' where id = '30000000-0000-0000-0000-0000000c0a02';
reset role;
update public.care_members set hold_until = now() - interval '1 minute' where id = (select id from ict where k = 'm');
select private.care_confirm_tick();
select pg_temp.check('CT11b: after the 2 days, the visits booked ahead are cancelled with no more texts, and staff get a to-do',
  (select status = 'cancelled' from public.appointments where id = '30000000-0000-0000-0000-0000000c0a06')
  and (select status = 'ended' and hold_until is null from public.care_members where id = (select id from ict where k = 'm'))
  and not exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000c0a06' and status <> 'cancelled')
  and exists (select 1 from public.tasks where title like 'Phone TEST Confirm%' and notes like '%(they were texted the dates).'));

-- A waiting pet's Care Day not confirmed: bottom of the list, and Forgive puts it back where it was.
update public.care_members set listed_at = now() - interval '30 days' where id = (select id from ict where k = 'w');
select pg_temp.visit('30000000-0000-0000-0000-0000000c0b01', 'w', '10000000-0000-0000-0000-0000000c0002', '20000000-0000-0000-0000-0000000c0002', 40, 'reset');
select private.care_confirm_tick();
select pg_temp.check('CT12: a waiting pet that misses goes to the bottom of the list, and the text says so',
  (select misses = 1 and listed_at > now() - interval '1 minute' from public.care_members where id = (select id from ict where k = 'w'))
  and exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000c0b01' and template = 'care_missed'
               and body like '%This counts as a missed visit, so TEST Mitt moves to the bottom of the Care Within Reach list. If something truly beyond your control%'));
set role authenticated;
select public.staff_care_action((select id from ict where k = 'w'), 'forgive', 'TEST car broke down');
reset role;
select pg_temp.check('CT13: Forgive puts a waiting pet back where it was on the list',
  (select misses = 0 and listed_at < now() - interval '29 days' and listed_before_miss is null from public.care_members where id = (select id from ict where k = 'w')));

reset request.jwt.claim.sub;
delete from public.tasks where title like 'Phone TEST Confirm%' or title like 'Phone TEST Waiter%';
set session_replication_role = replica;
delete from public.care_forgives where member_id in (select id from ict);
delete from public.care_offers where member_id in (select id from ict);
delete from public.care_members where client_id in ('10000000-0000-0000-0000-0000000c0001', '10000000-0000-0000-0000-0000000c0002');
delete from public.messages where client_id in ('10000000-0000-0000-0000-0000000c0001', '10000000-0000-0000-0000-0000000c0002') or phone in ('+19055557941', '+19055557942');
delete from public.care_visits where appointment_id::text like '30000000-0000-0000-0000-0000000c%';
delete from public.appointment_staff where appointment_id::text like '30000000-0000-0000-0000-0000000c%';
delete from public.appointment_items where appointment_id::text like '30000000-0000-0000-0000-0000000c%';
delete from public.visit_changes where appointment_id::text like '30000000-0000-0000-0000-0000000c%';
delete from public.appointments where client_id in ('10000000-0000-0000-0000-0000000c0001', '10000000-0000-0000-0000-0000000c0002');
delete from public.pets where client_id in ('10000000-0000-0000-0000-0000000c0001', '10000000-0000-0000-0000-0000000c0002');
delete from public.clients where id in ('10000000-0000-0000-0000-0000000c0001', '10000000-0000-0000-0000-0000000c0002');
set session_replication_role = origin;
delete from public.service_staff;
insert into public.service_staff select * from keepss3;
update public.app_settings a set value = k.value from keepct k where k.key = a.key;
