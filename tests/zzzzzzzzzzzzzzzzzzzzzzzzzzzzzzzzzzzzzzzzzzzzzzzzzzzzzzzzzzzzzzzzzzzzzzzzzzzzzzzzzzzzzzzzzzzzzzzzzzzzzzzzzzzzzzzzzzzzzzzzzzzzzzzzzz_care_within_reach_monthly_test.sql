-- Tests: Care Within Reach monthly care is its own opt-in section of the form (Dec 19). Pretend (TEST) household only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, link_code) values
  ('10000000-0000-0000-0000-000000ce0a01', 'TEST ReachM', '905-555-7811', 'REACHM7811');
insert into public.pets (id, client_id, name, species, weight_lbs) values
  ('20000000-0000-0000-0000-000000ce0a01', '10000000-0000-0000-0000-000000ce0a01', 'TEST Ivy', 'dog', 12),
  ('20000000-0000-0000-0000-000000ce0a02', '10000000-0000-0000-0000-000000ce0a01', 'TEST Oak', 'dog', 14);
create temp table keepce as select key, value from public.app_settings where key = 'care_program';
update public.app_settings set value = value || '{"applications": "on"}' where key = 'care_program';

select pg_temp.check('CWM1: the form has 9 points, none about style or length, and monthly care is its own section with its own tick',
  (select jsonb_array_length(value -> 'points') = 9 and value::text not like '%style or a length%'
      and value #>> '{monthly,title}' = 'Monthly Care Within Reach (optional)' and value #>> '{monthly,tick}' is not null
      and not exists (select 1 from jsonb_array_elements(value -> 'points') p where p ->> 0 ilike '%monthly%')
     from public.app_settings where key = 'care_form'));
select pg_temp.check('CWM1b: version 3: who it is for, the right to change or end, and a recommended full groom may pause monthly visits',
  (select value ->> 'version' like '%form v%' and jsonb_array_length(value -> 'points') = 9
      and value #>> '{points,8,1}' like '%not on a regular paid grooming schedule%' and value #>> '{points,8,1}' like '%at any time and for any reason%'
      and value #>> '{monthly,text}' like '%and we may pause the monthly visits until it has been done.' and value #>> '{monthly,text}' not like '%You can say no%'
     from public.app_settings where key = 'care_form'));
select pg_temp.check('CWM1c: version 7: point 6 says reply C to confirm 24 hours before, like every reminder text (never "reply YES"); point 7 has the running-late rule',
  (select value ->> 'version' like '%form v7%' and value #>> '{points,6,1}' like '%On a second occurrence, your pet''s place in the program ends. A visit missed without notice, unless there were truly extenuating circumstances, ends your pet''s place in the program. There are no cancellation or late fees in this program.%' and value #>> '{points,6,1}' like '%More than 20 minutes late without notice counts as a visit missed without notice.' and value #>> '{points,6,1}' not like '%second time%' and value #>> '{points,5,1}' like '%Please reply C to confirm at least 24 hours before. If we don''t hear back by then, the spot goes to the next pet waiting and it counts as a missed visit.%'
      and value::text not ilike '%however late%'
      and value::text not like '%reply YES at least%' and jsonb_array_length(value -> 'points') = 9
      and value #>> '{points,6,1}' like '%Running late? Text us before your visit time. We''ll still do the visit if the day allows, and if we can''t, we''ll find you a new time.%'
      and value #>> '{points,6,1}' not like '%10 minutes%'
      and value #>> '{monthly,text}' like '%Monthly visits are booked ahead for the year, like our regular clients. It is not an occasional%'
     from public.app_settings where key = 'care_form'));
set role anon;
select pg_temp.check('CWM2: an application that ticks monthly care, and one that does not, are both taken',
  (public.site_care_apply('{"code": "REACHM7811", "pet": "20000000-0000-0000-0000-000000ce0a01", "pick": 25, "honour": true, "agree": true, "signed_as": "TEST ReachM", "monthly": true}') ->> 'ok')::boolean
  and (public.site_care_apply('{"code": "REACHM7811", "pet": "20000000-0000-0000-0000-000000ce0a02", "pick": 25, "honour": true, "agree": true, "signed_as": "TEST ReachM"}') ->> 'ok')::boolean);
reset role;
select pg_temp.check('CWM3: the answer is kept with each pet, and the signed version is the new form',
  (select monthly_ask and consent_version like '%form v%' from public.care_members where pet_id = '20000000-0000-0000-0000-000000ce0a01')
  and (select not monthly_ask from public.care_members where pet_id = '20000000-0000-0000-0000-000000ce0a02'));
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
select pg_temp.check('CWM4: staff see who asked for monthly care on the application',
  (select count(*) = 1 from jsonb_array_elements(public.staff_care_board() -> 'applied') x where (x ->> 'monthly_ask')::boolean and x ->> 'pet' = 'TEST Ivy'));
reset role;
insert into public.appointments (id, client_id, starts_at, ends_at, status)
values ('30000000-0000-0000-0000-000000ce0b01', '10000000-0000-0000-0000-000000ce0a01', now() - interval '60 days', now() - interval '60 days' + interval '1 hour', 'done');
insert into public.appointment_items (appointment_id, pet_id, description) values ('30000000-0000-0000-0000-000000ce0b01', '20000000-0000-0000-0000-000000ce0a02', 'TEST regular visit');
set role authenticated;
select pg_temp.check('CWM5: staff see that a pet has had a regular visit in the last 12 months (the program is not for pets on a paid schedule)',
  (select (x ->> 'paid_visits')::int = 1 from jsonb_array_elements(public.staff_care_board() -> 'applied') x where x ->> 'pet' = 'TEST Oak')
  and (select (x ->> 'paid_visits')::int = 0 from jsonb_array_elements(public.staff_care_board() -> 'applied') x where x ->> 'pet' = 'TEST Ivy'));
reset role;
delete from public.appointments where id = '30000000-0000-0000-0000-000000ce0b01';
reset request.jwt.claim.sub;
update public.app_settings a set value = k.value from keepce k where k.key = a.key;
delete from public.care_members where client_id = '10000000-0000-0000-0000-000000ce0a01';
