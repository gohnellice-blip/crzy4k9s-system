-- Tests: SH-16 skin and coat assessment text (Dec 18).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into public.clients (id, first_name, phone, email, link_code, text_consent) values
  ('10000000-0000-0000-0000-0000000005a1', 'Tess', '905-555-0151', 'tess@x.ca', 'TESSASSES1', true);
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-0000000005a1', '10000000-0000-0000-0000-0000000005a1', 'Maple', 'dog'),
  ('20000000-0000-0000-0000-0000000005a2', '10000000-0000-0000-0000-0000000005a1', 'Rye', 'dog');
insert into public.appointments (id, client_id, starts_at, ends_at, status) values
  ('30000000-0000-0000-0000-0000000005a1', '10000000-0000-0000-0000-0000000005a1', now() - interval '2 hours', now() - interval '75 minutes', 'done'),
  ('30000000-0000-0000-0000-0000000005a2', '10000000-0000-0000-0000-0000000005a1', now() - interval '1 day', now() - interval '23 hours', 'done');
insert into public.appointment_items (appointment_id, pet_id, description) values
  ('30000000-0000-0000-0000-0000000005a1', '20000000-0000-0000-0000-0000000005a1', 'Specialist consultation'),
  ('30000000-0000-0000-0000-0000000005a2', '20000000-0000-0000-0000-0000000005a2', 'Full service');

-- An assessment is sent (form = assessment), and a plain visit summary on another visit.
insert into public.client_reports (pet_id, appointment_id, kind, title, body, checks, status, sent_at) values
  ('20000000-0000-0000-0000-0000000005a1', '30000000-0000-0000-0000-0000000005a1', 'report_card', 'Skin and coat assessment', ' ',
   '{"form": ["assessment"], "skin": ["Dryness"]}', 'sent', now()),
  ('20000000-0000-0000-0000-0000000005a2', '30000000-0000-0000-0000-0000000005a2', 'report_card', 'Visit summary', ' ',
   '{"coat": ["Healthy"]}', 'sent', now());

select pg_temp.check('SH-16: a sent assessment queues "Maple''s skin and coat assessment is ready to view!" (not visit notes)',
  exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000005a1' and template = 'assessment_ready'
          and body like 'Hi Tess! Maple''s skin and coat assessment is ready to view! %#screen-visits - Crzy4k9s & Cats 2. Reply STOP to opt out.')
  and not exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000005a1' and template = 'visit_notes'));
select pg_temp.check('SH-16: a plain visit summary still queues the visit notes text',
  exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000005a2' and template = 'visit_notes')
  and not exists (select 1 from public.messages where appointment_id = '30000000-0000-0000-0000-0000000005a2' and template = 'assessment_ready'));

-- Sending the assessment again (an update) does not text twice.
update public.client_reports set status = 'draft' where appointment_id = '30000000-0000-0000-0000-0000000005a1';
update public.client_reports set status = 'sent', sent_at = now() where appointment_id = '30000000-0000-0000-0000-0000000005a1';
select pg_temp.check('SH-16: sending the assessment again does not text twice',
  (select count(*) from public.messages where appointment_id = '30000000-0000-0000-0000-0000000005a1' and template = 'assessment_ready') = 1);

-- The client screen gets it (site_reports keeps returning report_card kind with its checks).
select pg_temp.check('SH-16: the client''s reports include the assessment with its form marker',
  exists (select 1 from jsonb_array_elements(public.site_reports('TESSASSES1') -> 'reports') r
          where r -> 'checks' -> 'form' ? 'assessment' and r ->> 'pet' = 'Maple'));
