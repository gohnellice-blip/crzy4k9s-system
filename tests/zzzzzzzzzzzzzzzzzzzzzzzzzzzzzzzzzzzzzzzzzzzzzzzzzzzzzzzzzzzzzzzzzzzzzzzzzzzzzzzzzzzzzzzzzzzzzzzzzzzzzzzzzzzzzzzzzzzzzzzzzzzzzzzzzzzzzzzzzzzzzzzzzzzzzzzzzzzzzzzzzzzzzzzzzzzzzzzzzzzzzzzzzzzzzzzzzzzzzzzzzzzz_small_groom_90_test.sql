-- Tests: small full service grooms book at 90 minutes, price unchanged (Dec 29).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
select pg_temp.check('SG1: Haircut Coat, up to 20 lb is 90 minutes and still $109.99',
  (select planned_minutes = 90 and base_price = 109.99 from public.services where name = 'Haircut Coat, up to 20 lb'));
select pg_temp.check('SG2: up to 30 lb is 90 minutes and up to 40 lb is 120, prices unchanged',
  (select planned_minutes = 90 and base_price = 129.99 from public.services where name = 'Haircut Coat, up to 30 lb')
  and (select planned_minutes = 120 and base_price = 159.99 from public.services where name = 'Haircut Coat, up to 40 lb'));
