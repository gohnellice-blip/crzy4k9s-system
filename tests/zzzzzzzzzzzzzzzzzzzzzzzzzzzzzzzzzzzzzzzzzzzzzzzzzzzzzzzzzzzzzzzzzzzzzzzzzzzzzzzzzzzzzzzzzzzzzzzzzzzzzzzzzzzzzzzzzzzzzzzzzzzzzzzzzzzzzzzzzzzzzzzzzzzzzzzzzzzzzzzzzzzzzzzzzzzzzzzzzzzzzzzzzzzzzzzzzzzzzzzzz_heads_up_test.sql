-- Tests: the one-time heads-up text (Dec 21). TEST data only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into auth.users values ('00000000-0000-0000-0000-0000000dec21','heads-up-staff@test') on conflict do nothing;
insert into public.staff (id, display_name, role, receives_requests) values
  ('00000000-0000-0000-0000-0000000dec21', 'TEST Heads Staff', 'owner', true) on conflict do nothing;
update public.app_settings set value = value || '{"enabled": true, "test_only": true}'::jsonb
  || jsonb_build_object('test_numbers', coalesce(nullif(value -> 'test_numbers', 'null'::jsonb), '[]'::jsonb) || '["+19055550201"]'::jsonb) where key = 'texting';
insert into public.clients (id, first_name, last_name, phone, link_code, text_consent) values
  ('10000000-0000-0000-0000-dec21bb00001', 'TEST HeadsA', 'Client', '905-555-0201', 'HEADSA001', true),
  ('10000000-0000-0000-0000-dec21bb00002', 'TEST HeadsB', 'Client', '905-555-0202', 'HEADSB001', true),
  ('10000000-0000-0000-0000-dec21bb00004', 'TEST HeadsB2', 'Client', '905-555-0202', 'HEADSB002', true),
  ('10000000-0000-0000-0000-dec21bb00003', 'TEST HeadsC', 'Client', '905-555-0203', 'HEADSC001', false);
create temp table hr (k text, r jsonb);
grant all on hr to authenticated;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000dec21', false);
insert into hr select 'test_mode', public.staff_heads_up(true);
reset role;
select pg_temp.check('HU a: in test mode it only goes to test numbers',
  (select count(*) = 1 from public.messages where template = 'heads_up' and phone = '+19055550201' and status = 'queued')
  and not exists (select 1 from public.messages where template = 'heads_up' and phone in ('+19055550202', '+19055550203')));
select pg_temp.check('HU b: the wording is the approved one, with the first name filled in',
  exists (select 1 from public.messages where template = 'heads_up' and phone = '+19055550201'
           and body like 'Hi HeadsA! It''s Shauntra and Ellice at Crzy4k9s & Cats 2. From now on,%anytime at app.crzy4k9s.ca'));
update public.app_settings set value = value || '{"test_only": false}'::jsonb where key = 'texting';
set role authenticated;
insert into hr select 'live_count', public.staff_heads_up(false);
insert into hr select 'live_send', public.staff_heads_up(true);
insert into hr select 'again', public.staff_heads_up(true);
reset role;
select pg_temp.check('HU c: after go-live: one per phone, not again to the test phone, nobody without a yes to texts',
  (select count(*) = 1 from public.messages where template = 'heads_up' and phone = '+19055550202')
  and (select count(*) = 1 from public.messages where template = 'heads_up' and phone = '+19055550201')
  and not exists (select 1 from public.messages where template = 'heads_up' and phone = '+19055550203'));
select pg_temp.check('HU d: pressing it again sends nothing more',
  (select (r ->> 'count')::int = 0 and not (r ->> 'sent')::boolean from hr where k = 'again'));
select pg_temp.check('HU e: visitors cannot use it',
  not has_function_privilege('anon', 'public.staff_heads_up(boolean)', 'execute'));
update public.app_settings set value = value || '{"test_only": true}'::jsonb where key = 'texting';
