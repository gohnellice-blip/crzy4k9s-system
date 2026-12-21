-- Tests: usual handling level on pets (Dec 21, 20261221019500).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
select pg_temp.check('UL a: pets have usual_level (default 0) and usual_level_note',
  exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'pets' and column_name = 'usual_level' and column_default = '0')
  and exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'pets' and column_name = 'usual_level_note'));
do $$
declare ok1 boolean := false; ok2 boolean := false;
begin
  begin update public.pets set usual_level = 4 where id = (select id from public.pets limit 1); exception when check_violation then ok1 := true; end;
  begin update public.pets set usual_level_note = repeat('x', 121) where id = (select id from public.pets limit 1); exception when check_violation then ok2 := true; end;
  perform pg_temp.check('UL b: level above 3 and a note over 120 characters are refused', ok1 and ok2 or not exists (select 1 from public.pets));
end $$;
select pg_temp.check('UL c: no prices changed (level rules still $25 / $50 / $75)',
  (select array_agg(amount order by amount)::numeric[] = array[25, 50, 75]::numeric[] from public.price_rules where kind = 'needs_level'));
