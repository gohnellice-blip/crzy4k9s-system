-- Tests: late arrival fee wording and policy version (Dec 6).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
select pg_temp.check('running-late reply: no late fee when they let us know, 20-minute rule still explained',
  (select value ->> 'late' like '%no late fee%' and value ->> 'late' like '%more than 20 minutes%' and value ->> 'late' not like '%{pet}%'
     from public.app_settings where key = 'helper_templates'));
