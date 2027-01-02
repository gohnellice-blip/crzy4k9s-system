-- Tests: paste-in 77 (HUMAN wording, tm/td, reactions).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';
select pg_temp.check('HUMAN wording never sounds immediate: they wait, "as soon as they can"',
  (select value ->> 'footer' from public.app_settings where key = 'helper_templates') like '%Text HUMAN to turn me off and wait for Shauntra or Ellice.'
  and (select value ->> 'human_off' from public.app_settings where key = 'helper_templates') like '%will reply as soon as they can%'
  and (select value ->> 'needs_details' from public.app_settings where key = 'helper_templates') not like '%HUMAN%'
  and not exists (select 1 from public.app_settings, jsonb_each_text(value) e(k, v)
                  where key in ('helper_templates', 'text_templates') and (v like '%we''ll help%' or v like '%to reach Shauntra%')));
select pg_temp.check('tm = tomorrow, td = today',
  private.text_normalize('can i come tm') = 'can i come tomorrow' and private.text_normalize('open td?') = 'open today?');
insert into public.clients (id, first_name, phone, text_consent, link_code) values
  ('10000000-0000-0000-0000-0000000077a1', 'Max', '905-555-0771', true, 'MAXMAXMA77');
select public.texts_incoming('+19055550771', '👍 to “See you Tuesday!”', 'AC77a');
select public.texts_incoming('+19055550771', 'Liked “See you then!”', 'AC77b');
select pg_temp.check('phone reactions to our texts are saved, with no automatic reply',
  (select count(*) from public.messages where phone = '+19055550771' and direction = 'incoming') = 2
  and not exists (select 1 from public.messages where phone = '+19055550771' and direction = 'outgoing'));
update public.app_settings set value = value || '{"enabled": false, "test_only": true}' where key = 'texting';
