-- Tests: a reply of C confirms next year's visits (Fable round 3, M1, Dec 20). Uses the year the publish test published.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
reset request.jwt.claim.sub;
select pg_temp.check('YC0: the household starts unconfirmed',
  exists (select 1 from public.schedule_year_clients where client_id = '10000000-0000-0000-0000-0000000031a1' and confirmed_at is null and released_at is null));
update public.app_settings set value = value || '{"enabled": true}'::jsonb where key = 'texting';
select public.texts_incoming('+19055553101', ' c ', 'YC-in-1');
select pg_temp.check('YC1: replying C confirms the year, as the client',
  exists (select 1 from public.schedule_year_clients where client_id = '10000000-0000-0000-0000-0000000031a1' and confirmed_by = 'client' and confirmed_at is not null));
select pg_temp.check('YC2: and sends the "confirmed for the year" text once',
  (select count(*) = 1 from public.messages where client_id = '10000000-0000-0000-0000-0000000031a1' and template = 'year_confirmed'));
select public.texts_incoming('+19055553101', 'C', 'YC-in-2');
select pg_temp.check('YC3: a second C doesn''t send it again',
  (select count(*) = 1 from public.messages where client_id = '10000000-0000-0000-0000-0000000031a1' and template = 'year_confirmed'));
select pg_temp.check('YC4: a released household isn''t confirmed by C',
  public.texts_incoming('+19055553403', 'C', 'YC-in-3') is not null
  and exists (select 1 from public.schedule_year_clients where client_id = '10000000-0000-0000-0000-0000000034f3' and confirmed_at is null));
update public.app_settings set value = value || '{"enabled": false}'::jsonb where key = 'texting';
select pg_temp.check('YC5: the year texts say a reply of C works',
  (select value ->> 'year_booked' like '%(or reply C)%' and value ->> 'year_confirm_reminder' like '%(or reply C)%'
          and value ->> 'year_final_notice' like '%reply C or tap Confirm%' from public.app_settings where key = 'text_templates'));
