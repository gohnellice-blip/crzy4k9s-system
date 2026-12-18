-- Tests: the same text to the same client within 10 seconds is sent once.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
create temp table keep_texting as select value from public.app_settings where key = 'texting';
grant select on keep_texting to authenticated;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}'::jsonb where key = 'texting';
insert into public.clients (id, first_name, phone, link_code, is_test) values
  ('43300000-0000-0000-0000-0000000000c1', 'TEST Send Once', '905-555-0434', 'SENDONCE23', true);

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
set role authenticated;
select pg_temp.check('SO a: a double tap returns the same text, not a second one',
  public.staff_send_text('43300000-0000-0000-0000-0000000000c1', 'TEST see you soon')
  = public.staff_send_text('43300000-0000-0000-0000-0000000000c1', 'TEST see you soon'));
select public.staff_send_text('43300000-0000-0000-0000-0000000000c1', 'TEST a different message');
reset role;
select pg_temp.check('SO b: one copy of the repeated text is queued, and different words still go',
  (select count(*) from public.messages where client_id = '43300000-0000-0000-0000-0000000000c1' and body = 'TEST see you soon') = 1
  and (select count(*) from public.messages where client_id = '43300000-0000-0000-0000-0000000000c1') = 2);

update public.messages set created_at = now() - interval '11 seconds' where client_id = '43300000-0000-0000-0000-0000000000c1';
set role authenticated;
select public.staff_send_text('43300000-0000-0000-0000-0000000000c1', 'TEST see you soon');
reset role;
select pg_temp.check('SO c: the same words again later (after 10 seconds) do send',
  (select count(*) from public.messages where client_id = '43300000-0000-0000-0000-0000000000c1' and body = 'TEST see you soon') = 2);

update public.app_settings set value = (select value from keep_texting) where key = 'texting';
reset request.jwt.claim.sub;
