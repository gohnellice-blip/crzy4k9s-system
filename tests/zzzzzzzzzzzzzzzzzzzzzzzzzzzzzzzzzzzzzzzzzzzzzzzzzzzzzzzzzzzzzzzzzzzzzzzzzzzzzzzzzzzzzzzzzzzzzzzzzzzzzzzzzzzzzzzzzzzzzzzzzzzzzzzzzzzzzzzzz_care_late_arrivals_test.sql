-- Tests: Care Within Reach late arrivals (no fees; told us = rebook with no miss; no notice and no room = a miss),
-- the program "running late" helper reply, and the 48 h nudge / 24 h release timing (Dec 20). TEST households only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
create temp table keepla as select key, value from public.app_settings where key in ('texting', 'care_program');
create temp table keepss4 as select * from public.service_staff;
select private.assign_service_staff();
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into public.clients (id, first_name, phone, link_code, text_consent) values
  ('10000000-0000-0000-0000-0000000d0001', 'TEST Tardy', '905-555-7951', 'TARDY7951', true);
insert into public.pets (id, client_id, name, species, weight_lbs) values
  ('20000000-0000-0000-0000-0000000d0001', '10000000-0000-0000-0000-0000000d0001', 'TEST Paws', 'cat', 10);
create temp table ila (k text, id uuid);
create temp table rla (k text, v jsonb);
grant all on ila, rla to authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
set role authenticated;
insert into ila select 'm', public.staff_care_save('{"pet": "20000000-0000-0000-0000-0000000d0001", "need": "maintenance", "pick": 0, "staff": "00000000-0000-0000-0000-00000000000a"}');
select public.staff_care_action((select id from ila where k = 'm'), 'ongoing');
reset role;
create or replace function pg_temp.visit(p_id uuid, p_mins int)
returns void language plpgsql as $$ begin
  set session_replication_role = replica;
  insert into public.appointments (id, client_id, starts_at, ends_at, status, created_at)
  values (p_id, '10000000-0000-0000-0000-0000000d0001', now() + make_interval(mins => p_mins), now() + make_interval(mins => p_mins + 30), 'booked', now() - interval '9 days');
  insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values (p_id, '20000000-0000-0000-0000-0000000d0001', 'Touch-Up', 50);
  insert into public.appointment_staff values (p_id, '00000000-0000-0000-0000-00000000000a');
  insert into public.care_visits (appointment_id, member_id, kind, staff_id) values (p_id, (select id from ila where k = 'm'), 'maintenance', '00000000-0000-0000-0000-00000000000a');
  set session_replication_role = origin;
end $$;

select pg_temp.check('LA1: the reminder goes 48 hours before and an unconfirmed visit is released 24 hours before; the switch stays off',
  (select (value ->> 'nudge_hours')::int = 48 and (value ->> 'confirm_hours')::int = 24 and coalesce((value ->> 'confirm_release')::boolean, false) = false
     from public.app_settings where key = 'care_program'));

-- No notice, we fit them in: noted, no fee, no miss.
select pg_temp.visit('30000000-0000-0000-0000-0000000d0a01', -15);
set role authenticated;
insert into rla select 'fit', public.staff_late_arrival('30000000-0000-0000-0000-0000000d0a01', true);
reset role;
select pg_temp.check('LA2: late with no notice, fitted in: noted for history, no fee, no miss, no text',
  (select (v ->> 'program')::boolean and (v ->> 'fee')::numeric = 0 from rla where k = 'fit')
  and (select late_at is not null and late_told_at is null from public.care_visits where appointment_id = '30000000-0000-0000-0000-0000000d0a01')
  and not exists (select 1 from public.balances where appointment_id = '30000000-0000-0000-0000-0000000d0a01')
  and (select misses = 0 from public.care_members where id = (select id from ila where k = 'm'))
  and (select status = 'booked' from public.appointments where id = '30000000-0000-0000-0000-0000000d0a01')
  and not exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-0000000d0001'));

set session_replication_role = replica;
update public.appointments set status = 'done' where id = '30000000-0000-0000-0000-0000000d0a01';
set session_replication_role = origin;
-- They text "running late" before the start time: program reply (no fees) and it counts as telling us.
select pg_temp.visit('30000000-0000-0000-0000-0000000d0a02', 20);
set role service_role;
select public.texts_incoming('+19055557951', 'running late, sorry!', 'LA-in-1');
reset role;
select pg_temp.check('LA3: a program family texting "running late" gets the program reply with no fees, and it is noted that they told us',
  exists (select 1 from public.messages where phone = '+19055557951' and template = 'helper_late_care'
           and body like 'Thanks for letting us know, Tardy! We''ve told your groomer. We''ll still do the visit if the day allows, and if we can''t fit it in, we''ll find you a new time.%')
  and not exists (select 1 from public.messages where phone = '+19055557951' and (template = 'helper_late' or body like '%$20%'))
  and (select late_told_at is not null from public.care_visits where appointment_id = '30000000-0000-0000-0000-0000000d0a02'));
set role authenticated;
insert into rla select 'told', public.staff_late_arrival('30000000-0000-0000-0000-0000000d0a02', false);
reset role;
select pg_temp.check('LA4: told us first, couldn''t fit them in: cancelled with no fee, no miss and no text, to rebook',
  (select (v ->> 'rebook')::boolean and not (v ->> 'miss')::boolean from rla where k = 'told')
  and (select status = 'cancelled' and cancel_reason like 'Late (told us first)%' from public.appointments where id = '30000000-0000-0000-0000-0000000d0a02')
  and (select misses = 0 from public.care_members where id = (select id from ila where k = 'm'))
  and not exists (select 1 from public.balances where appointment_id = '30000000-0000-0000-0000-0000000d0a02')
  and not exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000d0a02'));

-- No notice and no room: a missed visit, with the miss text, no fee.
select pg_temp.visit('30000000-0000-0000-0000-0000000d0a03', -15);
set role authenticated;
insert into rla select 'miss', public.staff_late_arrival('30000000-0000-0000-0000-0000000d0a03', false);
reset role;
select pg_temp.check('LA5: no notice and no room: a missed visit, no fee, and the miss text',
  (select (v ->> 'miss')::boolean from rla where k = 'miss')
  and (select misses = 1 from public.care_members where id = (select id from ila where k = 'm'))
  and not exists (select 1 from public.balances where appointment_id = '30000000-0000-0000-0000-0000000d0a03')
  and (select count(*) = 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000d0a03' and template = 'care_missed'
         and body like 'Hi Tardy! We weren''t able to fit TEST Paws in today because of the late arrival. This counts as a missed visit, so a second occurrence would end TEST Paws''s place in the program. If something truly beyond your control%')
  and not exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000d0a03' and template = 'cancelled'));

-- Staff can say they told us (by phone) even without a text.
select pg_temp.visit('30000000-0000-0000-0000-0000000d0a04', -15);
set role authenticated;
insert into rla select 'phone', public.staff_late_arrival('30000000-0000-0000-0000-0000000d0a04', false, true);
reset role;
select pg_temp.check('LA6: staff can mark that they phoned ahead: no miss',
  (select (v ->> 'rebook')::boolean from rla where k = 'phone')
  and (select misses = 1 from public.care_members where id = (select id from ila where k = 'm')));

-- No notice and more than 20 minutes late: a no-show, even if the day could fit them; the place ends.
update public.care_members set status = 'ongoing', misses = 0, ended_reason = null, ended_at = null where id = (select id from ila where k = 'm');
select pg_temp.visit('30000000-0000-0000-0000-0000000d0a05', -25);
set role authenticated;
insert into rla select 'over', public.staff_late_arrival('30000000-0000-0000-0000-0000000d0a05', true, false, true);
reset role;
select pg_temp.check('LA8: no notice and more than 20 minutes late: a no-show, the place ends, no fee, and the text says so',
  (select (v ->> 'no_show')::boolean from rla where k = 'over')
  and (select status = 'no_show' from public.appointments where id = '30000000-0000-0000-0000-0000000d0a05')
  and (select status = 'ended' and ended_reason = 'Missed visit (no-show)' from public.care_members where id = (select id from ila where k = 'm'))
  and not exists (select 1 from public.balances where appointment_id = '30000000-0000-0000-0000-0000000d0a05')
  and exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000d0a05' and template = 'care_missed'
               and body like 'Hi Tardy! TEST Paws arrived more than 20 minutes after the visit time without notice, which counts as a missed visit. A visit missed without notice ends TEST Paws''s place in the Care Within Reach program.%'));

-- Regular visits keep the regular late fee.
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, created_at) values
  ('30000000-0000-0000-0000-0000000d0b01', '10000000-0000-0000-0000-0000000d0001', now() - interval '15 minutes', now() + interval '45 minutes', 'booked', now() - interval '9 days');
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values ('30000000-0000-0000-0000-0000000d0b01', '20000000-0000-0000-0000-0000000d0001', 'Groom', 120);
set session_replication_role = origin;
set role authenticated;
insert into rla select 'reg', public.staff_late_arrival('30000000-0000-0000-0000-0000000d0b01', true);
reset role;
select pg_temp.check('LA7: a regular (paid) visit still gets the regular $20 + HST late fee',
  (select (v ->> 'fee')::numeric = private.fee_hst(20) and v ->> 'program' is null from rla where k = 'reg')
  and exists (select 1 from public.balances where appointment_id = '30000000-0000-0000-0000-0000000d0b01' and kind = 'late_fee'));

reset request.jwt.claim.sub;
delete from public.tasks where title like 'Phone TEST Tardy%';
set session_replication_role = replica;
delete from public.balances where client_id = '10000000-0000-0000-0000-0000000d0001';
delete from public.staff_notes where body like '%TEST Tardy%';
delete from public.care_forgives where member_id in (select id from ila);
delete from public.care_offers where member_id in (select id from ila);
delete from public.care_visits where appointment_id::text like '30000000-0000-0000-0000-0000000d%';
delete from public.care_members where client_id = '10000000-0000-0000-0000-0000000d0001';
delete from public.messages where client_id = '10000000-0000-0000-0000-0000000d0001' or phone = '+19055557951';
delete from public.appointment_staff where appointment_id::text like '30000000-0000-0000-0000-0000000d%';
delete from public.appointment_items where appointment_id::text like '30000000-0000-0000-0000-0000000d%';
delete from public.visit_changes where appointment_id::text like '30000000-0000-0000-0000-0000000d%';
delete from public.requests where client_id = '10000000-0000-0000-0000-0000000d0001';
delete from public.appointments where client_id = '10000000-0000-0000-0000-0000000d0001';
delete from public.pets where client_id = '10000000-0000-0000-0000-0000000d0001';
delete from public.clients where id = '10000000-0000-0000-0000-0000000d0001';
set session_replication_role = origin;
delete from public.service_staff;
insert into public.service_staff select * from keepss4;
update public.app_settings a set value = k.value from keepla k where k.key = a.key;
