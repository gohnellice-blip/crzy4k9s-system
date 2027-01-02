-- Tests: a vet clinic texts PRIORITY (Jan 1, 2027). Made-up people only.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when coalesce(ok, false) then 'PASS' else 'FAIL' end, label; end $$;
reset role;
begin;
update public.app_settings set value = value || '{"enabled": true, "test_only": true, "reply_all": true}' where key = 'texting';
insert into public.clients (id, first_name, last_name, phone, email, link_code, text_consent) values
  ('10000000-0000-0000-0000-00000000ac01', 'Vera', 'Clinic', '905-555-8302', 'vc@x.ca', 'VERAVERA12', true);
create function pg_temp.say(n text, msg text) returns void language plpgsql as $$ begin
  perform public.texts_incoming(n, msg, 'VP-' || gen_random_uuid()); end $$;
create function pg_temp.got(n text) returns text language sql as $$
  select coalesce(string_agg(template, ',' order by created_at, id), '-') from public.messages where phone = n and direction = 'outgoing' $$;
create function pg_temp.notes(n text) returns bigint language sql as $$
  select count(*) from public.staff_notes where urgent and author_id is null and body like '🚨 Priority request from %' and position(n in body) > 0 $$;

select pg_temp.check('VP1: what counts as a priority request',
  private.text_priority(private.text_normalize('PRIORITY: matted senior dog')) and private.text_priority(private.text_normalize('Priority'))
  and private.text_priority(private.text_normalize('Hi, it''s a vet clinic with a priority request'))
  and not private.text_priority(private.text_normalize('Her comfort is my priority')) and not private.text_priority(private.text_normalize('can you see Biscuit tuesday?')));

select pg_temp.say('+19055558301', 'PRIORITY, Test Vet Clinic: matted senior cat, can you help?');
select pg_temp.check('VP2: a clinic we don''t know gets the priority reply, not the hello', pg_temp.got('+19055558301') = 'helper_priority');
select pg_temp.check('VP3: and staff get one urgent note with the number and the words', pg_temp.notes('+19055558301') = 1
  and exists (select 1 from public.staff_notes where urgent and body like '%someone new%+19055558301%matted senior cat%'));
select pg_temp.check('VP4: the reply promises no time and says it''s automated', exists (select 1 from public.messages where phone = '+19055558301' and template = 'helper_priority'
  and body like '%as soon as they can%' and body like '%automated%' and body not like '%{%'));
select pg_temp.say('+19055558301', 'She is 14 and the family is on a tight budget');
select pg_temp.check('VP5: what they add after is left for a person', pg_temp.got('+19055558301') = 'helper_priority' and pg_temp.notes('+19055558301') = 1);

select pg_temp.say('+19055558302', 'Priority request for a dog at our clinic');
select pg_temp.check('VP6: works from a client''s number too, with their name', pg_temp.got('+19055558302') = 'helper_priority'
  and exists (select 1 from public.staff_notes where urgent and body like '🚨 Priority request from Vera Clinic (+19055558302)%'));

select pg_temp.say('+19055558302', 'Matted 12 year old poodle, 20 lb, sore skin. Can she come Tuesday?');
select pg_temp.check('VP10: the details, from a client''s number, wait for a person', pg_temp.got('+19055558302') = 'helper_priority');
select pg_temp.check('VP11: the reply asks for the pet''s details', exists (select 1 from public.messages where phone = '+19055558301' and template = 'helper_priority'
  and body like '%type, age and size%' and body like '%health concerns%' and body like '%Photos help too. - Pawdrey, automated helper.'));

insert into public.helper_off (phone, set_by) values ('+19055558303', 'client');
select pg_temp.say('+19055558303', 'PRIORITY: nails curling into pads');
select pg_temp.check('VP7: helper off: still an urgent note, no automatic reply', pg_temp.got('+19055558303') = '-' and pg_temp.notes('+19055558303') = 1);

select public.texts_outgoing('+19055558304', 'Hi, it''s Ellice! How can we help?', 'VPO-1');
select pg_temp.say('+19055558304', 'Priority: matted dog');
select pg_temp.check('VP8: in a conversation with us: urgent note, no automatic reply',
  not exists (select 1 from public.messages where phone = '+19055558304' and template like 'helper%') and pg_temp.notes('+19055558304') = 1);

select pg_temp.say('+19055558305', 'Hi, do you groom poodles?');
select pg_temp.check('VP9: an ordinary new person still gets the hello, no urgent note', pg_temp.got('+19055558305') not like '%priority%' and pg_temp.got('+19055558305') <> '-'
  and pg_temp.notes('+19055558305') = 0);
rollback;
