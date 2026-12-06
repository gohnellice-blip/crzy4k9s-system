-- Tests: paste-in 79 (photos, health reply, Saturdays, holidays).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into public.clients (id, first_name, phone, text_consent, link_code) values
  ('10000000-0000-0000-0000-0000000079a1', 'Pia', '905-555-0791', true, 'PIAPIAPI79');
select public.texts_incoming('+19055550791', '', 'AC79photo');
select public.texts_media('AC79photo', '[{"url": "https://example.com/mat.jpg", "type": "image/jpeg"}]'::jsonb);
select pg_temp.check('a photo a client texts is saved with the message (shows on the staff Texts screen)',
  (select media -> 0 ->> 'url' from public.messages where quo_message_id = 'AC79photo') = 'https://example.com/mat.jpg');
select public.texts_incoming('+19055550791', 'his paw is bleeding a little after the groom', 'AC79h');
select pg_temp.check('a health worry gets the "call your vet if it''s an emergency" reply (no advice)',
  exists (select 1 from public.messages where phone = '+19055550791' and template = 'helper_health'
          and body like 'Thanks for letting us know, Pia.%If this is an emergency, please call your vet or the nearest emergency vet right away.'));
select public.texts_incoming('+19055550791', 'can you cut his nails short and trim a bit more', 'AC79n');
select pg_temp.check('grooming words ("cut his nails", "a bit more") are NOT treated as a health worry',
  (select count(*) from public.messages where phone = '+19055550791' and template = 'helper_health') = 1);
update public.app_settings set value = value || '{"enabled": false, "test_only": true}' where key = 'texting';
