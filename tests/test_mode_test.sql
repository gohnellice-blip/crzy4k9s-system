-- Tests for test mode.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('staff can fill a test day (5 appointments)', public.create_test_day('2030-01-07') = 5);
select pg_temp.check('the same day is not filled twice', public.create_test_day('2030-01-07') = 0);
select pg_temp.check('another day reuses the same pretend clients', public.create_test_day('2030-01-08') = 5
  and (select count(*) from public.clients where is_test) = 3);
select pg_temp.check('test appointments start at the right Toronto time',
  exists (select 1 from public.appointments a join public.clients c on c.id = a.client_id
           where c.is_test and to_char(a.starts_at at time zone 'America/Toronto', 'YYYY-MM-DD HH24:MI') = '2030-01-07 09:30'));
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c1';
do $$ begin
  perform public.create_test_day('2030-01-09');
  raise notice 'FAIL a client cannot create test appointments';
exception when others then raise notice 'PASS a client cannot create test appointments';
end $$;
reset request.jwt.claim.sub;
