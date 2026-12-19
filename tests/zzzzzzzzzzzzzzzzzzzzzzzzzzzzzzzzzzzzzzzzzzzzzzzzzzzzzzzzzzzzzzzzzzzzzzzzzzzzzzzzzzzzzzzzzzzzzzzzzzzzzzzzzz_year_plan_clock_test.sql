-- Tests: a year plan keeps the same clock time across the March and November clock changes.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, last_name, phone) values ('47300000-0000-0000-0000-0000000000c1', 'TEST', 'Yearplan', '+19055550173');
insert into public.pets (id, client_id, name, species, weight_lbs) values ('47300000-0000-0000-0000-0000000000d1', '47300000-0000-0000-0000-0000000000c1', 'TEST Clock', 'dog', 15);
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
select pg_temp.check('YP a: 9 visits from Tue Mar 2 2027 at 11:00 AM are all wanted at 11:00 AM Toronto time',
  (select count(*) = 9 and bool_and(to_char((e ->> 'wanted')::timestamptz at time zone 'America/Toronto', 'HH24:MI') = '11:00')
     from jsonb_array_elements(public.plan_year_preview('47300000-0000-0000-0000-0000000000d1',
       (select id from public.services where name = 'Haircut Coat, up to 20 lb'), '00000000-0000-0000-0000-00000000000e',
       '2027-03-02 11:00 America/Toronto', 6, 9)) e));
select pg_temp.check('YP b: a plan started in summer keeps its time into winter',
  (select bool_and(to_char((e ->> 'wanted')::timestamptz at time zone 'America/Toronto', 'HH24:MI') = '14:00')
     from jsonb_array_elements(public.plan_year_preview('47300000-0000-0000-0000-0000000000d1',
       (select id from public.services where name = 'Haircut Coat, up to 20 lb'), '00000000-0000-0000-0000-00000000000e',
       '2027-07-06 14:00 America/Toronto', 6, 6)) e));
reset role;
reset request.jwt.claim.sub;
delete from public.pets where id = '47300000-0000-0000-0000-0000000000d1';
delete from public.clients where id = '47300000-0000-0000-0000-0000000000c1';
