-- Tests: refunds (SH-19 part 2, Dec 18). TEST data only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, last_name, phone, email, address, link_code) values
  ('10000000-0000-0000-0000-000000800a01', 'TEST Refund', 'Client', '905-555-8001', 'rf@x.ca', '1 Main St, Holland Landing ON L9N 1A1', 'REFUND8001');
create temp table t800 (label text, ok boolean);
create temp table r800 (k text, j jsonb);
create temp table s800 (k text, id uuid);
grant all on t800, r800, s800 to authenticated, anon;

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
-- A sale to refund: Triple Oil $29.99 + HST $3.90 = $33.89, paid $35.89 debit with a typed $2 tip.
insert into s800 select 'sale', public.staff_sell('10000000-0000-0000-0000-000000800a01', null,
  jsonb_build_array(jsonb_build_object('service_id', (select id from public.services where name = 'Triple Oil, 1 oz (take home)'))),
  '[{"amount": 35.89, "method": "debit", "tip": 2}]');
insert into s800 select 'pay', id from public.payments where sale_id = (select id from s800 where k = 'sale');
insert into r800 select 'before', public.staff_money_report((now() at time zone 'America/Toronto')::date, (now() at time zone 'America/Toronto')::date);
reset role;

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';   -- Shauntra can refund too
set role authenticated;
do $$ declare pid uuid := (select id from s800 where k = 'pay'); begin
  begin perform public.staff_refund(pid, 40, 'debit', 'TEST too much'); insert into t800 values ('a', false);
  exception when others then insert into t800 values ('a', sqlerrm = 'too_much'); end;
  begin perform public.staff_refund(pid, 5, 'debit', '  '); insert into t800 values ('b', false);
  exception when others then insert into t800 values ('b', sqlerrm = 'reason_needed'); end;
  begin perform public.staff_refund(pid, 5, 'amex', 'TEST'); insert into t800 values ('c', false);
  exception when others then insert into t800 values ('c', sqlerrm = 'bad_method'); end;
  begin perform public.staff_refund(pid, -5, 'debit', 'TEST'); insert into t800 values ('d', false);
  exception when others then insert into t800 values ('d', sqlerrm = 'bad_amount'); end;
end $$;
-- Half back: $17.95 on debit (the bottle leaked).
insert into s800 select 'r1', public.staff_refund((select id from s800 where k = 'pay'), 17.95, 'debit', 'TEST bottle leaked');
do $$ begin
  begin perform public.staff_refund((select id from s800 where k = 'pay'), 18, 'cash', 'TEST'); insert into t800 values ('e', false);
  exception when others then insert into t800 values ('e', sqlerrm = 'too_much'); end;
  begin perform public.staff_undo_sale((select id from s800 where k = 'sale')); insert into t800 values ('f', false);
  exception when others then insert into t800 values ('f', sqlerrm = 'has_refund'); end;
end $$;
insert into r800 select 'after', public.staff_money_report((now() at time zone 'America/Toronto')::date, (now() at time zone 'America/Toronto')::date);
reset role;

select pg_temp.check('SH19R a: never more than was paid', (select ok from t800 where label = 'a'));
select pg_temp.check('SH19R b: a reason is required', (select ok from t800 where label = 'b'));
select pg_temp.check('SH19R c: a card type we don''t take is refused', (select ok from t800 where label = 'c'));
select pg_temp.check('SH19R d: a refund must be more than $0', (select ok from t800 where label = 'd'));
select pg_temp.check('SH19R e: what''s left to refund shrinks after each refund', (select ok from t800 where label = 'e'));
select pg_temp.check('SH19R f: a sale with a refund can''t be undone as a mistake', (select ok from t800 where label = 'f'));
select pg_temp.check('SH19R g: half back splits like the payment (products $15.00, HST $1.95, tip $1.00), by Shauntra',
  (select products = 15.00 and hst = 1.95 and tip = 1.00 and services = 0 and fees = 0
          and refunded_by = '00000000-0000-0000-0000-00000000000a' and reason = 'TEST bottle leaked'
     from public.refunds where id = (select id from s800 where k = 'r1')));
select pg_temp.check('SH19R h: the report shows the refund on its own and money in after refunds',
  (select (a.j #>> '{refunds,total}')::numeric - coalesce((b.j #>> '{refunds,total}')::numeric, 0) = 17.95
      and (a.j #>> '{refunds,hst}')::numeric - coalesce((b.j #>> '{refunds,hst}')::numeric, 0) = 1.95
      and (a.j #>> '{money_in,total}')::numeric = (b.j #>> '{money_in,total}')::numeric
      and (a.j #>> '{money_in,after_refunds}')::numeric = (a.j #>> '{money_in,total}')::numeric - (a.j #>> '{refunds,total}')::numeric
     from r800 a, r800 b where a.k = 'after' and b.k = 'before'));
select pg_temp.check('SH19R i: Payments lists the refund as a negative line, and the payment knows it was refunded',
  (select count(*) filter (where p ->> 'what' = 'refund' and (p ->> 'amount')::numeric = -17.95 and p ->> 'groomer' = 'Shauntra'
                             and p ->> 'reason' = 'TEST bottle leaked') = 1
          and count(*) filter (where p ->> 'payment_id' = (select id::text from s800 where k = 'pay') and p ->> 'what' = 'product_sale'
                                 and (p ->> 'refunded')::numeric = 17.95) = 1
     from r800 a, jsonb_array_elements(a.j -> 'payments') p where a.k = 'after'));

-- Safety
do $$ begin
  begin insert into public.payments (client_id, amount, method) values ('10000000-0000-0000-0000-000000800a01', -10, 'cash'); insert into t800 values ('j', false);
  exception when check_violation then insert into t800 values ('j', true); end;
  begin insert into public.payments (client_id, amount, method) values ('10000000-0000-0000-0000-000000800a01', 0, 'cash');
        insert into t800 values ('k', true);
  exception when others then insert into t800 values ('k', false); end;
end $$;
delete from public.payments where client_id = '10000000-0000-0000-0000-000000800a01' and amount = 0;
select pg_temp.check('SH19R j: a negative payment is refused (refunds are the only way back)', (select ok from t800 where label = 'j'));
select pg_temp.check('SH19R k: a $0 payment (free visit) is still allowed', (select ok from t800 where label = 'k'));
set role anon;
do $$ begin
  begin perform public.staff_refund((select id from s800 where k = 'pay'), 1, 'cash', 'x'); insert into t800 values ('l', false);
  exception when others then insert into t800 values ('l', true); end;
end $$;
reset role;
select pg_temp.check('SH19R l: the public can''t record a refund', (select ok from t800 where label = 'l'));
set request.jwt.claim.sub = '20000000-0000-0000-0000-00000000c11e';
set role authenticated;
do $$ begin
  begin perform public.staff_refund((select id from s800 where k = 'pay'), 1, 'cash', 'x'); insert into t800 values ('m', false);
  exception when others then insert into t800 values ('m', sqlerrm = 'not_allowed'); end;
  begin insert into public.refunds (payment_id, amount, method, reason) values ((select id from s800 where k = 'pay'), 1, 'cash', 'x');
        insert into t800 values ('n', false);
  exception when others then insert into t800 values ('n', true); end;
end $$;
insert into t800 select 'o', count(*) = 0 from public.refunds;
reset role;
select pg_temp.check('SH19R m: a signed-in client can''t record a refund', (select ok from t800 where label = 'm'));
select pg_temp.check('SH19R n: nobody can write a refund around the checks', (select ok from t800 where label = 'n'));
select pg_temp.check('SH19R o: a signed-in client can''t see refunds', (select ok from t800 where label = 'o'));

-- Undo: today's yes, older no.
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
insert into s800 select 'r2', public.staff_refund((select id from s800 where k = 'pay'), 1, 'cash', 'TEST second');
select public.staff_undo_refund((select id from s800 where k = 'r2'));
reset role;
update public.refunds set refunded_at = now() - interval '3 days' where id = (select id from s800 where k = 'r1');
set role authenticated;
do $$ begin
  begin perform public.staff_undo_refund((select id from s800 where k = 'r1')); insert into t800 values ('p', false);
  exception when others then insert into t800 values ('p', sqlerrm = 'too_late'); end;
end $$;
reset role;
reset request.jwt.claim.sub;
select pg_temp.check('SH19R p: today''s refund can be undone', (select not exists (select 1 from public.refunds where id = (select id from s800 where k = 'r2'))));
select pg_temp.check('SH19R q: an older refund can''t be undone', (select ok from t800 where label = 'p'));
