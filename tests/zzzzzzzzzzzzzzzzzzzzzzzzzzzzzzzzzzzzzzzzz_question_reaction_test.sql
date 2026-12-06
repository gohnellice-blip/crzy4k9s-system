-- Tests: paste-in 78 (❓ reactions answered).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
insert into public.clients (id, first_name, phone, text_consent, link_code) values
  ('10000000-0000-0000-0000-0000000078a1', 'Nia', '905-555-0781', true, 'NIANIANI78'),
  ('10000000-0000-0000-0000-0000000078a2', 'Oz', '905-555-0782', true, 'OZOZOZOZ78');
select public.texts_incoming('+19055550781', 'what is your address', 'AC78a');
select public.texts_incoming('+19055550781', E' ​❓​ to “ what is your address ” ', 'AC78b');
select pg_temp.check('❓ on their own text: that text is answered again',
  (select count(*) from public.messages where phone = '+19055550781' and template = 'helper_address') = 2);
select public.texts_incoming('+19055550782', '❓ to “Hi Oz! To book Rex by text, we need a few more details first.”', 'AC78c');
select pg_temp.check('❓ on one of our texts: "Sorry if that wasn''t clear…"',
  exists (select 1 from public.messages where phone = '+19055550782' and template = 'unclear'
          and body like 'Sorry if that wasn''t clear, Oz!%get back to you as soon as they can.'));
select public.texts_incoming('+19055550782', 'Loved “See you then!”', 'AC78d');
select pg_temp.check('other reactions stay quiet',
  (select count(*) from public.messages where phone = '+19055550782' and direction = 'outgoing') = 1);
update public.app_settings set value = value || '{"enabled": false, "test_only": true}' where key = 'texting';
