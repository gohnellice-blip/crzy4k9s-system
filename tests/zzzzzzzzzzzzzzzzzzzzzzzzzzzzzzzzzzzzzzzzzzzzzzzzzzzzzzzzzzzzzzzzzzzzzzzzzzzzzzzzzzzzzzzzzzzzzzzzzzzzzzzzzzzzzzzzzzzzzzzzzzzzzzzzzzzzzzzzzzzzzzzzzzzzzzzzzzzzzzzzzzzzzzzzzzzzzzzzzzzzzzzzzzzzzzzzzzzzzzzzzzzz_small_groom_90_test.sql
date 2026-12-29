-- Tests: small full service grooms book at 90 minutes, price unchanged (Dec 29).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
select pg_temp.check('SG1: Haircut Coat, up to 20 lb is 90 minutes and still $109.99',
  (select planned_minutes = 90 and base_price = 109.99 from public.services where name = 'Haircut Coat, up to 20 lb'));
