-- Tests: the automated helper only ever answers an incoming text. It never starts a conversation,
-- and it says nothing to a number that replied STOP (Ellice, Dec 18). TEST data only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
update public.app_settings set value = value || '{"enabled": true, "test_only": false}' where key = 'texting';

-- 1. By construction: helper wording can only be sent from the chain that starts with an incoming text.
with recursive reach(name) as (
  select 'helper_reply'::text collate "C"
  union
  select p.proname::text collate "C" from pg_proc p join pg_namespace n on n.oid = p.pronamespace, reach r
   where n.nspname in ('public', 'private') and p.proname <> r.name and p.prosrc ~ ('\m' || r.name || '\(')
)
select pg_temp.check('HN a: every path to a helper reply starts at an incoming text (found: ' || string_agg(name, ', ' order by name) || ')',
  bool_and(name = 'texts_incoming' or name like 'helper\_%' or name in ('text_helper', 'text_cancel', 'cancel_ask', 'text_price', 'text_move', 'move_offer', 'move_do', 'text_helper_core', 'text_x', 'text_loss_told'))
  and bool_or(name = 'texts_incoming'))
  from reach;

-- 2. In practice: the timed jobs queue reminders, never helper wording.
insert into public.clients (id, first_name, last_name, is_test, phone) values
  ('40400000-0000-0000-0000-000000000001', 'TEST Helper', 'Quiet', true, '905-555-4041');
insert into public.pets (id, client_id, name, species) values
  ('40400000-0000-0000-0000-0000000000a1', '40400000-0000-0000-0000-000000000001', 'TEST Pet', 'dog');
insert into public.appointments (id, client_id, starts_at, ends_at, allow_overlap, created_at) values
  ('40400000-0000-0000-0000-0000000000b1', '40400000-0000-0000-0000-000000000001', now() + interval '72 hours', now() + interval '73 hours', true, now() - interval '10 days');
insert into public.appointment_items (appointment_id, pet_id, quoted_price) values
  ('40400000-0000-0000-0000-0000000000b1', '40400000-0000-0000-0000-0000000000a1', 50);
select private.queue_reminders();
select pg_temp.check('HN b: with no incoming text, the timed job sends this client a reminder and no helper text',
  exists (select 1 from public.messages where client_id = '40400000-0000-0000-0000-000000000001' and template = 'reminder_3day')
  and not exists (select 1 from public.messages where phone = '+19055554041' and template like 'helper\_%'));

-- 3. It answers when asked.
select public.texts_incoming('+19055554041', 'what are your hours', 'HN404-1', now());
select pg_temp.check('HN c: an incoming question gets one helper answer',
  (select count(*) from public.messages where phone = '+19055554041' and direction = 'outgoing' and template like 'helper\_%') = 1);

-- 4. After STOP it stays silent, even when asked, until START.
select public.texts_incoming('+19055554041', 'STOP', 'HN404-2', now());
select public.texts_incoming('+19055554041', 'what are your hours', 'HN404-3', now() + interval '1 minute');
select pg_temp.check('HN d: after STOP, a question gets no automatic answer',
  (select count(*) from public.messages where phone = '+19055554041' and direction = 'outgoing' and template like 'helper\_%') = 1);
select pg_temp.check('HN e: the question is still saved for Shauntra and Ellice to see',
  (select count(*) from public.messages where phone = '+19055554041' and direction = 'incoming') = 3);
