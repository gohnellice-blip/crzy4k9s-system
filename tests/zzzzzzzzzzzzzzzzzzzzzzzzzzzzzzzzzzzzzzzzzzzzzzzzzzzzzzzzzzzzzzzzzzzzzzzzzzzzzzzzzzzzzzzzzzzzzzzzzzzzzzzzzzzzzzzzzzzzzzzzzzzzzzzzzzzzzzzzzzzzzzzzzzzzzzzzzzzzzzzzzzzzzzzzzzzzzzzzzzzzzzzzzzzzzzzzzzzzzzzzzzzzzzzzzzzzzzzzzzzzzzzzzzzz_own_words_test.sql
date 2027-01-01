-- Tests: "ok, see you then" after a reminder confirms the visit (Jan 2, 2027); questions, changes and other days don't.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
begin;
update app_settings set value=value||'{"enabled":true,"test_only":false}' where key='texting';
insert into clients(id,first_name,phone,link_code,text_consent) values('10000000-0000-0000-0000-00000000fa01','Cora','905-555-0555','CORACORA24',true);
insert into pets(id,client_id,name,species) values('20000000-0000-0000-0000-00000000fa01','10000000-0000-0000-0000-00000000fa01','Biscuit','dog');
set local session_replication_role=replica;
insert into appointments(id,client_id,starts_at,ends_at,status,allow_overlap) select x.id::uuid,'10000000-0000-0000-0000-00000000fa01',((now() at time zone 'America/Toronto')::date+x.d+time '14:50') at time zone 'America/Toronto',((now() at time zone 'America/Toronto')::date+x.d+time '15:50') at time zone 'America/Toronto','booked',true from (values('30000000-0000-0000-0000-00000000fa01',3),('30000000-0000-0000-0000-00000000fa02',45)) x(id,d);
insert into appointment_items(appointment_id,pet_id,description,quoted_price) select id,'20000000-0000-0000-0000-00000000fa01','Nail Trim',25 from appointments where client_id='10000000-0000-0000-0000-00000000fa01';
set local session_replication_role=origin;
create function pg_temp.s(m text, extra text default null) returns text language plpgsql as $$ declare o text; begin
 delete from messages where phone='+19055550555'; delete from text_sessions where phone='+19055550555';
 insert into messages(client_id,appointment_id,direction,phone,body,template,status,created_at) values('10000000-0000-0000-0000-00000000fa01','30000000-0000-0000-0000-00000000fa01','outgoing','+19055550555','Reply C','reminder_3day','delivered',now()-interval '2 hours');
 if extra is not null then insert into messages(client_id,direction,phone,body,template,status,created_at) values('10000000-0000-0000-0000-00000000fa01','outgoing','+19055550555','x',extra,'delivered',now()-interval '4 hours'+interval '3 hours'); end if;
 perform texts_incoming('+19055550555',m,gen_random_uuid()::text);
 select string_agg(template,',') into o from messages where phone='+19055550555' and direction='outgoing' and created_at=now(); return coalesce(o,'-'); end $$;
create function pg_temp.wd(n int) returns text language sql as $$ select trim(to_char((now() at time zone 'America/Toronto')::date+n,'Day')) $$;
create function pg_temp.st(m text) returns text language plpgsql as $$ declare o text; begin delete from messages where phone='+19055550555'; delete from text_sessions where phone='+19055550555';
 perform texts_outgoing('+19055550555','Hi, Ellice here',gen_random_uuid()::text); perform texts_incoming('+19055550555',m,gen_random_uuid()::text);
 select string_agg(template,',') into o from messages where phone='+19055550555' and direction='outgoing' and template<>'quo_app'; return coalesce(o,'-'); end $$;

select pg_temp.check('OW1: a plain yes, thanks or "see you then" after the reminder confirms', (select bool_and(pg_temp.s(x) = 'confirmed')
  from unnest(array['Ok, we''ll be there', 'ok see you then', 'Thank you', '👍', 'yes', 'Sounds good', 'thx', 'Biscuit will be there', 'C',
                    'See you ' || pg_temp.wd(3) || '!', 'Great, see you ' || pg_temp.wd(3) || ' at 2:50', 'Perfect, thank you Ellice!']) x));
select pg_temp.check('OW2: questions, changes, a no, lateness and plain good wishes don''t confirm', (select bool_and(pg_temp.s(x) not like '%confirmed%')
  from unnest(array['Happy New Year!', 'hi', 'Thanks, can we come at 3?', 'ok but can we move it', 'thank you but we need to cancel', 'no', 'no thanks',
                    'thanks, we can''t make it', 'Have a great day', 'not sure yet', 'We will be late', 'yes but earlier please', 'ok what time is it?', '❤️']) x));
select pg_temp.check('OW3: another day or time gets the visit''s real day and time, not a confirmation', (select bool_and(pg_temp.s(x) ~ '^helper_(next_appt|booked_list)$')
  from unnest(array['Ok see you ' || pg_temp.wd(4), 'See you at 4']) x));
select pg_temp.check('OW4: "ok thanks" answers a person, or a "confirmed" text, when that came last', pg_temp.s('ok thanks', 'quo_app') = '-'
  and pg_temp.s('ok thanks', 'confirmed') = '-' and pg_temp.s('ok thanks', 'heads_up') = '-');
select pg_temp.check('OW5: while Shauntra or Ellice are texting: statements get nothing, questions and worries are answered',
  pg_temp.st('Tuesday works for us') = '-' and pg_temp.st('I''m around tomorrow or we can chat Friday') = '-'
  and pg_temp.st('what is your address') = 'helper_address' and pg_temp.st('he is limping') = 'helper_health');
rollback;
