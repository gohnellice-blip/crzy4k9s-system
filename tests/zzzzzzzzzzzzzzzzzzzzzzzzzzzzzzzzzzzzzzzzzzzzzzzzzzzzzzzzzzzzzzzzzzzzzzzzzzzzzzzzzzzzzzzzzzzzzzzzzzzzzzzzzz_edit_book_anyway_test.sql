-- Tests: past the daily hours or the full-service finish time, the plain edit refuses and the "_anyway" edit goes ahead for staff.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, last_name, phone) values ('45000000-0000-0000-0000-0000000000c1', 'TEST', 'Anyway', '+19055550145');
insert into public.pets (id, client_id, name, species) values ('45000000-0000-0000-0000-0000000000d1', '45000000-0000-0000-0000-0000000000c1', 'TEST Longday', 'dog');
-- Tuesday Feb 16, 2027: one long visit for Ellice (9:00 to 4:30 = 450 of her 480 minutes), and a late one on the Wednesday (5:00 to 5:50).
insert into public.appointments (id, client_id, starts_at, ends_at, status, source) values
  ('45000000-0000-0000-0000-0000000000a1', '45000000-0000-0000-0000-0000000000c1', '2027-02-16 09:00 America/Toronto', '2027-02-16 16:30 America/Toronto', 'booked', 'staff'),
  ('45000000-0000-0000-0000-0000000000a2', '45000000-0000-0000-0000-0000000000c1', '2027-02-17 17:00 America/Toronto', '2027-02-17 17:50 America/Toronto', 'booked', 'staff'),
  ('45000000-0000-0000-0000-0000000000a3', '45000000-0000-0000-0000-0000000000c1', '2027-02-17 18:10 America/Toronto', '2027-02-17 18:20 America/Toronto', 'booked', 'staff');
insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, planned_minutes)
  select a.id, '45000000-0000-0000-0000-0000000000d1', s.id, s.name, 100, 60
    from (values ('45000000-0000-0000-0000-0000000000a1'::uuid), ('45000000-0000-0000-0000-0000000000a2'::uuid)) a(id),
         (select id, name from public.services where category = 'groom' and species = 'dog' and active order by sort_order limit 1) s;
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price, planned_minutes)
  values ('45000000-0000-0000-0000-0000000000a3', '45000000-0000-0000-0000-0000000000d1', 'Nail trim', 25, 10);
insert into public.appointment_staff (appointment_id, staff_id)
  select id, '00000000-0000-0000-0000-00000000000e' from public.appointments where client_id = '45000000-0000-0000-0000-0000000000c1';

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
do $$ declare m text; begin
  begin perform public.set_appointment_length('45000000-0000-0000-0000-0000000000a1', 500); m := 'no error';
  exception when others then m := sqlerrm; end;
  perform pg_temp.check('BA a: the plain length change still refuses past the daily hours (' || m || ')', m like 'That would go past%');
  perform public.set_appointment_length_anyway('45000000-0000-0000-0000-0000000000a1', 500);
  perform pg_temp.check('BA b: "anyway" saves the longer length and leaves a line on the note',
    (select extract(epoch from (ends_at - starts_at)) / 60 = 500 and notes like '%Changed past a booking limit%' from public.appointments where id = '45000000-0000-0000-0000-0000000000a1'));

  begin perform public.add_item('45000000-0000-0000-0000-0000000000a1', '45000000-0000-0000-0000-0000000000d1', (select id from public.services where name = 'Nail trim' and active limit 1), 0, 0); m := 'no error';
  exception when others then m := sqlerrm; end;
  perform pg_temp.check('BA c: the plain "add a service" still refuses (' || m || ')', m like 'That would go past%');
  perform public.add_item_anyway('45000000-0000-0000-0000-0000000000a1', '45000000-0000-0000-0000-0000000000d1', (select id from public.services where name = 'Nail trim' and active limit 1), 0, 0);
  perform pg_temp.check('BA d: "anyway" adds the service, and the note line is not doubled',
    (select count(*) = 2 from public.appointment_items where appointment_id = '45000000-0000-0000-0000-0000000000a1')
    and (select (length(notes) - length(replace(notes, 'Changed past a booking limit', ''))) / length('Changed past a booking limit') = 1 from public.appointments where id = '45000000-0000-0000-0000-0000000000a1'));

  begin perform public.set_appointment_length('45000000-0000-0000-0000-0000000000a2', 65); m := 'no error';
  exception when others then m := sqlerrm; end;
  perform pg_temp.check('BA e: the plain length change refuses a full service that ends after the finish time (' || m || ')', m like 'Full service has to finish by%');
  perform public.set_appointment_length_anyway('45000000-0000-0000-0000-0000000000a2', 65);
  perform pg_temp.check('BA f: "anyway" lets it end at 6:05',
    (select ends_at = '2027-02-17 18:05 America/Toronto'::timestamptz from public.appointments where id = '45000000-0000-0000-0000-0000000000a2'));

  begin perform public.set_appointment_length_anyway('45000000-0000-0000-0000-0000000000a2', 75); m := 'no error';
  exception when others then m := sqlerrm; end;
  perform pg_temp.check('BA g: "anyway" still never double-books (' || m || ')', m like '%already has an appointment then%');
end $$;
reset role;

set request.jwt.claim.sub = '45000000-0000-0000-0000-0000000000c9';
set role authenticated;
do $$ begin
  perform public.set_appointment_length_anyway('45000000-0000-0000-0000-0000000000a2', 30);
  raise notice 'FAIL BA h: someone who is not staff is refused';
exception when others then raise notice 'PASS BA h: someone who is not staff is refused'; end $$;
reset role;
