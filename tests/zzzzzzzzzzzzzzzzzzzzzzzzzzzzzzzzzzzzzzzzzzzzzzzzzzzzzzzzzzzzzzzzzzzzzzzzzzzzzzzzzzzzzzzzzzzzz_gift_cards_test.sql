-- Tests: gift cards + tip override (SH-19 part 3, Dec 18). TEST data only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, link_code) values
  ('10000000-0000-0000-0000-000000970a01', 'TEST Giver', '905-555-9701', 'GIVERS9701');
insert into public.pets (id, client_id, name, species) values
  ('20000000-0000-0000-0000-000000970a01', '10000000-0000-0000-0000-000000970a01', 'TEST Present', 'dog');
set session_replication_role = replica;
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-000000970b01', '10000000-0000-0000-0000-000000970a01', now() + interval '1 hour', now() + interval '2 hours', 'booked', true),
  ('30000000-0000-0000-0000-000000970b02', '10000000-0000-0000-0000-000000970a01', now() + interval '3 hour', now() + interval '4 hours', 'booked', true);
insert into public.appointment_items (appointment_id, pet_id, description, quoted_price) values
  ('30000000-0000-0000-0000-000000970b01', '20000000-0000-0000-0000-000000970a01', 'Full groom', 100),
  ('30000000-0000-0000-0000-000000970b02', '20000000-0000-0000-0000-000000970a01', 'Bath', 50);
insert into public.appointment_staff (appointment_id, staff_id) values
  ('30000000-0000-0000-0000-000000970b01', '00000000-0000-0000-0000-00000000000e'),
  ('30000000-0000-0000-0000-000000970b02', '00000000-0000-0000-0000-00000000000e');
set session_replication_role = origin;
create temp table t970 (label text, ok boolean);
create temp table s970 (k text, id uuid, j jsonb);
grant all on t970, s970 to authenticated, anon;

set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';   -- Shauntra sells it
set role authenticated;
insert into s970 (k, j) select 'before', public.staff_money_report((now() at time zone 'America/Toronto')::date, (now() at time zone 'America/Toronto')::date);
do $$ begin
  begin perform public.staff_sell_gift_card(150, null, 'x', null, '[{"amount": 169.50, "method": "debit"}]'); insert into t970 values ('a', false);
  exception when others then insert into t970 values ('a', sqlerrm = 'gift_card_paid'); end;
  begin perform public.staff_sell_gift_card(0, null, 'x', null, '[{"amount": 0, "method": "debit"}]'); insert into t970 values ('b', false);
  exception when others then insert into t970 values ('b', sqlerrm = 'bad_amount'); end;
end $$;
-- $150 card bought by a walk-in for TEST Present's owner: $100 debit + $50 cash. Any amount works ($37.25 too).
insert into s970 (k, j) select 'card', public.staff_sell_gift_card(150, null, ' TEST Grandma ', 'TEST Giver', '[{"amount": 100, "method": "debit"}, {"amount": 50, "method": "cash"}]');
insert into s970 (k, j) select 'odd', public.staff_sell_gift_card(37.25, '10000000-0000-0000-0000-000000970a01', null, null, '[{"amount": 37.25, "method": "visa"}]');
reset role;
update s970 set id = (j ->> 'id')::uuid where k in ('card', 'odd');
select pg_temp.check('GC a: the payment must equal the card (no HST on a card)', (select ok from t970 where label = 'a'));
select pg_temp.check('GC b: a $0 card is refused', (select ok from t970 where label = 'b'));
select pg_temp.check('GC c: a card gets a readable code, the buyer and "for" names, who sold it',
  (select code ~ '^CZ-[A-HJKMNP-Z2-9]{6}$' and buyer_name = 'TEST Grandma' and for_name = 'TEST Giver' and sold_by = '00000000-0000-0000-0000-00000000000a'
     from public.gift_cards where id = (select id from s970 where k = 'card')));
select pg_temp.check('GC d: selling a card: money in, no sales, no HST',
  (select count(*) = 2 and sum(amount) = 150 and sum(services + products + fees + hst + tip) = 0 and bool_and(client_id is null)
     from public.payments where gift_card_sold_id = (select id from s970 where k = 'card')));

-- Use it: Cash out a $100 groom ($113) with $113 from the card + a $10 typed tip on debit.
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
select public.close_with_payment('30000000-0000-0000-0000-000000970b01',
  jsonb_build_array(jsonb_build_object('amount', 113, 'method', 'gift_card', 'gift_card', lower(replace((select j ->> 'code' from s970 where k = 'card'), '-', ' '))),
                    jsonb_build_object('amount', 10, 'method', 'debit', 'tip', 10)));
do $$ begin
  -- $37 left; a $56.50 bath can't take $56.50 from it.
  begin perform public.close_with_payment('30000000-0000-0000-0000-000000970b02',
          jsonb_build_array(jsonb_build_object('amount', 56.50, 'method', 'gift_card', 'gift_card', (select j ->> 'code' from s970 where k = 'card'))));
        insert into t970 values ('e', false);
  exception when others then insert into t970 values ('e', sqlerrm = 'gift_card_short'); end;
  begin perform public.close_with_payment('30000000-0000-0000-0000-000000970b02',
          '[{"amount": 56.50, "method": "gift_card", "gift_card": "CZ-NOPE00"}]');
        insert into t970 values ('f', false);
  exception when others then insert into t970 values ('f', sqlerrm = 'no_such_gift_card'); end;
  begin perform public.close_with_payment('30000000-0000-0000-0000-000000970b02', '[{"amount": 56.50, "method": "gift_card"}]');
        insert into t970 values ('g', false);
  exception when others then insert into t970 values ('g', sqlerrm = 'no_such_gift_card'); end;
end $$;
-- Bath $56.50: the last $37 from the card + $19.50 Visa. And a product with what's... (card now empty).
select public.close_with_payment('30000000-0000-0000-0000-000000970b02',
  jsonb_build_array(jsonb_build_object('amount', 37, 'method', 'gift_card', 'gift_card', (select j ->> 'code' from s970 where k = 'card')),
                    jsonb_build_object('amount', 19.50, 'method', 'visa')));
insert into s970 (k, j) select 'mid', public.staff_gift_cards((select j ->> 'code' from s970 where k = 'card'));
-- Products with the $37.25 card: Mini Balm $10.16.
insert into s970 (k, id) select 'sale', public.staff_sell('10000000-0000-0000-0000-000000970a01', null,
  jsonb_build_array(jsonb_build_object('service_id', (select id from public.services where name = 'Mini Balm (take home)'))),
  jsonb_build_array(jsonb_build_object('amount', 10.16, 'method', 'gift_card', 'gift_card', (select j ->> 'code' from s970 where k = 'odd'))));
-- Tip override: $10.16 paid, $5 typed tip refused, then allowed with tip_ok.
do $$ begin
  begin perform public.staff_sell(null, null, jsonb_build_array(jsonb_build_object('service_id', (select id from public.services where name = 'Mini Balm (take home)'))),
          '[{"amount": 10.16, "method": "cash", "tip": 5}]'); insert into t970 values ('h', false);
  exception when others then insert into t970 values ('h', sqlerrm = 'tip_too_big'); end;
end $$;
insert into s970 (k, id) select 'tipok', public.staff_sell(null, null, jsonb_build_array(jsonb_build_object('service_id', (select id from public.services where name = 'Mini Balm (take home)'))),
  '[{"amount": 10.16, "method": "cash", "tip": 5, "tip_ok": true}]');
reset role;

select pg_temp.check('GC e: a card can''t pay more than what''s left on it', (select ok from t970 where label = 'e'));
select pg_temp.check('GC f: an unknown code is refused', (select ok from t970 where label = 'f'));
select pg_temp.check('GC g: a gift card payment needs a code', (select ok from t970 where label = 'g'));
select pg_temp.check('GC h: a code typed in lower case with spaces still works; the card is used up after $113 + $37',
  (select private.gift_card_balance(id) = 0 from s970 where k = 'card'));
select pg_temp.check('GC i: paying with a card is a normal sale with HST (the $100 groom: services $100, HST $13 on the card payment share)',
  (select sum(services) = 100 and sum(hst) = 13 and sum(tip) = 10 from public.payments where appointment_id = '30000000-0000-0000-0000-000000970b01'));
select pg_temp.check('GC j: the look-up shows the card, its balance and both uses',
  (select (x -> 0 ->> 'balance')::numeric = 0 and jsonb_array_length(x -> 0 -> 'uses') = 2 and x -> 0 ->> 'buyer' = 'TEST Grandma'
     from (select j as x from s970 where k = 'mid') y));
select pg_temp.check('GC k: products can be paid with a card ($37.25 card now has $27.09)',
  (select private.gift_card_balance(id) = 27.09 from s970 where k = 'odd'));
select pg_temp.check('GC l: a big tip asks first (refused without the override)', (select ok from t970 where label = 'h'));
select pg_temp.check('GC m: staff override saves the tip as typed', (select tip = 5 and tip_entered from public.payments where sale_id = (select id from s970 where k = 'tipok')));

-- Refunds and cards
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
do $$ declare used uuid := (select id from public.payments where sale_id = (select id from s970 where k = 'sale'));
              sold uuid := (select id from public.payments where gift_card_sold_id = (select id from s970 where k = 'odd')); begin
  begin perform public.staff_refund(used, 10.16, 'cash', 'TEST'); insert into t970 values ('n', false);
  exception when others then insert into t970 values ('n', sqlerrm = 'gift_card_refund'); end;
  begin perform public.staff_refund(sold, 30, 'visa', 'TEST'); insert into t970 values ('o', false);
  exception when others then insert into t970 values ('o', sqlerrm = 'gift_card_spent'); end;
  begin perform public.staff_refund((select id from public.payments where sale_id = (select id from s970 where k = 'tipok')), 1, 'gift_card', 'TEST');
        insert into t970 values ('p', false);
  exception when others then insert into t970 values ('p', sqlerrm = 'gift_card_refund'); end;
end $$;
-- The balm goes back onto the card ($27.09 → $37.25), then $5 cash back for the card itself ($32.25 left).
select public.staff_refund((select id from public.payments where sale_id = (select id from s970 where k = 'sale')), 10.16, 'gift_card', 'TEST returned');
select public.staff_refund((select id from public.payments where gift_card_sold_id = (select id from s970 where k = 'odd')), 5, 'visa', 'TEST changed mind');
insert into s970 (k, j) select 'after', public.staff_money_report((now() at time zone 'America/Toronto')::date, (now() at time zone 'America/Toronto')::date);
reset role;
select pg_temp.check('GC n: a gift card payment''s refund must go back onto the card', (select ok from t970 where label = 'n'));
select pg_temp.check('GC o: a card''s own sale can only give back what isn''t spent', (select ok from t970 where label = 'o'));
select pg_temp.check('GC p: only gift card payments go back onto a card', (select ok from t970 where label = 'p'));
select pg_temp.check('GC q: balance follows refunds ($37.25 - $10.16 + $10.16 - $5 = $32.25)',
  (select private.gift_card_balance(id) = 32.25 from s970 where k = 'odd'));
select pg_temp.check('GC r: Reports: cards sold $187.25 in money in, $160.16 paid with cards is not money in, owed now $32.25',
  (select (a.j #>> '{gift_cards,sold}')::numeric - (b.j #>> '{gift_cards,sold}')::numeric = 187.25
      and (a.j #>> '{gift_cards,used}')::numeric - (b.j #>> '{gift_cards,used}')::numeric = 160.16
      and (a.j #>> '{gift_cards,owed_now}')::numeric = 32.25
      and (a.j #>> '{money_in,total}')::numeric - (b.j #>> '{money_in,total}')::numeric = 187.25 + 10 + 19.50 + 10.16
      and not (a.j -> 'money_in' -> 'by_method') ? 'gift_card'
      and (a.j #>> '{refunds,total}')::numeric - (b.j #>> '{refunds,total}')::numeric = 5
      and (a.j #>> '{refunds,to_gift_cards}')::numeric = 10.16
     from s970 a, s970 b where a.k = 'after' and b.k = 'before'));
select pg_temp.check('GC s: Payments lists card sales as "gift_card_sale" with the code and buyer',
  (select count(*) = 2 and bool_and(p ->> 'gift_card' ~ '^CZ-') and count(*) filter (where p ->> 'client' = 'TEST Grandma') = 2
     from s970 a, jsonb_array_elements(a.j -> 'payments') p where a.k = 'after' and p ->> 'what' = 'gift_card_sale'
      and p ->> 'gift_card' = (select j ->> 'code' from s970 where k = 'card')));

-- Safety
set role anon;
do $$ begin
  begin perform public.staff_sell_gift_card(10, null, null, null, '[{"amount": 10, "method": "cash"}]'); insert into t970 values ('t', false);
  exception when others then insert into t970 values ('t', true); end;
end $$;
reset role;
set request.jwt.claim.sub = '20000000-0000-0000-0000-00000000c11e';
set role authenticated;
insert into t970 select 'u', count(*) = 0 from public.gift_cards;
do $$ begin
  begin perform public.staff_gift_cards(null); insert into t970 values ('v', false);
  exception when others then insert into t970 values ('v', sqlerrm = 'not_allowed'); end;
  begin insert into public.gift_cards (code, amount) values ('CZ-HACKED', 1000); insert into t970 values ('w', false);
  exception when others then insert into t970 values ('w', true); end;
end $$;
reset role;
reset request.jwt.claim.sub;
select pg_temp.check('GC t: the public can''t sell a card', (select ok from t970 where label = 't'));
select pg_temp.check('GC u: a signed-in client can''t see cards', (select ok from t970 where label = 'u'));
select pg_temp.check('GC v: a signed-in client can''t look cards up', (select ok from t970 where label = 'v'));
select pg_temp.check('GC w: nobody can make a card around the checks', (select ok from t970 where label = 'w'));
do $$ begin
  begin insert into public.payments (client_id, amount, method) values ('10000000-0000-0000-0000-000000970a01', 5, 'gift_card'); insert into t970 values ('x', false);
  exception when check_violation then insert into t970 values ('x', true); end;
end $$;
select pg_temp.check('GC x: a gift card payment must name its card', (select ok from t970 where label = 'x'));
