-- Tests: who sent a new client (a vet clinic's QR code, a friend, or how they found us). Optional; nothing else changes.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
create or replace function pg_temp.try(q text) returns text language plpgsql as
  $$ begin execute q; return 'ok'; exception when others then return sqlstate; end $$;
create temp table t (k text, v jsonb); grant all on t to anon, authenticated;
create function pg_temp.intake(p_name text, p_phone text, p_ref text) returns jsonb language sql as $$
  select jsonb_build_object('type', 'intake', 'name', p_name, 'phone', p_phone, 'email', 'sb@example.com', 'address', '1 Test St, Newmarket, ON',
    'pets', '[{"name":"Sentpup","type":"DOG","rabies":"YES","vetClinic":"King Animal Hospital (King City)"}]'::jsonb,
    'policies', '["Cancellation","Late arrival","Grooming and handling","Disclosure of concerns","Emergency veterinary care"]'::jsonb,
    'signedAs', p_name, 'privacyConsent', true, 'policyVersion', 'v3') || case when p_ref is null then '{}' else jsonb_build_object('referredBy', p_ref) end $$;
update public.requests set created_at = created_at - interval '1 day';   -- the flood guard counts earlier tests
set role anon;
insert into t select 'clinic', public.site_post(pg_temp.intake('Sentby One', '(905) 555-8801', 'King Animal Hospital (King City)'));
insert into t select 'blank', public.site_post(pg_temp.intake('Sentby Two', '(905) 555-8802', null));
insert into t select 'long', public.site_post(pg_temp.intake('Sentby Three', '(905) 555-8803', repeat('x', 500)));
insert into t select 'call', public.site_post('{"type":"callback","name":"Sentby Four","phone":"(905) 555-8804","referredBy":"King Animal Hospital (King City)"}');
insert into t select 'callblank', public.site_post('{"type":"callback","name":"Sentby Five","phone":"(905) 555-8805"}');
insert into t select 'anon', to_jsonb(pg_temp.try($$select public.staff_sent_by_summary(current_date, current_date)$$));
reset role;
select pg_temp.check('SB a: every form still goes through', (select bool_and((v ->> 'ok')::boolean) from t where k in ('clinic', 'blank', 'long', 'call', 'callblank')));
select pg_temp.check('SB b: the clinic is kept on the new client and the request',
  (select referred_by = 'King Animal Hospital (King City)' from public.clients where phone like '%555-8801')
  and (select details ->> 'referredBy' = 'King Animal Hospital (King City)' from public.requests where details ->> 'phone' like '%555-8801'));
select pg_temp.check('SB c: left blank stays blank, and a very long answer is cut',
  (select referred_by is null from public.clients where phone like '%555-8802') and (select length(referred_by) = 120 from public.clients where phone like '%555-8803'));
select pg_temp.check('SB d: a call-back request keeps it too, and only when given',
  (select details ->> 'referredBy' = 'King Animal Hospital (King City)' from public.requests where details ->> 'phone' like '%555-8804')
  and (select not details ? 'referredBy' from public.requests where details ->> 'phone' like '%555-8805'));
update public.clients set is_test = false where phone like '(905) 555-880_';
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
insert into t select 'sum', public.staff_sent_by_summary((now() at time zone 'America/Toronto')::date, (now() at time zone 'America/Toronto')::date);
insert into t select 'set', public.staff_update_client((select id from public.clients where phone like '%555-8802'), '{"referred_by":"a friend"}');
insert into t select 'other', public.staff_update_client((select id from public.clients where phone like '%555-8801'), '{"last_name":"Uno"}');
insert into t select 'clear', public.staff_update_client((select id from public.clients where phone like '%555-8803'), '{"referred_by":""}');
reset role; reset request.jwt.claim.sub;
select pg_temp.check('SB e: the report counts the clinic', exists (select 1 from t, jsonb_array_elements(v -> 'list') e where k = 'sum' and e ->> 'who' = 'King Animal Hospital (King City)' and (e ->> 'count')::int >= 1)
  and (select (v ->> 'new_clients')::int >= 3 and (v ->> 'not_said')::int >= 1 from t where k = 'sum'));
select pg_temp.check('SB f: staff can set and clear it, and other edits leave it alone',
  (select referred_by = 'a friend' from public.clients where phone like '%555-8802')
  and (select referred_by = 'King Animal Hospital (King City)' and last_name = 'Uno' from public.clients where phone like '%555-8801')
  and (select referred_by is null from public.clients where phone like '%555-8803'));
select pg_temp.check('SB g: the change is written down', exists (select 1 from public.detail_changes d join public.clients c on c.id = d.client_id
  where c.phone like '%555-8802' and d.field = 'Sent by' and d.new_value = 'a friend'));
select pg_temp.check('SB h: a visitor can''t see the counts', (select v = '"42501"' from t where k = 'anon'));
select private.merge_clients((select id from public.clients where phone like '%555-8803'), (select id from public.clients where phone like '%555-8801'));
select pg_temp.check('SB i: combining two copies keeps it', (select referred_by = 'King Animal Hospital (King City)' from public.clients where phone like '%555-8803'));
