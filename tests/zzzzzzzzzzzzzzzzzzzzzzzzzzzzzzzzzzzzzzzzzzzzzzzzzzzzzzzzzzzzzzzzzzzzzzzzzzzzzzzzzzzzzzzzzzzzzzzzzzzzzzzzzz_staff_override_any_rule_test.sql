-- Tests: staff who choose "anyway" get past every scheduling rule except a real double booking; clients never do.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, last_name, phone) values ('47200000-0000-0000-0000-0000000000c1', 'TEST', 'Override', '+19055550172');
insert into public.pets (id, client_id, name, species) values ('47200000-0000-0000-0000-0000000000d1', '47200000-0000-0000-0000-0000000000c1', 'TEST Sunday', 'dog');
insert into public.time_off (staff_id, starts_at, ends_at) values ('00000000-0000-0000-0000-00000000000e', '2027-02-23 12:00 America/Toronto', '2027-02-23 15:00 America/Toronto');
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
do $$ declare m text; svc uuid := (select id from public.services where name = 'Nail trim' and active limit 1); a uuid; begin
  begin perform public.book_appointment('47200000-0000-0000-0000-0000000000d1', svc, '2027-02-21 22:00 America/Toronto', 0, 0, '00000000-0000-0000-0000-00000000000e', null); m := 'no error';
  exception when others then m := sqlerrm; end;
  perform pg_temp.check('OV a: a plain booking on a Sunday night is still refused (' || m || ')', m <> 'no error');
  a := public.book_appointment_anyway('47200000-0000-0000-0000-0000000000d1', svc, '2027-02-21 22:00 America/Toronto', 0, 0, '00000000-0000-0000-0000-00000000000e', null);
  perform pg_temp.check('OV b: "book anyway" saves it, outside working days and opening hours', a is not null);
  perform set_config('crzy.skip_rules', '', true);   -- each real call is its own transaction; here they share one
  begin perform public.book_appointment('47200000-0000-0000-0000-0000000000d1', svc, '2027-02-23 13:00 America/Toronto', 0, 0, '00000000-0000-0000-0000-00000000000e', null); m := 'no error';
  exception when others then m := sqlerrm; end;
  perform pg_temp.check('OV c: a plain booking in personal time is still refused (' || m || ')', m like '%personal time%');
  a := public.book_appointment_anyway('47200000-0000-0000-0000-0000000000d1', svc, '2027-02-23 13:00 America/Toronto', 0, 0, '00000000-0000-0000-0000-00000000000e', null);
  perform pg_temp.check('OV d: "book anyway" saves it in personal time', a is not null);
  begin perform public.book_appointment_anyway('47200000-0000-0000-0000-0000000000d1', svc, '2027-02-23 13:00 America/Toronto', 0, 0, '00000000-0000-0000-0000-00000000000e', null); m := 'no error';
  exception when others then m := sqlerrm; end;
  perform pg_temp.check('OV e: "book anyway" never double-books (' || m || ')', m like '%already has an appointment then%');
end $$;
reset role;
set request.jwt.claim.sub = '47200000-0000-0000-0000-0000000000c9';
set role authenticated;
do $$ begin
  perform public.book_appointment_anyway('47200000-0000-0000-0000-0000000000d1', (select id from public.services where name = 'Nail trim' and active limit 1), '2027-02-22 22:00 America/Toronto', 0, 0, '00000000-0000-0000-0000-00000000000e', null);
  raise notice 'FAIL OV f: someone who is not staff cannot book anyway';
exception when others then raise notice 'PASS OV f: someone who is not staff cannot book anyway'; end $$;
reset role;
reset request.jwt.claim.sub;
