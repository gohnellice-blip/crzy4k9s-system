-- Tests: the client site's two doors (site_post and site_get).
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;

-- Some appointments in the next few days, so personal links and WORK have something to show.
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
select public.create_test_day(((now() at time zone 'America/Toronto')::date + 3));
reset request.jwt.claim.sub;

select pg_temp.check('every client and staff member has a 10-letter link code',
  not exists (select 1 from public.clients where link_code is null or length(link_code) <> 10)
  and not exists (select 1 from public.staff where link_code is null));
select pg_temp.check('Shauntra is Staff 1 and Ellice is Staff 2',
  (select site_number from public.staff where display_name = 'Shauntra') = 1
  and (select site_number from public.staff where display_name = 'Ellice') = 2);

-- ---------- as a website visitor ----------
set role anon;
do $$ begin perform 1 from public.clients limit 1; raise notice 'FAIL visitors cannot read clients';
exception when others then raise notice 'PASS visitors cannot read clients'; end $$;
do $$ begin perform 1 from public.app_settings limit 1; raise notice 'FAIL visitors cannot read settings';
exception when others then raise notice 'PASS visitors cannot read settings'; end $$;

create temp table r (label text, result jsonb);
grant all on r to anon;

insert into r select 'callback', public.site_post('{"type":"callback","name":"Jo","phone":"9055551234","callbackTime":"Days: MON","notes":"hi","website":""}');
insert into r select 'spam', public.site_post('{"type":"callback","name":"Bot","phone":"1","website":"http://spam"}');
insert into r select 'feedback', public.site_post('{"type":"feedback","name":"Not given","phone":"Not given","notes":"Lovely!"}');
insert into r select 'missing', public.site_post('{"type":"callback","name":"","phone":""}');
insert into r select 'intake', public.site_post('{
  "type":"intake","name":"Jane Smith","phone":"905-555-0101","email":"j@x.ca","address":"1 Main",
  "pets":[{"name":"Rex","type":"DOG","rabies":"YES","vetClinic":"Holland Landing Animal Hospital","breed":"Poodle",
           "age":"3 years","weight":"21-30 lbs","coat":"Curly","history":"Every 6 weeks","temperament":"Calm",
           "service":"Full groom","concerns":"","dontWant":"","recommendation":"Full groom"},
          {"name":"Tom","type":"CAT","rabies":"NO","vetClinic":"","breed":"DSH","age":"5","weight":"","coat":"Short",
           "history":"","temperament":"","service":"Nails","concerns":"","dontWant":"","recommendation":""}],
  "policies":["Pricing","Cancellation","Late arrival","Grooming and handling","Disclosure of concerns","Emergency veterinary care","Matted pets","Senior pets","Veterinary contact"],
  "signedAs":"Jane Smith","policyVersion":"Policies v1 - 2026-11-29","privacyConsent":true,"website":""}');
insert into r select 'intake no policies', public.site_post('{"type":"intake","name":"A B","phone":"1","pets":[{"name":"X","type":"DOG"}],"policies":["Cancellation"],"signedAs":"A B","privacyConsent":true}');
insert into r select 'intake note', public.site_post(jsonb_build_object('type', 'intake note',
  'intakeNo', (select result ->> 'intakeNo' from r where label = 'intake'), 'phone', '(905) 555-0101', 'note', 'Rex hates the dryer'));
insert into r select 'intake note wrong phone', public.site_post(jsonb_build_object('type', 'intake note',
  'intakeNo', (select result ->> 'intakeNo' from r where label = 'intake'), 'phone', '4165550000', 'note', 'sneaky'));
insert into r select 'lost link', public.site_post('{"type":"lost link","name":"rex","phone":"0101","notes":"Lost link"}');
insert into r select 'bad code', public.site_get('ZZZZZZZZZZ');
reset role;

select pg_temp.check('call back is saved', (select result ->> 'ok' from r where label = 'callback') = 'true'
  and exists (select 1 from public.requests where kind = 'callback' and details ->> 'name' = 'Jo'));
select pg_temp.check('spam trap answers OK but saves nothing',
  (select result ->> 'ok' from r where label = 'spam') = 'true'
  and not exists (select 1 from public.requests where details ->> 'name' = 'Bot'));
select pg_temp.check('feedback is saved', exists (select 1 from public.requests where kind = 'feedback'));
select pg_temp.check('call back without name/phone is refused', (select result ->> 'ok' from r where label = 'missing') = 'false');
select pg_temp.check('intake gives back a request number', (select result ->> 'intakeNo' from r where label = 'intake') like 'IN-%');
select pg_temp.check('intake makes a TEST client with a link code while test mode is on',
  exists (select 1 from public.clients where first_name = 'TEST Jane' and last_name = 'Smith' and is_test and link_code is not null));
select pg_temp.check('intake saves both pets with health and notes',
  (select count(*) from public.pets p join public.clients c on c.id = p.client_id
     join public.pet_health h on h.pet_id = p.id join public.pet_care_notes n on n.pet_id = p.id
    where c.first_name = 'TEST Jane') = 2
  and (select rabies_status from public.pet_health h join public.pets p on p.id = h.pet_id where p.name = 'Rex' and p.species = 'dog'
         and p.client_id = (select id from public.clients where first_name = 'TEST Jane')) = 'vaccinated');
select pg_temp.check('intake saves the signed policies',
  exists (select 1 from public.agreements a join public.clients c on c.id = a.client_id
           where c.first_name = 'TEST Jane' and a.signed_as = 'Jane Smith' and cardinality(a.policies) = 9));
select pg_temp.check('intake without every policy is refused', (select result ->> 'ok' from r where label = 'intake no policies') = 'false');
select pg_temp.check('forgotten note joins the same request (phone checked)',
  (select result ->> 'ok' from r where label = 'intake note') = 'true'
  and (select result ->> 'ok' from r where label = 'intake note wrong phone') = 'false'
  and (select details -> 'addedNotes' ->> 0 from public.requests where kind = 'intake'
        and intake_no = (select result ->> 'intakeNo' from r where label = 'intake')) = 'Rex hates the dryer');
select pg_temp.check('lost link finds the client by pet name + phone',
  (select details ->> 'match' from public.requests where kind = 'lost_link' order by created_at desc limit 1) like 'MATCH%TEST Jane Smith%');
select pg_temp.check('unknown personal link is refused', (select result ->> 'error' from r where label = 'bad code') = 'notfound');

-- ---------- a returning client's personal link ----------
create temp table maple as select * from public.clients where first_name = 'TEST Maple';
grant all on maple to anon;
set role anon;
insert into r select 'maple', public.site_get((select link_code from maple));
reset role;
select pg_temp.check('personal link shows the client''s pets and upcoming appointments',
  (select jsonb_array_length(result -> 'pets') > 0 and jsonb_array_length(result -> 'appointments') > 0
          and result -> 'staff' is null from r where label = 'maple'));

-- Another client's code, looked up before switching to the anonymous role (anon can't read clients).
create temp table jane as select link_code from public.clients c where c.first_name = 'TEST Jane';
grant select on jane to anon;
set role anon;
insert into r select 'cancel', public.site_post(jsonb_build_object('type', 'cancel', 'code', (select link_code from maple),
  'ticket', (select result -> 'appointments' -> 0 ->> 'ticket' from r where label = 'maple'), 'acknowledged', true));
insert into r select 'cancel other client', public.site_post(jsonb_build_object('type', 'cancel', 'code', (select link_code from jane),
  'ticket', (select result -> 'appointments' -> 0 ->> 'ticket' from r where label = 'maple'), 'acknowledged', true));
reset role;
set role anon;
insert into r select 'plus', public.site_post(jsonb_build_object('type', 'appointment', 'code', (select link_code from maple),
  'pet', 'Biscuit', 'service', 'Full groom', 'bookingWorks', '1st: MON AM', 'bookingNot', '', 'notes', ''));
insert into r select 'maple again', public.site_get((select link_code from maple));
reset role;
select pg_temp.check('114: the old cancel REQUEST path is closed (cancelling is instant through site_cancel)',
  (select result ->> 'error' from r where label = 'cancel') = 'use_cancel'
  and not exists (select 1 from public.requests where kind = 'cancel' and status = 'pending'));
select pg_temp.check('114: closed for every client (nothing saved for someone else''s appointment either)',
  (select result ->> 'error' from r where label = 'cancel other client') = 'use_cancel');
select pg_temp.check('"+" request is saved', (select result ->> 'ok' from r where label = 'plus') = 'true');
select pg_temp.check('the client sees the "+" request as a Pending notification',
  (select jsonb_array_length(result -> 'notifications') from r where label = 'maple again') = 1
  and (select result -> 'notifications' -> 0 ->> 'status' from r where label = 'maple again') = 'Pending');

-- ---------- staff links ----------
create temp table codes as select display_name, link_code from public.staff;
grant all on codes to anon;
set role anon;
insert into r select 'ellice', public.site_get((select link_code from codes where display_name = 'Ellice'));
insert into r select 'shauntra', public.site_get((select link_code from codes where display_name = 'Shauntra'));
insert into r select 'note', public.site_post(jsonb_build_object('type', 'staff note', 'code', (select link_code from codes where display_name = 'Shauntra'), 'message', 'Out of shampoo'));
insert into r select 'note by client', public.site_post(jsonb_build_object('type', 'staff note', 'code', (select link_code from maple), 'message', 'hack'));
reset role;
select pg_temp.check('Ellice''s link opens Staff 2 with WORK, notes and NOTIFICATIONS',
  (select (result -> 'staff' ->> 'number')::int = 2 and result -> 'staff' -> 'work' -> 'days' is not null
          and result -> 'staff' -> 'alerts' is not null from r where label = 'ellice'));
select pg_temp.check('Shauntra''s link opens Staff 1 without NOTIFICATIONS',
  (select (result -> 'staff' ->> 'number')::int = 1 and result -> 'staff' -> 'alerts' is null from r where label = 'shauntra'));
select pg_temp.check('WORK lists this groomer''s own appointments',
  (select exists (select 1 from jsonb_each(result -> 'staff' -> 'work' -> 'days') d where jsonb_array_length(d.value -> 'schedule') > 0)
     from r where label = 'ellice'));
select pg_temp.check('staff note is saved and returned',
  (select result -> 'notes' -> 0 ->> 'message' from r where label = 'note') = 'Out of shampoo');
select pg_temp.check('a client code cannot write staff notes', (select result ->> 'error' from r where label = 'note by client') = 'notstaff');
select pg_temp.check('open requests show on Ellice''s NOTIFICATIONS',
  (select jsonb_array_length(result -> 'staff' -> 'alerts' -> 'urgent') + jsonb_array_length(result -> 'staff' -> 'alerts' -> 'requests')
     from r where label = 'ellice') >= 5);

set role anon;
insert into r select 'done', public.site_post(jsonb_build_object('type', 'staff done', 'code', (select link_code from codes where display_name = 'Ellice'),
  'kind', 'request', 'row', (select result -> 'staff' -> 'alerts' -> 'urgent' -> 0 -> 'done' ->> 'row' from r where label = 'ellice')));
insert into r select 'done by shauntra', public.site_post(jsonb_build_object('type', 'staff done', 'code', (select link_code from codes where display_name = 'Shauntra'),
  'kind', 'task', 'row', (select result -> 'staff' -> 'alerts' -> 'due' -> 0 -> 'done' ->> 'row' from r where label = 'ellice')));
insert into r select 'task done', public.site_post(jsonb_build_object('type', 'staff done', 'code', (select link_code from codes where display_name = 'Ellice'),
  'kind', 'task', 'row', (select result -> 'staff' -> 'alerts' -> 'due' -> 0 -> 'done' ->> 'row' from r where label = 'ellice')));
insert into r select 'note done', public.site_post(jsonb_build_object('type', 'staff note done', 'code', (select link_code from codes where display_name = 'Ellice'),
  'row', (select result -> 'notes' -> 0 ->> 'row' from r where label = 'note')));
reset role;
select pg_temp.check('Ellice can tick a request DONE', (select result ->> 'ok' from r where label = 'done') = 'true');
select pg_temp.check('only Ellice gets the NOTIFICATIONS DONE buttons', (select result ->> 'error' from r where label = 'done by shauntra') = 'notstaff');
select pg_temp.check('ticking a task DONE moves it off the due list',
  (select result ->> 'ok' from r where label = 'task done') = 'true'
  and exists (select 1 from public.tasks where last_done = (now() at time zone 'America/Toronto')::date));
select pg_temp.check('a staff note can be cleared', (select result ->> 'ok' from r where label = 'note done') = 'true'
  and (select jsonb_array_length(result -> 'notes') from r where label = 'note done') = 0);

-- Leave the shared test data as it was for any later test.
delete from public.requests;
