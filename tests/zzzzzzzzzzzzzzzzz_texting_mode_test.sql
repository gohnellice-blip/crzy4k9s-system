-- Tests: texting test mode, and clients switching text reminders off/on.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, link_code) values
  ('10000000-0000-0000-0000-00000000f8e1', 'TEST Ellice', '289-964-3341', 'ELLTEST234'),
  ('10000000-0000-0000-0000-00000000f8e2', 'Real', '905-555-0177', 'REALCL2345');
select pg_temp.check('new clients get text reminders by default',
  (select bool_and(text_consent) from public.clients where id in ('10000000-0000-0000-0000-00000000f8e1', '10000000-0000-0000-0000-00000000f8e2')));
update public.app_settings set value = value || '{"enabled": true, "test_only": true, "test_numbers": ["+12899643341"]}' where key = 'texting';
select private.queue_text('ready', null, '10000000-0000-0000-0000-00000000f8e1');
select private.queue_text('ready', null, '10000000-0000-0000-0000-00000000f8e2');
select pg_temp.check('test mode: the test number is queued', exists (select 1 from public.messages
  where client_id = '10000000-0000-0000-0000-00000000f8e1' and status = 'queued'));
select pg_temp.check('test mode: a real client is recorded as not sent', exists (select 1 from public.messages
  where client_id = '10000000-0000-0000-0000-00000000f8e2' and status = 'skipped' and error like 'Test mode%'));
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
do $$ begin
  perform public.staff_send_text('10000000-0000-0000-0000-00000000f8e2', 'hello');
  raise notice 'FAIL test mode refuses typing to a real client';
exception when others then raise notice 'PASS test mode refuses typing to a real client';
end $$;
select pg_temp.check('staff screen knows it''s in test mode', (public.staff_texting_state() ->> 'testOnly')::boolean);
select public.staff_texting_go_live();
select pg_temp.check('go live switches test mode off', not (public.staff_texting_state() ->> 'testOnly')::boolean);
select pg_temp.check('after going live a real client can be texted', public.staff_send_text('10000000-0000-0000-0000-00000000f8e2', 'hello') is not null);
reset role;
set role anon;
select pg_temp.check('client sees reminders are on', (public.site_texts('REALCL2345') ->> 'on')::boolean);
select pg_temp.check('switching off without the tick is refused',
  public.site_set_texts('{"code": "REALCL2345", "on": false}') ->> 'error' = 'needs_ack');
select pg_temp.check('switching off with the tick works',
  not (public.site_set_texts('{"code": "REALCL2345", "on": false, "understood": true}') ->> 'on')::boolean);
reset role;
select pg_temp.check('staff get a note, and waiting texts are dropped',
  exists (select 1 from public.requests where client_id = '10000000-0000-0000-0000-00000000f8e2' and details ->> 'notes' like 'Turned text reminders OFF%')
  and not exists (select 1 from public.messages where client_id = '10000000-0000-0000-0000-00000000f8e2' and status = 'queued'));
set role anon;
select pg_temp.check('switching back on is one tap', (public.site_set_texts('{"code": "REALCL2345", "on": true}') ->> 'on')::boolean);
reset role;
update public.app_settings set value = value || '{"enabled": false, "test_only": true}' where key = 'texting';
