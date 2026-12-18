-- Tests: STOP covers the phone number on every record that uses it. TEST data only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into public.clients (id, first_name, last_name, is_test, phone) values
  ('40300000-0000-0000-0000-000000000001', 'TEST Stop', 'One', true, '905-555-4031'),
  ('40300000-0000-0000-0000-000000000002', 'TEST Stop', 'Two', true, '(905) 555-4031'),
  ('40300000-0000-0000-0000-000000000003', 'TEST Stop', 'Other', true, '905-555-4032');
create temp table m403 (k text, id uuid);
select public.texts_incoming('+19055554031', 'Stop', 'STOP403-1', now());
select pg_temp.check('SP a: a STOP stops every record with that number',
  (select count(*) from public.clients where id in ('40300000-0000-0000-0000-000000000001', '40300000-0000-0000-0000-000000000002')
      and text_stopped_at is not null and not text_consent) = 2);
select pg_temp.check('SP b: a different number is untouched',
  (select text_stopped_at is null and text_consent from public.clients where id = '40300000-0000-0000-0000-000000000003'));
insert into m403 select 'one', private.queue_text('reminder_3day', null, '40300000-0000-0000-0000-000000000001', now());
insert into m403 select 'two', private.queue_text('reminder_3day', null, '40300000-0000-0000-0000-000000000002', now());
select pg_temp.check('SP c: no reminder is queued to the stopped phone for either record',
  not exists (select 1 from public.messages m join m403 x on x.id = m.id where m.status = 'queued'));
select public.texts_incoming('+19055554031', 'what time are you open', 'STOP403-2', now());
select pg_temp.check('SP d: nothing automatic goes to the number after STOP',
  not exists (select 1 from public.messages where phone = '+19055554031' and direction = 'outgoing' and status = 'queued'));
insert into public.clients (id, first_name, last_name, is_test, phone) values
  ('40300000-0000-0000-0000-000000000004', 'TEST Stop', 'Newcomer', true, '905 555 4031');
update public.clients set phone = '905-555-4031' where id = '40300000-0000-0000-0000-000000000003';
select pg_temp.check('SP e: a new record, or one that takes on the number, is stopped too',
  (select count(*) from public.clients where id in ('40300000-0000-0000-0000-000000000003', '40300000-0000-0000-0000-000000000004')
      and text_stopped_at is not null and not text_consent) = 2);
select public.texts_incoming('+19055554031', 'START', 'STOP403-3', now());
select pg_temp.check('SP f: START turns every record with that number back on',
  (select count(*) from public.clients where id::text like '40300000-0000-0000-0000-00000000000_'
      and text_stopped_at is null and text_consent) = 4);
