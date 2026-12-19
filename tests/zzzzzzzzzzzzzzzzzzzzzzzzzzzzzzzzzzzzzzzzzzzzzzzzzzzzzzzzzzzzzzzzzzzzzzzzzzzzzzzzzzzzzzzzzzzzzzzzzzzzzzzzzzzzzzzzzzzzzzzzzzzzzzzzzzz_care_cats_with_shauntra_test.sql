-- Tests: Care Within Reach go-live check (Dec 19). Cats are strictly Shauntra's, and the monthly flow from
-- application to a second miss. Pretend (TEST) households only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
create temp table keepcs as select key, value from public.app_settings where key in ('care_program', 'texting', 'client_login_required');
create temp table keepss as select * from public.service_staff;
select private.assign_service_staff();
update public.app_settings set value = value || '{"applications": "on", "auto_offer": true}' where key = 'care_program';
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
update public.app_settings set value = 'false'::jsonb where key = 'client_login_required';
insert into public.clients (id, first_name, phone, link_code, text_consent) values
  ('10000000-0000-0000-0000-0000000e2e01', 'TEST EtoeCat', '905-555-7901', 'ETOECAT901', true),
  ('10000000-0000-0000-0000-0000000e2e02', 'TEST EtoeDog', '905-555-7902', 'ETOEDOG902', true);
insert into public.pets (id, client_id, name, species, weight_lbs) values
  ('20000000-0000-0000-0000-0000000e2e01', '10000000-0000-0000-0000-0000000e2e01', 'TEST Mittens', 'cat', 9),
  ('20000000-0000-0000-0000-0000000e2e02', '10000000-0000-0000-0000-0000000e2e02', 'TEST Rex', 'dog', 20);
create temp table rcs (k text, v jsonb);
create temp table tcs (k text, ok boolean);
grant all on rcs, tcs to authenticated, anon;

set role anon;
select pg_temp.check('CCS1: a cat and a dog apply, both asking for Monthly Care Within Reach',
  (public.site_care_apply('{"code": "ETOECAT901", "pet": "20000000-0000-0000-0000-0000000e2e01", "pick": 0, "honour": true, "agree": true, "signed_as": "TEST EtoeCat", "monthly": true, "needs": ["matting"]}') ->> 'ok')::boolean
  and (public.site_care_apply('{"code": "ETOEDOG902", "pet": "20000000-0000-0000-0000-0000000e2e02", "pick": 25, "honour": true, "agree": true, "signed_as": "TEST EtoeDog", "monthly": true, "needs": ["nails"]}') ->> 'ok')::boolean);
reset role;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
select public.staff_care_action(id, 'waiting') from public.care_members where client_id in ('10000000-0000-0000-0000-0000000e2e01', '10000000-0000-0000-0000-0000000e2e02');
-- The cat is first on the list (urgent). An open Ellice time for "Any pet" goes to the dog, never the cat.
insert into rcs select 'ellice', public.staff_care_offer_time('00000000-0000-0000-0000-00000000000e',
  (date_trunc('day', now() at time zone 'America/Toronto') + interval '9 days 10 hours') at time zone 'America/Toronto', 60, null, true);
reset role;
select pg_temp.check('CCS2: an open Ellice time for any pet skips the cat (cats are Shauntra''s) and goes to the dog',
  (select v ->> 'to' from rcs where k = 'ellice') = 'TEST Rex');
update public.care_offers set status = 'closed';
set role authenticated;
insert into rcs select 'shauntra', public.staff_care_offer_time('00000000-0000-0000-0000-00000000000a',
  (date_trunc('day', now() at time zone 'America/Toronto') + interval '9 days 10 hours') at time zone 'America/Toronto', 60, null, true);
reset role;
select pg_temp.check('CCS3: an open Shauntra time goes to the cat, and the text says when to answer by',
  (select v ->> 'to' from rcs where k = 'shauntra') = 'TEST Mittens'
  and exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-0000000e2e01' and template = 'care_offer' and body like '%Reply YES by%'));
select public.texts_incoming('905-555-7901', 'Yes!', 'ccs-yes-1');
create temp table apcs as select v.appointment_id as id from public.care_visits v join public.care_members m on m.id = v.member_id
 where m.pet_id = '20000000-0000-0000-0000-0000000e2e01';
select pg_temp.check('CCS4: YES books the Care Day Visit with Shauntra, and they get the usual "is booked" text',
  (select count(*) = 1 from apcs a join public.appointment_staff s on s.appointment_id = a.id where s.staff_id = '00000000-0000-0000-0000-00000000000a')
  and exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-0000000e2e01' and template = 'approved'));
update public.appointments set status = 'done' where id = (select id from apcs);
select pg_temp.check('CCS5: after the visit the cat leaves the waiting list',
  (select status = 'served' from public.care_members where pet_id = '20000000-0000-0000-0000-0000000e2e01'));

-- Monthly: Ellice picked as the cat's groomer asks first; Shauntra goes straight through.
set role authenticated;
select public.staff_care_save(jsonb_build_object('id', id, 'need', need, 'pick', pick, 'staff', '00000000-0000-0000-0000-00000000000e'))
  from public.care_members where pet_id = '20000000-0000-0000-0000-0000000e2e01';
do $$ begin
  begin perform public.staff_care_action((select id from public.care_members where pet_id = '20000000-0000-0000-0000-0000000e2e01'), 'ongoing');
    insert into tcs values ('ong', false);
  exception when others then insert into tcs values ('ong', sqlerrm = 'care_cat_groomer'); end;
end $$;
select public.staff_care_save(jsonb_build_object('id', id, 'need', need, 'pick', pick, 'staff', '00000000-0000-0000-0000-00000000000a'))
  from public.care_members where pet_id = '20000000-0000-0000-0000-0000000e2e01';
select public.staff_care_action((select id from public.care_members where pet_id = '20000000-0000-0000-0000-0000000e2e01'), 'ongoing');
reset role;
select pg_temp.check('CCS6: a cat in Monthly with Ellice asks first; with Shauntra it goes through',
  (select ok from tcs where k = 'ong')
  and (select status = 'ongoing' from public.care_members where pet_id = '20000000-0000-0000-0000-0000000e2e01'));

-- Three monthly visits, 4 weeks apart, with Shauntra; one more with Ellice to check the warning.
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status)
select ('30000000-0000-0000-0000-0000000e2f0' || n)::uuid, '10000000-0000-0000-0000-0000000e2e01',
       now() + make_interval(days => 28 * n), now() + make_interval(days => 28 * n) + interval '20 minutes', 'booked'
  from generate_series(1, 4) n;
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price, planned_minutes)
select ('30000000-0000-0000-0000-0000000e2f0' || n)::uuid, '20000000-0000-0000-0000-0000000e2e01', 'TEST nails, eyes, ears', 25, 20 from generate_series(1, 4) n;
insert into public.appointment_staff
select ('30000000-0000-0000-0000-0000000e2f0' || n)::uuid,
       case when n = 4 then '00000000-0000-0000-0000-00000000000e' else '00000000-0000-0000-0000-00000000000a' end::uuid from generate_series(1, 4) n;
set session_replication_role = origin;
set role authenticated;
select public.staff_care_tag(('30000000-0000-0000-0000-0000000e2f0' || n)::uuid,
       (select id from public.care_members where pet_id = '20000000-0000-0000-0000-0000000e2e01'), 'maintenance') from generate_series(1, 3) n;
do $$ begin
  begin perform public.staff_care_tag('30000000-0000-0000-0000-0000000e2f04',
          (select id from public.care_members where pet_id = '20000000-0000-0000-0000-0000000e2e01'), 'maintenance');
    insert into tcs values ('tag', false);
  exception when others then insert into tcs values ('tag', sqlerrm = 'care_cat_groomer'); end;
end $$;
select pg_temp.check('CCS7: marking a cat''s monthly visit booked with Ellice asks first',
  (select ok from tcs where k = 'tag'));
insert into rcs select 'for', public.staff_care_for('10000000-0000-0000-0000-0000000e2e01', '30000000-0000-0000-0000-0000000e2f01');
reset role;
select pg_temp.check('CCS8: Cash out gets the set $10 for a monthly visit, and monthly visits use no Care Day spot',
  ((select v from rcs where k = 'for') #>> '{visit,price}')::numeric = 10
  and private.care_spots_used('00000000-0000-0000-0000-00000000000a', (now() + interval '28 days')::date) = 0);
set role authenticated;
update public.appointments set starts_at = starts_at + interval '2 days', ends_at = ends_at + interval '2 days'
 where id = '30000000-0000-0000-0000-0000000e2f01';
reset role;
select pg_temp.check('CCS9: a move with plenty of notice is not a miss',
  (select misses = 0 from public.care_members where pet_id = '20000000-0000-0000-0000-0000000e2e01'));
select set_config('app.cancel_told_at', ((select starts_at from public.appointments where id = '30000000-0000-0000-0000-0000000e2f01') - interval '10 hours')::text, false);
set role authenticated;
update public.appointments set status = 'cancelled', cancelled_at = now() where id = '30000000-0000-0000-0000-0000000e2f01';
reset role;
select set_config('app.cancel_told_at', '', false);
select pg_temp.check('CCS10: a late cancel is one miss; the pet stays in Monthly and no offer text goes out for a monthly time',
  (select misses = 1 and status = 'ongoing' from public.care_members where pet_id = '20000000-0000-0000-0000-0000000e2e01')
  and not exists (select 1 from public.care_offers where appointment_id = '30000000-0000-0000-0000-0000000e2f01'));
set role authenticated;
update public.appointments set status = 'no_show' where id = '30000000-0000-0000-0000-0000000e2f02';
reset role;
select pg_temp.check('CCS11: a second miss ends the monthly place',
  (select status = 'ended' and misses = 2 from public.care_members where pet_id = '20000000-0000-0000-0000-0000000e2e01'));

-- NO always gets a reply, and the pet keeps its place.
update public.care_offers set status = 'closed';
set role authenticated;
insert into rcs select 'dog', public.staff_care_offer_time('00000000-0000-0000-0000-00000000000e',
  (date_trunc('day', now() at time zone 'America/Toronto') + interval '10 days 10 hours') at time zone 'America/Toronto', 60, 'dog', true);
reset role;
select public.texts_incoming('905-555-7902', 'no thanks', 'ccs-no-1');
select pg_temp.check('CCS12: NO gets a reply and the dog keeps its place on the list',
  exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-0000000e2e02' and template = 'care_offer_no')
  and (select status = 'waiting' from public.care_members where pet_id = '20000000-0000-0000-0000-0000000e2e02'));

reset request.jwt.claim.sub;
set session_replication_role = replica;
delete from public.care_members where client_id in ('10000000-0000-0000-0000-0000000e2e01', '10000000-0000-0000-0000-0000000e2e02');
delete from public.messages where client_id in ('10000000-0000-0000-0000-0000000e2e01', '10000000-0000-0000-0000-0000000e2e02');
delete from public.appointments where client_id in ('10000000-0000-0000-0000-0000000e2e01', '10000000-0000-0000-0000-0000000e2e02');
set session_replication_role = origin;
delete from public.service_staff;
insert into public.service_staff select * from keepss;
update public.app_settings a set value = k.value from keepcs k where k.key = a.key;
