-- Tests: Words from our clients (Jan 1, 2027). TEST data only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when coalesce(ok, false) then 'PASS' else 'FAIL' end, label; end $$;
reset role;
select pg_temp.check('CW a: ships switched off', not private.words_on());
select pg_temp.check('CW b: plain criticism, even strong, always passes: ' || t, private.words_check(t) = 'ok') from unnest(array[
  'Our Maine Coon hates combs', 'Lots of eye gook this week', 'I was scared the clipper was going to burn her', 'I felt stupid for asking', 'Worst haircut ever. It was terrible and overpriced.',
  'You killed the vibe but the cut is fine', 'He was hurt and you never told me', 'I want to kill time while I wait', 'Paid $120 on 2026-12-20 and waited 45 minutes', 'You hurt my dog''s ear and I am furious',
  'The nail trim was a prick of a job', 'I will never come back', 'Disgusting smell in the lobby']) t;
select pg_temp.check('CW c: sent back to change, or refused: ' || t, private.words_check(t) = want) from (values
  ('You are both idiots', 'insult'), ('what a b1tch', 'insult'), ('call me 905-555-0199', 'private'), ('(905) 555 0199', 'private'), ('me@example.ca', 'private'),
  ('I will kill you', 'stop'), ('I’m going to hurt Ellice', 'stop'), ('kill yourself', 'stop'), ('i know where you live', 'stop'),
  ('You will regret this', 'held'), ('f**k this', 'held'), ('see www.example.com', 'held')) x(t, want);

insert into public.clients (id, first_name, last_name, phone, link_code) values
  ('10000000-0000-0000-0000-0000c3a00001', 'Aaa', 'Words', '905-555-0601', 'WORDSA0001'),
  ('10000000-0000-0000-0000-0000c3a00002', 'Bbb', 'Words', '905-555-0602', 'WORDSB0001'),
  ('10000000-0000-0000-0000-0000c3a00003', 'Ccc', 'Novisit', '905-555-0603', 'WORDSC0001');
insert into public.pets (id, client_id, name, species) values ('20000000-0000-0000-0000-0000c3a00001', '10000000-0000-0000-0000-0000c3a00001', 'Wordpup', 'dog');
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-0000c3a00001', '10000000-0000-0000-0000-0000c3a00001', now() - interval '2 days', now() - interval '47 hours', 'done', true),
  ('30000000-0000-0000-0000-0000c3a00002', '10000000-0000-0000-0000-0000c3a00002', now() - interval '2 days', now() - interval '47 hours', 'done', true);
insert into public.appointment_items (appointment_id, pet_id, description) values ('30000000-0000-0000-0000-0000c3a00001', '20000000-0000-0000-0000-0000c3a00001', 'Groom');
set session_replication_role = origin;
create temp table r (k text, j jsonb); grant all on r to public;
create or replace function pg_temp.r(n text) returns jsonb language sql as $$ select j from r where k = n $$;
set role anon;
insert into r select 'off', public.site_words('{}');
insert into r select 'offsave', public.site_words_save('{"code":"WORDSA0001","well":"x","honest":true}');
reset role;
select pg_temp.check('CW d: off = nothing to read, nothing to write', pg_temp.r('off') = '{"on":false}' and pg_temp.r('offsave') ->> 'error' = 'off');
update public.app_settings set value = 'true' where key = 'client_words';
set role anon;
insert into r select 'ask', public.site_words_ask('{"code":"WORDSA0001"}');
insert into r select 'no', public.site_words_ask('{"code":"WORDSA0001","no":true}');
insert into r select 'ask2', public.site_words_ask('{"code":"WORDSA0001"}');
insert into r select 'nov', public.site_words_save('{"code":"WORDSC0001","well":"x","honest":true}');
insert into r select 'anon', public.site_words_save('{"well":"x","honest":true}');
insert into r select 'honest', public.site_words_save('{"code":"WORDSA0001","well":"x"}');
insert into r select 'insult', public.site_words_save('{"code":"WORDSA0001","better":"idiots","honest":true}');
insert into r select 'post', public.site_words_save('{"code":"WORDSA0001","better":"Too short, not what I asked for.","honest":true,"names":true}');
insert into r select 'twice', public.site_words_save('{"code":"WORDSA0001","well":"again","honest":true}');
insert into r select 'same day', public.site_words('{}');
insert into r select 'mine', public.site_words('{"code":"WORDSA0001"}');
reset role;
select pg_temp.check('CW e: Home card asks, and Not now stays no', pg_temp.r('ask') #>> '{ask,pets,0}' = 'Wordpup' and not pg_temp.r('ask2') ? 'ask');
select pg_temp.check('CW f: only signed-in clients with a finished visit', pg_temp.r('nov') ->> 'error' = 'cannot' and pg_temp.r('anon') ->> 'error' = 'signin');
select pg_temp.check('CW g: honesty tick and word check are enforced', pg_temp.r('honest') ->> 'error' = 'honest' and pg_temp.r('insult') ->> 'error' = 'insult');
select pg_temp.check('CW h: one per visit', (pg_temp.r('post') ->> 'ok')::boolean and pg_temp.r('twice') ->> 'error' = 'again');
select pg_temp.check('CW i: nobody else sees it before morning; the writer does', jsonb_array_length(pg_temp.r('same day') -> 'words') = 0 and pg_temp.r('mine') #>> '{me,mine,0,state}' = 'waiting');
select pg_temp.check('CW j: goes up at 9 the next morning in Toronto', (select (goes_up_at at time zone 'America/Toronto') = (now() at time zone 'America/Toronto')::date + 1 + time '09:00' from public.client_words where visit_day is not null));
create temp table ids as select id from public.client_words; grant select on ids to public;
update public.client_words set goes_up_at = now() - interval '1 minute';
set role anon;
insert into r select 'up', public.site_words('{}');
insert into r select 'c1', public.site_words_save(jsonb_build_object('code', 'WORDSB0001', 'parent', (select id from ids), 'body', 'Same here'));
insert into r select 'c2', public.site_words_save(jsonb_build_object('code', 'WORDSB0001', 'parent', (select id from ids), 'body', 'Same here, but the nails were great'));
insert into r select 'c3', public.site_words_save(jsonb_build_object('code', 'WORDSC0001', 'parent', (select id from ids), 'body', 'hi'));
insert into r select 'notmine', public.site_words_act(jsonb_build_object('code', 'WORDSB0001', 'id', (select id from ids), 'act', 'remove'));
reset role;
select pg_temp.check('CW k: critical words go up word for word, name only with the tick, no ids or last names', pg_temp.r('up') #>> '{words,0,better}' = 'Too short, not what I asked for.'
  and pg_temp.r('up') #>> '{words,0,name}' = 'Aaa and Wordpup' and pg_temp.r('up')::text not like '%0000c3a00001%');
select pg_temp.check('CW l: one comment each, writing again changes it', (select count(*) = 1 and bool_and(body like '%nails were great' and edited_at is not null and name_line is null) from public.client_words where parent_id is not null));
select pg_temp.check('CW m: no finished visit = no comment; nobody can take down someone else''s', pg_temp.r('c3') ->> 'error' = 'cannot' and pg_temp.r('notmine') ->> 'error' = 'gone');

create or replace function pg_temp.try(n text, a text, t text, re text) returns void language plpgsql as
  $$ begin insert into r values (n, public.staff_words_act((select id from ids), a, t, re)); exception when others then insert into r values (n, jsonb_build_object('err', sqlerrm)); end $$;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
select pg_temp.try('v1', 'hide', null, 'fake');
select pg_temp.try('v1b', 'hide', null, 'fake');
insert into r select 'list', public.staff_words();
reset role;
select pg_temp.check('CW n: one person can''t hide a "fake" alone, even by asking twice', pg_temp.r('v1') ->> 'done' = 'need_second' and pg_temp.r('v1b') ->> 'done' = 'need_second' and (select state = 'ok' from public.client_words where id = (select id from ids)));
set role authenticated;
select pg_temp.try('show', 'show', null, null);
select pg_temp.try('early', 'hide', null, 'untrue');
select pg_temp.try('noreason', 'hide', null, 'unhappy');
select pg_temp.try('reply', 'reply', 'Sorry about that.', null);
reset role; set role anon;
insert into r select 'replied', public.site_words('{}');
reset role; set role authenticated;
select pg_temp.try('fix', 'ask_fix', 'Our notes say short all over.', null);
reset role; set role anon;
insert into r select 'asked', public.site_words('{}');
insert into r select 'note', public.site_words_ask('{"code":"WORDSA0001"}');
insert into r select 'fixed', public.site_words_save(jsonb_build_object('code', 'WORDSA0001', 'id', (select id from ids), 'better', 'Shorter than I pictured.', 'honest', true));
reset role;
select pg_temp.check('CW o: "untrue" has to be asked first, and unhappy is not a reason', pg_temp.r('early') ->> 'err' = 'ask_first' and pg_temp.r('noreason') ->> 'err' = 'need_reason');
select pg_temp.check('CW p: the reply shows under it', pg_temp.r('replied') #>> '{words,0,reply,text}' = 'Sorry about that.');
select pg_temp.check('CW q: asked = hidden meanwhile, the client is told, and their fix is read by staff first', jsonb_array_length(pg_temp.r('asked') -> 'words') = 0
  and pg_temp.r('note') ->> 'note' = 'asked' and pg_temp.r('fixed') ->> 'state' = 'held' and (select private.words_need(w) = 'answer' from public.client_words w where id = (select id from ids)));
set role authenticated;
select pg_temp.try('h1', 'hide', null, 'untrue');
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
select pg_temp.try('h2', 'hide', null, 'untrue');
reset role;
select pg_temp.check('CW r: both have to agree, then it is hidden', pg_temp.r('h1') ->> 'done' = 'need_second' and pg_temp.r('h2') ->> 'done' = 'ok'
  and (select state = 'hidden' from public.client_words where id = (select id from ids)));
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
select pg_temp.try('back', 'show', null, null);
select pg_temp.try('threat', 'hide', null, 'threats');
select pg_temp.try('stop', 'stop_person', null, null);
reset role; set role anon;
insert into r select 'hid', public.site_words_save(jsonb_build_object('code', 'WORDSA0001', 'id', (select id from ids), 'better', 'again', 'honest', true));
reset role;
select pg_temp.check('CW s: threats hide at once; a stopped person can''t write', (select state = 'hidden' from public.client_words where id = (select id from ids)) and pg_temp.r('hid') ->> 'error' = 'cannot');
select pg_temp.check('CW t: every version of the words is kept, with who did what', (select count(*) filter (where words like '%Too short, not what%') > 0 and count(*) filter (where by_name is not null) >= 5 from public.client_words_history where word_id = (select id from ids)));
select pg_temp.check('CW u: the tables are closed; visitors can''t call the staff side',
  not has_table_privilege('anon', 'public.client_words', 'select') and not has_table_privilege('authenticated', 'public.client_words_history', 'select')
  and not has_function_privilege('anon', 'public.staff_words()', 'execute') and not has_function_privilege('anon', 'private.words_log(public.client_words,text,text,text)', 'execute'));
set request.jwt.claim.sub = '10000000-0000-0000-0000-0000c3a00001';
set role authenticated;
select pg_temp.try('client', 'show', null, null);
reset role;
select pg_temp.check('CW v: a signed-in client can''t use the staff side', pg_temp.r('client') ->> 'err' = 'not_allowed');
delete from public.client_words_blocks where client_id = '10000000-0000-0000-0000-0000c3a00001';
update public.client_words set state = 'ok', withdrawn_at = null where id = (select id from ids);
set role anon;
insert into r select 'down', public.site_words_act(jsonb_build_object('code', 'WORDSA0001', 'id', (select id from ids), 'act', 'remove'));
insert into r select 'again', public.site_words_save('{"code":"WORDSA0001","well":"On second thought, lovely.","honest":true}');
reset role;
select pg_temp.check('CW x: after taking it down they can write again, still one per visit', (pg_temp.r('again') ->> 'ok')::boolean
  and (select count(*) = 1 and bool_and(withdrawn_at is null and well like 'On second%' and goes_up_at > now()) from public.client_words where parent_id is null and client_id = '10000000-0000-0000-0000-0000c3a00001'));
select private.merge_clients('10000000-0000-0000-0000-0000c3a00003', '10000000-0000-0000-0000-0000c3a00001');
select pg_temp.check('CW w: words follow a merged client', (select client_id = '10000000-0000-0000-0000-0000c3a00003' from public.client_words where id = (select id from ids)));
update public.app_settings set value = 'false' where key = 'client_words';
