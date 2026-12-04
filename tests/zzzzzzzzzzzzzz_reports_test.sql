-- Tests: report cards.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
select pg_temp.check('report card options are there for dogs and cats',
  (select jsonb_array_length(value -> 'dog' -> 'sections') = 6 and jsonb_array_length(value -> 'cat' -> 'sections') = 7
     from public.app_settings where key = 'report_card_options'));
insert into public.client_reports (pet_id, kind, body, recommendations, checks, status)
values ('20000000-0000-0000-0000-0000000000a7', 'report_card', 'Pixel was a star!', 'Brush 2-3 times a week', '{"coat":["Healthy"]}', 'draft');
set role anon;
select pg_temp.check('a draft report card isn''t shown to the client',
  (select jsonb_array_length(public.site_reports('UPLOAD2345') -> 'reports') = 0));
reset role;
update public.client_reports set status = 'sent', sent_at = now() where pet_id = '20000000-0000-0000-0000-0000000000a7';
set role anon;
select pg_temp.check('a sent report card is shown, with its taps and note',
  (select r -> 'reports' -> 0 ->> 'note' = 'Pixel was a star!' and r -> 'reports' -> 0 -> 'checks' -> 'coat' ->> 0 = 'Healthy'
     from (select public.site_reports('UPLOAD2345') r) x));
select pg_temp.check('another client sees none of it',
  (select jsonb_array_length(public.site_reports('ACCOUNT234') -> 'reports') = 0));
