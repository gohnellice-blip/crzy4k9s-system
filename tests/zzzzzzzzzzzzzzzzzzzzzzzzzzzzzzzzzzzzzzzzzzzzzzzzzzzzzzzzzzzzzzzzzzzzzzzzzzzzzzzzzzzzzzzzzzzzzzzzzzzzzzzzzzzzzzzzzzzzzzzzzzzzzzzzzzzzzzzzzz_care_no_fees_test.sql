-- Tests: Care Within Reach visits never carry a fee; a late cancel moves the pet to the bottom of the list, a no-show
-- ends the place (Dec 20). TEST household only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
create temp table keepnf as select key, value from public.app_settings where key in ('texting');
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into public.clients (id, first_name, phone, link_code, text_consent) values
  ('10000000-0000-0000-0000-0000000e0001', 'TEST Calm', '905-555-7961', 'CALM7961', true);
insert into public.pets (id, client_id, name, species, weight_lbs) values
  ('20000000-0000-0000-0000-0000000e0001', '10000000-0000-0000-0000-0000000e0001', 'TEST Fluff', 'dog', 12);
create temp table inf (k text, id uuid);
grant all on inf to authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
insert into inf select 'm', public.staff_care_save('{"pet": "20000000-0000-0000-0000-0000000e0001", "need": "overdue", "pick": 0, "staff": "00000000-0000-0000-0000-00000000000e"}');
select public.staff_care_action((select id from inf where k = 'm'), 'waiting');
reset role;
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, created_at) values
  ('30000000-0000-0000-0000-0000000e0a01', '10000000-0000-0000-0000-0000000e0001', now() + interval '10 hours', now() + interval '11 hours', 'booked', now() - interval '9 days'),
  ('30000000-0000-0000-0000-0000000e0a02', '10000000-0000-0000-0000-0000000e0001', now() - interval '1 hour', now(), 'booked', now() - interval '9 days'),
  ('30000000-0000-0000-0000-0000000e0b01', '10000000-0000-0000-0000-0000000e0001', now() + interval '10 hours', now() + interval '11 hours', 'booked', now() - interval '9 days');
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values
  ('30000000-0000-0000-0000-0000000e0a01', '20000000-0000-0000-0000-0000000e0001', 'Care Day', 0),
  ('30000000-0000-0000-0000-0000000e0a02', '20000000-0000-0000-0000-0000000e0001', 'Care Day', 30),
  ('30000000-0000-0000-0000-0000000e0b01', '20000000-0000-0000-0000-0000000e0001', 'Groom', 100);
insert into public.appointment_staff values ('30000000-0000-0000-0000-0000000e0a01', '00000000-0000-0000-0000-00000000000e'),
  ('30000000-0000-0000-0000-0000000e0a02', '00000000-0000-0000-0000-00000000000e'), ('30000000-0000-0000-0000-0000000e0b01', '00000000-0000-0000-0000-00000000000e');
insert into public.care_visits (appointment_id, member_id, kind, staff_id) values
  ('30000000-0000-0000-0000-0000000e0a01', (select id from inf where k = 'm'), 'reset', '00000000-0000-0000-0000-00000000000e'),
  ('30000000-0000-0000-0000-0000000e0a02', (select id from inf where k = 'm'), 'reset', '00000000-0000-0000-0000-00000000000e');
set session_replication_role = origin;

select pg_temp.check('NF1: a program visit cancelled with 10 hours'' notice has no fee; a regular visit still does',
  (select (private.fee_decision('30000000-0000-0000-0000-0000000e0a01', 'cancel') ->> 'full_fee')::numeric = 0)
  and (select (private.fee_decision('30000000-0000-0000-0000-0000000e0a02', 'no_show') ->> 'full_fee')::numeric = 0)
  and (select private.fee_decision('30000000-0000-0000-0000-0000000e0a01', 'cancel') ->> 'reason' like 'Care Within Reach visit: no fees.%')
  and (select (private.fee_decision('30000000-0000-0000-0000-0000000e0b01', 'cancel') ->> 'full_fee')::numeric > 0));
set role authenticated;
update public.appointments set status = 'cancelled', cancelled_at = now() where id = '30000000-0000-0000-0000-0000000e0a01';
reset role;
select pg_temp.check('NF2: the late cancel: no fee, no fee line in the text, and the pet moves to the bottom of the list',
  not exists (select 1 from public.balances where appointment_id = '30000000-0000-0000-0000-0000000e0a01')
  and not exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000e0a01' and body like '%fee%')
  and (select misses = 1 and status = 'waiting' from public.care_members where id = (select id from inf where k = 'm'))
  and exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000e0a01' and template = 'care_missed'
               and body like '%with less than 48 hours'' notice. This counts as a missed visit, so TEST Fluff moves to the bottom of the Care Within Reach list.%'));
set role authenticated;
select public.mark_no_show('30000000-0000-0000-0000-0000000e0a02');
reset role;
select pg_temp.check('NF3: a no-show: no fee, and the place ends right away',
  not exists (select 1 from public.balances where appointment_id = '30000000-0000-0000-0000-0000000e0a02')
  and (select status = 'ended' and ended_reason = 'Missed visit (no-show)' from public.care_members where id = (select id from inf where k = 'm'))
  and exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000e0a02' and template = 'care_missed'
               and body like 'Hi Calm! We missed TEST Fluff today. Because there was no notice, TEST Fluff''s place in the Care Within Reach program has ended.%'));

reset request.jwt.claim.sub;
set session_replication_role = replica;
delete from public.balances where client_id = '10000000-0000-0000-0000-0000000e0001';
delete from public.care_offers where member_id in (select id from inf);
delete from public.care_visits where appointment_id::text like '30000000-0000-0000-0000-0000000e%';
delete from public.care_members where client_id = '10000000-0000-0000-0000-0000000e0001';
delete from public.messages where client_id = '10000000-0000-0000-0000-0000000e0001' or phone = '+19055557961';
delete from public.appointment_staff where appointment_id::text like '30000000-0000-0000-0000-0000000e%';
delete from public.appointment_items where appointment_id::text like '30000000-0000-0000-0000-0000000e%';
delete from public.visit_changes where appointment_id::text like '30000000-0000-0000-0000-0000000e%';
delete from public.requests where client_id = '10000000-0000-0000-0000-0000000e0001';
delete from public.appointments where client_id = '10000000-0000-0000-0000-0000000e0001';
delete from public.pets where client_id = '10000000-0000-0000-0000-0000000e0001';
delete from public.clients where id = '10000000-0000-0000-0000-0000000e0001';
set session_replication_role = origin;
update public.app_settings a set value = k.value from keepnf k where k.key = a.key;
