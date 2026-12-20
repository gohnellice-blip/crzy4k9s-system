-- Tests: Pay it forward starting estimate of care given (Dec 20). TEST data only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
create temp table e993 as select private.care_fund_numbers() as j;
update public.app_settings set value = jsonb_build_object('year', extract(year from now() at time zone 'America/Toronto')::int, 'amount', 500) where key = 'care_given_estimate';
select pg_temp.check('CGE a: this year''s estimate is added to care given and reported on its own',
  (select (private.care_fund_numbers() ->> 'given')::numeric = (j ->> 'given')::numeric - (j ->> 'given_estimate')::numeric + 500
          and (private.care_fund_numbers() ->> 'given_estimate')::numeric = 500 from e993));
update public.app_settings set value = jsonb_build_object('year', extract(year from now() at time zone 'America/Toronto')::int - 1, 'amount', 500) where key = 'care_given_estimate';
select pg_temp.check('CGE b: last year''s estimate no longer counts',
  (select (private.care_fund_numbers() ->> 'given_estimate')::numeric = 0
          and (private.care_fund_numbers() ->> 'given')::numeric = (j ->> 'given')::numeric - (j ->> 'given_estimate')::numeric from e993));
update public.app_settings set value = '{"year": 2026, "amount": -50}' where key = 'care_given_estimate';
select pg_temp.check('CGE c: a negative amount counts as zero', private.care_given_estimate() = 0);
delete from public.app_settings where key = 'care_given_estimate';
select pg_temp.check('CGE d: no setting = no estimate', private.care_given_estimate() = 0 and (private.care_fund_numbers() ? 'given_estimate'));
insert into public.app_settings (key, value) select 'care_given_estimate', j_value from (select '{"year": 2026, "amount": 1020}'::jsonb as j_value) x;
