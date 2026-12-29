-- Tests: our reminders' own switch (off while DaySmart still sends them).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
create temp table keep_rs as select value from public.app_settings where key = 'texting';
update public.app_settings set value = value || '{"enabled": true, "test_only": false, "reminders": false}' where key = 'texting';
insert into public.clients (id, first_name, phone, link_code, is_test) values
  ('10000000-0000-0000-0000-0000005e0001', 'Remy', '905-555-0181', 'REMSWI2345', false),
  ('10000000-0000-0000-0000-0000005e0002', 'TEST Remy', '905-555-0182', 'REMSWI2346', true);
insert into public.appointments (id, client_id, starts_at, ends_at, status, created_at) values
  ('30000000-0000-0000-0000-0000005e0001', '10000000-0000-0000-0000-0000005e0001', now() + interval '72 hours', now() + interval '73 hours', 'booked', now() - interval '5 days'),
  ('30000000-0000-0000-0000-0000005e0002', '10000000-0000-0000-0000-0000005e0002', now() + interval '72 hours', now() + interval '73 hours', 'booked', now() - interval '5 days');
select private.queue_reminders();
select pg_temp.check('RS2: off = a real client gets no reminder', not exists (select 1 from public.messages
  where client_id = '10000000-0000-0000-0000-0000005e0001' and template = 'reminder_3day'));
select pg_temp.check('RS3: off = a TEST client still gets one, for testing', exists (select 1 from public.messages
  where client_id = '10000000-0000-0000-0000-0000005e0002' and template = 'reminder_3day' and status = 'queued'));
select private.queue_text('ready', null, '10000000-0000-0000-0000-0000005e0001');
select pg_temp.check('RS4: off = other texts still go', exists (select 1 from public.messages
  where client_id = '10000000-0000-0000-0000-0000005e0001' and template = 'ready' and status = 'queued'));
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
select public.staff_set_reminders(true);
select pg_temp.check('RS5: the staff screen knows they are on', (public.staff_texting_state() ->> 'reminders')::boolean);
reset role;
select private.queue_reminders();
select private.queue_reminders();
select pg_temp.check('RS6: on = the real client gets exactly one', (select count(*) from public.messages
  where client_id = '10000000-0000-0000-0000-0000005e0001' and template = 'reminder_3day' and status = 'queued') = 1);
set role authenticated;
select public.staff_set_reminders(false);
reset role;
select pg_temp.check('RS7: switching off drops the waiting reminder, and only that', (select status from public.messages
  where client_id = '10000000-0000-0000-0000-0000005e0001' and template = 'reminder_3day') = 'cancelled'
  and (select status from public.messages where client_id = '10000000-0000-0000-0000-0000005e0001' and template = 'ready') = 'queued'
  and (select status from public.messages where client_id = '10000000-0000-0000-0000-0000005e0002' and template = 'reminder_3day') = 'queued');
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c1';
set role authenticated;
do $$ begin
  perform public.staff_set_reminders(true);
  raise notice 'FAIL RS8: a client cannot use the switch';
exception when others then raise notice 'PASS RS8: a client cannot use the switch';
end $$;
reset role;
reset request.jwt.claim.sub;
update public.app_settings set value = (select value from keep_rs) where key = 'texting';
