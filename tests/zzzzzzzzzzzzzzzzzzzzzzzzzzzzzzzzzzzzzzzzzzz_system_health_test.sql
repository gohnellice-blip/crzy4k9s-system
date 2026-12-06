-- Tests: paste-in 81 (Needs attention box).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, text_consent, link_code) values
  ('10000000-0000-0000-0000-0000000081a1', 'Quin', '905-555-0811', true, 'QUINQUIN81');
insert into public.messages (client_id, direction, phone, body, template, status, send_after, created_at, error) values
  ('10000000-0000-0000-0000-0000000081a1', 'outgoing', '+19055550811', 'x', 'typed', 'failed', now() - interval '1 hour', now() - interval '1 hour', 'Quo said 402'),
  ('10000000-0000-0000-0000-0000000081a1', 'outgoing', '+19055550811', 'y', 'typed', 'queued', now() - interval '1 hour', now() - interval '1 hour', null),
  ('10000000-0000-0000-0000-0000000081a1', 'incoming', '+19055550811', 'hello?', null, 'received', null, now() - interval '2 days', null);
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('Needs attention lists failed texts, stuck texts and old unread client texts',
  (select count(*) from jsonb_array_elements(public.staff_system_health()) i
    where i ->> 'text' like '%didn''t send in the last 2 days%'
       or i ->> 'text' like '%stuck waiting to send%'
       or i ->> 'text' like '%waiting more than a day for you to read%') = 3);
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c1';
do $$ begin
  perform public.staff_system_health();
  raise notice 'FAIL clients can''t see the Needs attention box';
exception when others then raise notice 'PASS clients can''t see the Needs attention box';
end $$;
reset role;
delete from public.messages where client_id = '10000000-0000-0000-0000-0000000081a1';
