-- Tests: goodbye texts switched on, fee line only when a fee is on file.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
select pg_temp.check('GB: goodbye texts are on', (select (value ->> 'on')::boolean from public.app_settings where key = 'goodbye_texts'));
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
-- From the cancel-all test: Ben (moved away) left a late fee on file; Cy (not happy) had none.
select pg_temp.check('GB: with a fee on file the text says we won''t chase it, and it''s paid before booking again',
  (public.staff_goodbye_text((select id from public.cancel_all_actions where client_id = '10000000-0000-0000-0000-0000000ca002')) ->> 'body')
    ~ 'Hi Ben,.*late-cancellation fee on file\. We won''t reach out asking for payment.*before booking again\. - Shauntra and Ellice');
select pg_temp.check('GB: no fee = no fee line',
  (public.staff_goodbye_text((select id from public.cancel_all_actions where client_id = '10000000-0000-0000-0000-0000000ca003')) ->> 'body') not like '%fee%');
reset role;
