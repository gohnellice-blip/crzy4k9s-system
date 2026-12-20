-- Tests: Pay it forward, the Community Care Fund (SH-27, Dec 19). TEST data only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
create or replace function pg_temp.svc(n text) returns uuid language sql security definer as $$ select id from public.services where name = n $$;
reset role;
insert into public.clients (id, first_name, phone, link_code) values
  ('10000000-0000-0000-0000-000000992a01', 'TEST Giver', '905-555-9921', 'GIVERS9921'),
  ('10000000-0000-0000-0000-000000992a02', 'TEST Family', '905-555-9922', 'FAMILY9922');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-000000992a01', '10000000-0000-0000-0000-000000992a01', 'TEST Bean', 'dog'),
  ('20000000-0000-0000-0000-000000992a02', '10000000-0000-0000-0000-000000992a02', 'TEST Moss', 'dog');
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap, agreed_total) values
  ('30000000-0000-0000-0000-000000992b01', '10000000-0000-0000-0000-000000992a01', now() + interval '5 days', now() + interval '5 days 2 hours', 'booked', true, 109.99),
  ('30000000-0000-0000-0000-000000992b02', '10000000-0000-0000-0000-000000992a01', now() - interval '3 hours', now() - interval '2 hours', 'done', true, 44),
  ('30000000-0000-0000-0000-000000992b03', '10000000-0000-0000-0000-000000992a02', now() - interval '5 hours', now() - interval '4 hours', 'done', true, 20),
  ('30000000-0000-0000-0000-000000992b04', '10000000-0000-0000-0000-000000992a01', now() + interval '9 days', now() + interval '9 days 1 hours', 'booked', true, 44);
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price) values
  ('30000000-0000-0000-0000-000000992b01', '20000000-0000-0000-0000-000000992a01', pg_temp.svc('Full Service, up to 20 lb'), 'Full Service, up to 20 lb', 109.99),
  ('30000000-0000-0000-0000-000000992b02', '20000000-0000-0000-0000-000000992a01', pg_temp.svc('Pay It Forward'), 'Pay It Forward', 25),
  ('30000000-0000-0000-0000-000000992b03', '20000000-0000-0000-0000-000000992a02', pg_temp.svc('Full Service, up to 20 lb'), 'Full Service, up to 20 lb', 109.99),
  ('30000000-0000-0000-0000-000000992b04', '20000000-0000-0000-0000-000000992a01', pg_temp.svc('Full Service, up to 20 lb'), 'Full Service, up to 20 lb', 44);
insert into public.goodwill (appointment_id, full_value, reason, charged) values ('30000000-0000-0000-0000-000000992b03', 109.99, 'program', 20);
insert into public.care_members (id, client_id, pet_id, status) values
  ('40000000-0000-0000-0000-000000992c01', '10000000-0000-0000-0000-000000992a02', '20000000-0000-0000-0000-000000992a02', 'waiting');
set session_replication_role = origin;
create temp table s992 (k text, j jsonb);
create temp table t992 (label text, ok boolean);
create temp table b992 as select private.care_fund_numbers() as j;   -- whatever other tests left behind
grant all on s992, t992, b992 to authenticated, anon;
create or replace function pg_temp.give(k text, ticket text, amount text, code text default 'GIVERS9921') returns void language sql as
  $$ insert into s992 select k, public.site_pay_forward(jsonb_build_object('code', code, 'ticket', '30000000-0000-0000-0000-000000992b' || ticket, 'amount', amount)) $$;

select pg_temp.check('PF a: the switch is off after the migration; the line exists at $10 and is not on the public price list',
  (select value::text = 'false' from public.app_settings where key = 'pay_it_forward')
  and (select base_price = 10 and not online_bookable and add_on_mode is null from public.services where name = 'Pay It Forward')
  and not exists (select 1 from jsonb_array_elements(to_jsonb(public.site_price_list())) x where x ->> 'name' = 'Pay It Forward'));
set role anon;
insert into s992 select 'off_fund', public.site_care_fund();
select pg_temp.give('off_give', '01', '10');
do $$ begin
  begin perform public.staff_care_fund(); insert into t992 values ('anon_staff', false); exception when others then insert into t992 values ('anon_staff', true); end;
end $$;
reset role;
select pg_temp.check('PF b: while off, the public numbers are hidden and giving is refused',
  (select j = '{"on": false}'::jsonb from s992 where k = 'off_fund') and (select j ->> 'error' = 'off' from s992 where k = 'off_give')
  and (select count(*) = 1 from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000992b01'));
select pg_temp.check('PF c: visitors cannot use the staff view', (select ok from t992 where label = 'anon_staff'));

update public.app_settings set value = 'true' where key = 'pay_it_forward';
set role anon;
insert into s992 select 'fund', public.site_care_fund();
select pg_temp.give('small', '01', '0.50');
select pg_temp.give('huge', '01', '501');
select pg_temp.give('words', '01', 'ten');
select pg_temp.give('other', '01', '10', 'FAMILY9922');
select pg_temp.give('past', '02', '10');
select pg_temp.give('ok', '01', '15');
select pg_temp.give('twice', '01', '5');
insert into s992 select 'state', public.site_pay_forward_state('GIVERS9921', '30000000-0000-0000-0000-000000992b01');
reset role;
select pg_temp.check('PF d: the public numbers are totals only: care given $89.99 and covered $25 from this test, one more pet waiting',
  (select (s.j ->> 'on')::boolean and (s.j ->> 'given')::numeric = (b.j ->> 'given')::numeric and (s.j ->> 'covered')::numeric = (b.j ->> 'covered')::numeric
          and (s.j ->> 'waiting')::int = (b.j ->> 'waiting')::int from s992 s, b992 b where s.k = 'fund')
  and (select (j ->> 'given')::numeric >= 89.99 and (j ->> 'covered')::numeric >= 25 and (j ->> 'waiting')::int >= 1 from b992)
  and (select count(*) = 6 from s992 s, jsonb_object_keys(s.j) where s.k = 'fund'));   -- on, year, given, given_estimate, covered, waiting
select pg_temp.check('PF e: under $1, over $500, not a number, another client''s visit and a past visit are refused',
  (select count(*) = 2 from s992 where k in ('small', 'huge') and j ->> 'error' = 'amount')
  and (select j ->> 'error' = 'bad' from s992 where k = 'words')
  and (select count(*) = 2 from s992 where k in ('other', 'past') and j ->> 'error' = 'visit'));
select pg_temp.check('PF f: $15 goes on the visit as a line, the agreed estimate moves by $15, and it is logged as the client''s own add',
  (select (j ->> 'ok')::boolean and (j ->> 'amount')::numeric = 15 from s992 where k = 'ok')
  and (select count(*) = 1 and max(quoted_price) = 15 and max(pet_id::text) = '20000000-0000-0000-0000-000000992a01' from public.appointment_items
        where appointment_id = '30000000-0000-0000-0000-000000992b01' and description = 'Pay It Forward')
  and (select agreed_total = 124.99 from public.appointments where id = '30000000-0000-0000-0000-000000992b01')
  and (select count(*) = 1 from public.visit_add_ons where appointment_id = '30000000-0000-0000-0000-000000992b01' and status = 'added' and mode = 'now' and price = 15));
select pg_temp.check('PF g: one per visit; the client sees their own amount',
  (select j ->> 'error' = 'already' from s992 where k = 'twice')
  and (select (j ->> 'ok')::boolean and (j ->> 'amount')::numeric = 15 and j ->> 'row' is not null from s992 where k = 'state'));
select pg_temp.check('PF h: a promise on a visit still to come is not counted as covered yet',
  (select (public.site_care_fund() ->> 'covered')::numeric = (j ->> 'covered')::numeric from b992));
set role anon;
insert into s992 select 'remove', public.site_add_on_remove(jsonb_build_object('code', 'GIVERS9921', 'row', (select j ->> 'row' from s992 where k = 'ok')));
reset role;
select pg_temp.check('PF i: the client can take it off again; the line and the $15 come off the estimate',
  (select (j ->> 'ok')::boolean from s992 where k = 'remove')
  and (select count(*) = 1 from public.appointment_items where appointment_id = '30000000-0000-0000-0000-000000992b01')
  and (select agreed_total = 109.99 from public.appointments where id = '30000000-0000-0000-0000-000000992b01'));
insert into public.estimate_approvals (appointment_id, client_id, old_total, new_total, reason, status)
  values ('30000000-0000-0000-0000-000000992b04', '10000000-0000-0000-0000-000000992a01', 44, 60, 'TEST', 'pending');
set role anon;
select pg_temp.give('held', '04', '10');
select pg_temp.give('again', '01', '25');
reset role;
select pg_temp.check('PF j: nothing can be added while an estimate we sent is waiting; adding again after removing works',
  (select j ->> 'error' = 'estimate' from s992 where k = 'held') and (select (j ->> 'ok')::boolean from s992 where k = 'again'));
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';   -- Shauntra
set role authenticated;
insert into s992 select 'staff', public.staff_care_fund();
reset role;
select pg_temp.check('PF k: staff see the numbers plus $25 promised on visits to come',
  (select (j ->> 'on')::boolean and (j ->> 'coming')::numeric >= 25 and (j ->> 'gifts')::int >= 1 from s992 where k = 'staff'));
delete from public.estimate_approvals where reason = 'TEST' and appointment_id = '30000000-0000-0000-0000-000000992b04';
delete from public.care_members where id = '40000000-0000-0000-0000-000000992c01';
update public.app_settings set value = 'false' where key = 'pay_it_forward';
