-- Tests: client sign-in (email code) and locking personal links to their owner.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into auth.users (id, email) values ('40000000-0000-0000-0000-0000000000c1', 'Signin@Example.com'),
                                          ('40000000-0000-0000-0000-0000000000c2', 'stranger@example.com');
insert into public.clients (id, first_name, email, link_code) values ('10000000-0000-0000-0000-0000000000c9', 'Signin', 'signin@example.com', 'SIGNIN2345');
set role authenticated;
set request.jwt.claim.sub = '40000000-0000-0000-0000-0000000000c1';
select pg_temp.check('first sign-in finds the client file by email (any capitals)',
  (select r ->> 'code' = 'SIGNIN2345' from (select public.claim_my_client() r) x));
select pg_temp.check('second sign-in uses the linked file',
  (select r ->> 'code' = 'SIGNIN2345' from (select public.claim_my_client() r) x));
set request.jwt.claim.sub = '40000000-0000-0000-0000-0000000000c2';
select pg_temp.check('an email that isn''t on file finds nothing',
  (select public.claim_my_client() ->> 'error') = 'notfound');
reset role;
update public.staff set link_code = coalesce(link_code, 'STAFFELL01') where id = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('staff signing in on the client page go to their own page (paste-in 78), never a client file',
  (select public.claim_my_client() ->> 'code') = (select link_code from public.staff where id = '00000000-0000-0000-0000-00000000000e')
  and not exists (select 1 from public.clients where auth_user_id = '00000000-0000-0000-0000-00000000000e'));
reset role;
update public.app_settings set value = 'true'::jsonb where key = 'client_login_required';
set role anon;
set request.jwt.claim.sub = '';
select pg_temp.check('with sign-in required, the link alone no longer opens the file',
  (select public.site_get('SIGNIN2345') ->> 'ok') = 'false' and (select public.site_needs('SIGNIN2345') ->> 'ok') = 'false');
set role authenticated;
set request.jwt.claim.sub = '40000000-0000-0000-0000-0000000000c1';
select pg_temp.check('the signed-in owner still gets in', (select public.site_get('SIGNIN2345') ->> 'ok') = 'true');
set request.jwt.claim.sub = '40000000-0000-0000-0000-0000000000c2';
select pg_temp.check('someone else signed in can''t use that link', (select public.site_get('SIGNIN2345') ->> 'ok') = 'false');
reset role;
update public.app_settings set value = 'false'::jsonb where key = 'client_login_required';
