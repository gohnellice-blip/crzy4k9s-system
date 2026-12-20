-- Tests: Care Within Reach visits never carry a fee; a short-notice change or no-show is a missed visit (Dec 20).
-- Pretend (TEST) household only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
create temp table keepnf as select key, value from public.app_settings where key in ('texting');
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into public.clients (id, first_name, phone, link_code, text_consent) values
  ('10000000-0000-0000-0000-00000e7f0001', 'TEST Nora', '905-555-2971', 'NOFEES2971', true);
insert into public.pets (id, client_id, name, species, weight_lbs) values
  ('20000000-0000-0000-0000-00000e7f0001', '10000000-0000-0000-0000-00000e7f0001', 'TEST Fern', 'cat', 10);
create temp table inf (k text, id uuid);
grant all on inf to authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
set role authenticated;
insert into inf select 'm', public.staff_care_save('{"pet": "20000000-0000-0000-0000-00000e7f0001", "need": "maintenance", "pick": 0, "staff": "00000000-0000-0000-0000-00000000000a"}');
select public.staff_care_action((select id from inf where k = 'm'), 'ongoing');
reset role;
create or replace function pg_temp.visit(p_id uuid, p_hours int) returns void language plpgsql as $$ begin
  set session_replication_role = replica;
  insert into public.appointments (id, client_id, starts_at, ends_at, status, created_at)
  values (p_id, '10000000-0000-0000-0000-00000e7f0001', now() + make_interval(hours => p_hours), now() + make_interval(hours => p_hours, mins => 30), 'booked', now() - interval '9 days');
  insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values (p_id, '20000000-0000-0000-0000-00000e7f0001', 'Touch-Up', 10);
  insert into public.appointment_staff values (p_id, '00000000-0000-0000-0000-00000000000a');
  insert into public.care_visits (appointment_id, member_id, kind, staff_id)
  values (p_id, (select id from inf where k = 'm'), 'maintenance', '00000000-0000-0000-0000-00000000000a');
  set session_replication_role = origin;
end $$;

select pg_temp.visit('30000000-0000-0000-0000-00000e7f0a01', 20);
select pg_temp.check('NF1: a program visit cancelled 20 hours ahead: no fee, and the preview says it counts as a missed visit',
  (select (d ->> 'full_fee')::numeric = 0 and d ->> 'reason' like 'Care Within Reach visit: no fee. Less than 48 hours%'
     from (select private.fee_decision('30000000-0000-0000-0000-00000e7f0a01', 'cancel') d) x));
set role anon;
select public.site_cancel('{"code": "NOFEES2971", "ticket": "30000000-0000-0000-0000-00000e7f0a01", "fee": 0, "acknowledged": true}');
reset role;
select pg_temp.check('NF2: the client cancels online: no fee owed, one missed visit, and the cancelled text has no fee line',
  not exists (select 1 from public.balances where appointment_id = '30000000-0000-0000-0000-00000e7f0a01')
  and (select misses = 1 from public.care_members where id = (select id from inf where k = 'm'))
  and exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-00000e7f0a01' and template = 'cancelled' and body not like '%fee%')
  and exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-00000e7f0a01' and template = 'care_missed'));

select pg_temp.visit('30000000-0000-0000-0000-00000e7f0a02', -1);
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
set role authenticated;
create temp table nsf as select public.mark_no_show('30000000-0000-0000-0000-00000e7f0a02') as fee;
reset role;
select pg_temp.check('NF3: a no-show on a program visit: $0, no fee owed, and it counts as the second missed visit',
  (select fee = 0 from nsf)
  and not exists (select 1 from public.balances where appointment_id = '30000000-0000-0000-0000-00000e7f0a02')
  and (select misses = 2 and status = 'ended' from public.care_members where id = (select id from inf where k = 'm')));

set session_replication_role = replica;
update public.appointments set pickup_due_at = now() - interval '2 hours', ready_at = now() - interval '3 hours', status = 'booked'
 where id = '30000000-0000-0000-0000-00000e7f0a02';
set session_replication_role = origin;
select pg_temp.check('NF4: no late pickup fee on a program visit',
  (private.late_pickup_decision('30000000-0000-0000-0000-00000e7f0a02', now()) ->> 'late')::boolean = false);

update public.app_settings a set value = k.value from keepnf k where a.key = k.key;
