-- Tests: messages between staff.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';  -- Shauntra
insert into public.staff_notes (id, author_id, body, to_id, urgent)
values ('30000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000000a', 'Your cat is running late', '00000000-0000-0000-0000-00000000000e', true);
select public.ack_staff_message('30000000-0000-0000-0000-0000000000a1');
select pg_temp.check('the sender can take back (clear) their own message',
  (select done from public.staff_notes where id = '30000000-0000-0000-0000-0000000000a1'));
update public.staff_notes set done = false, done_at = null, done_by = null where id = '30000000-0000-0000-0000-0000000000a1';
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';  -- Ellice
select public.ack_staff_message('30000000-0000-0000-0000-0000000000a1');
select pg_temp.check('"Got it" marks it seen, with who and when',
  (select done and done_by = '00000000-0000-0000-0000-00000000000e' and done_at is not null from public.staff_notes where id = '30000000-0000-0000-0000-0000000000a1'));
