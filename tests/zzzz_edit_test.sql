-- Tests: changing a booked appointment, and price-change guardrails.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
create or replace function pg_temp.svc(n text) returns uuid language sql as $$ select id from public.services where name = n $$;
create or replace function pg_temp.fails(label text, stmt text, expect text) returns void language plpgsql as $$
begin
  execute stmt;
  raise notice 'FAIL %', label;
exception when others then
  raise notice '% % [%]', case when sqlerrm ilike '%' || expect || '%' then 'PASS' else 'FAIL' end, label, sqlerrm;
end $$;

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
insert into public.clients (id, first_name) values ('10000000-0000-0000-0000-0000000000e1', 'Edit Test');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-0000000000e1', '10000000-0000-0000-0000-0000000000e1', 'Ed', 'dog'),
  ('20000000-0000-0000-0000-0000000000e2', '10000000-0000-0000-0000-0000000000e1', 'Edna', 'dog');
create temp table t as select public.book_appointment('20000000-0000-0000-0000-0000000000e1',
  pg_temp.svc('Full Service, up to 20 lb'), ('2030-03-12 09:00'::timestamp) at time zone 'America/Toronto') as a;
create temp table it as select id from public.appointment_items where appointment_id = (select a from t);

select pg_temp.fails('a price change needs a reason',
  format('select public.change_price(%L, 50, %L)', (select id from it), 'Because'), 'reason');
select pg_temp.fails('"Other" needs a note',
  format('select public.change_price(%L, 50, %L)', (select id from it), 'Other'), 'note');
select public.change_price((select id from it), 80, 'Goodwill', 'Senior with bad skin');
select pg_temp.check('price changed with a reason',
  (select quoted_price = 80 from public.appointment_items where id = (select id from it)));
select pg_temp.check('the change is logged with who, old, new and why',
  (select count(*) = 1 from public.price_changes where appointment_item_id = (select id from it)
     and reason = 'Goodwill' and new_price = 80 and changed_by = '00000000-0000-0000-0000-00000000000e'));

update public.appointment_items set quoted_price = 70 where id = (select id from it);
select pg_temp.check('a direct edit is still logged ("no reason given")',
  (select count(*) = 1 from public.price_changes where appointment_item_id = (select id from it) and reason like 'Changed directly%'));

select public.set_appointment_length((select a from t), 150);
select pg_temp.check('length changed',
  (select ends_at - starts_at = interval '150 minutes' from public.appointments where id = (select a from t)));

select public.add_item((select a from t), '20000000-0000-0000-0000-0000000000e2', pg_temp.svc('Full Service, up to 20 lb'));
select pg_temp.check('second pet added and the appointment got longer',
  (select count(*) = 2 from public.appointment_items where appointment_id = (select a from t))
  and (select ends_at - starts_at > interval '150 minutes' from public.appointments where id = (select a from t)));

select pg_temp.fails('a cat-only service can''t go on a dog',
  format('select public.change_item_service(%L, %L)', (select id from it),
         (select id from public.services where species = 'cat' and active limit 1)), 'cat service');

select public.change_groomers((select a from t), array['00000000-0000-0000-0000-00000000000a'::uuid]);
select pg_temp.check('groomer changed',
  (select array_agg(staff_id) = array['00000000-0000-0000-0000-00000000000a'::uuid] from public.appointment_staff where appointment_id = (select a from t)));

select public.set_appointment_notes((select a from t), 'Owner will be 10 min late');
select pg_temp.check('note saved', (select notes = 'Owner will be 10 min late' from public.appointments where id = (select a from t)));

select public.close_with_payment((select a from t), '[{"amount": 100, "method": "debit"}]');
select pg_temp.check('closing locks in final prices and records the payment',
  (select status = 'done' from public.appointments where id = (select a from t))
  and (select bool_and(final_price is not null) from public.appointment_items where appointment_id = (select a from t))
  and (select sum(amount) = 100 from public.payments where appointment_id = (select a from t)));
select pg_temp.check('locking in the final price is not listed as a price change',
  (select count(*) = 0 from public.price_changes where appointment_id = (select a from t) and reason like 'Closed%'));
select pg_temp.fails('a closed appointment can''t be changed',
  format('select public.set_appointment_length(%L, 60)', (select a from t)), 'Only booked');
