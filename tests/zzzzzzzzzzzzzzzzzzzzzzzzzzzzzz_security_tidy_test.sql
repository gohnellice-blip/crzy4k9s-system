-- Tests: security tidy-up (secure link codes, fixed search_path, quote_price access).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
select pg_temp.check('new link codes: 10 characters, only the allowed letters',
  (select bool_and(c ~ '^[ABCDEFGHJKMNPQRSTUVWXYZ23456789]{10}$') from (select private.new_link_code() c from generate_series(1, 200)) x));
select pg_temp.check('new link codes don''t repeat',
  (select count(distinct c) = 200 from (select private.new_link_code() c from generate_series(1, 200)) x));
select pg_temp.check('helper functions have a fixed search_path',
  (select bool_and(proconfig is not null) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'private' and p.proname in ('price_reason_ok', 'required_policies')));
select pg_temp.check('helpers still give the same answers',
  private.price_reason_ok('Goodwill') and (private.required_policies())[1] = 'Pricing');
create temp table t_svc as
  select id from public.services where category = 'groom' and base_price > 0 and active order by name limit 1;
grant select on t_svc to authenticated;
create temp table t_sys as
  select public.quote_price((select id from t_svc), 0, 0) base, public.quote_price((select id from t_svc), 0, 20) late;
grant select on t_sys to authenticated;
select pg_temp.check('system: Catch-up still priced above the base', (select late > base from t_sys));
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select pg_temp.check('staff: same prices as before',
  public.quote_price((select id from t_svc), 0, 20) = (select late from t_sys)
  and public.quote_price((select id from t_svc), 0, 0) = (select base from t_sys));
set request.jwt.claim.sub = '40000000-0000-0000-0000-0000000000c1';
select pg_temp.check('signed-in client: calling it directly doesn''t reveal Catch-up/Reset',
  public.quote_price((select id from t_svc), 0, 20) = public.quote_price((select id from t_svc), 0, 0));
reset role;
