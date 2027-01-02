-- Tests: "prefers a phone call" (optional; staff and the client can set it; no text changes).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
create or replace function pg_temp.try(q text) returns text language plpgsql as
  $$ begin execute q; return 'ok'; exception when others then return sqlstate; end $$;
create temp table t (k text, v jsonb); grant all on t to anon, authenticated;
insert into public.clients (id, first_name, last_name, phone, text_consent, link_code) values
  ('10000000-0000-0000-0000-0000ca110001', 'Calla', 'Ring', '(905) 555-7711', true, 'PREFCALL01'),
  ('10000000-0000-0000-0000-0000ca110002', 'Calla', 'Ring', '(905) 555-7712', true, 'PREFCALL02');
select pg_temp.check('PC a: nobody prefers a call until someone says so', not exists (select 1 from public.clients where prefers_call));
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
insert into t select 'on', public.staff_update_client('10000000-0000-0000-0000-0000ca110001', '{"prefers_call":true}');
insert into t select 'other', public.staff_update_client('10000000-0000-0000-0000-0000ca110001', '{"last_name":"Ringer"}');
reset role; reset request.jwt.claim.sub;
select pg_temp.check('PC b: staff can turn it on, and other edits leave it on',
  (select prefers_call and last_name = 'Ringer' from public.clients where id = '10000000-0000-0000-0000-0000ca110001'));
select pg_temp.check('PC c: the change is written down once', (select count(*) = 1 and min(new_value) = 'yes' from public.detail_changes
  where client_id = '10000000-0000-0000-0000-0000ca110001' and field = 'Prefers a phone call'));
select pg_temp.check('PC d: text reminders stay as they were', (select text_consent from public.clients where id = '10000000-0000-0000-0000-0000ca110001'));
set role anon;
insert into t select 'read', public.site_prefers_call('{"code":"PREFCALL01"}');
insert into t select 'off', public.site_prefers_call('{"code":"PREFCALL01","on":false}');
insert into t select 'clienton', public.site_prefers_call('{"code":"PREFCALL02","on":true}');
insert into t select 'bad', public.site_prefers_call('{"code":"NOPE","on":true}');
insert into t select 'anon', to_jsonb(pg_temp.try($$select public.staff_update_client('10000000-0000-0000-0000-0000ca110001', '{"prefers_call":true}')$$));
reset role;
select pg_temp.check('PC e: the client sees it and can change it', (select (v ->> 'on')::boolean from t where k = 'read')
  and not (select (v ->> 'on')::boolean from t where k = 'off') and (select (v ->> 'on')::boolean from t where k = 'clienton')
  and (select prefers_call from public.clients where id = '10000000-0000-0000-0000-0000ca110002')
  and not (select prefers_call from public.clients where id = '10000000-0000-0000-0000-0000ca110001'));
select pg_temp.check('PC f: a wrong code and a visitor are refused', (select v ->> 'ok' = 'false' from t where k = 'bad') and (select v = '"42501"' from t where k = 'anon'));
select private.merge_clients('10000000-0000-0000-0000-0000ca110001', '10000000-0000-0000-0000-0000ca110002');
select pg_temp.check('PC g: combining two copies keeps the yes', (select prefers_call from public.clients where id = '10000000-0000-0000-0000-0000ca110001'));
