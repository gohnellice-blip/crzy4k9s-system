-- Tests: text links use app.crzy4k9s.ca, never the old pages.dev address.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
select pg_temp.check('TL a: the texting setting points to app.crzy4k9s.ca',
  (select value ->> 'site' from public.app_settings where key = 'texting') = 'https://app.crzy4k9s.ca/');
select pg_temp.check('TL b: no function still names the old pages.dev address',
  not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
               where n.nspname in ('public', 'private') and p.prosrc like '%pages.dev%'));
select pg_temp.check('TL c: no text template or helper wording names it either',
  not exists (select 1 from public.app_settings where value::text like '%pages.dev%'));
