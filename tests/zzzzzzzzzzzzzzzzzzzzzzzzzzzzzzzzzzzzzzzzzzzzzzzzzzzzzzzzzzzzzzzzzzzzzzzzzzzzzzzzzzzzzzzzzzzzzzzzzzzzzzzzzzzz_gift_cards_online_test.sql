-- Tests: gift cards online (SH-27 step 1, Dec 18). TEST data only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, phone, link_code) values
  ('10000000-0000-0000-0000-000000980a01', 'TEST Online Giver', '905-555-9801', 'GIVERS9801');
insert into public.etransfers (id, received_at, amount, sender, status) values
  ('TEST-ET-9801', now(), 75, 'TEST SENDER', 'check'), ('TEST-ET-9802', now(), 20, 'TEST OTHER', 'check');
create temp table s980 (k text, j jsonb);
create temp table t980 (label text, ok boolean);
grant all on s980, t980 to authenticated, anon;

select pg_temp.check('GCO a: the switch is off after the migration',
  (select value::text = 'false' from public.app_settings where key = 'gift_cards_online'));
set role anon;
insert into s980 select 'off_on', to_jsonb(public.site_gift_cards_on());
insert into s980 select 'off_ask', public.site_gift_card_request('{"amount": 75, "from": "TEST Giver", "phone": "905-555-9801"}');
do $$ begin
  begin perform 1 from public.gift_card_requests; insert into t980 values ('anon_table', false);
  exception when others then insert into t980 values ('anon_table', true); end;
  begin perform public.staff_gift_card_requests(); insert into t980 values ('anon_staff', false);
  exception when others then insert into t980 values ('anon_staff', true); end;
end $$;
reset role;
select pg_temp.check('GCO b: while off, the site says off and a request is refused',
  (select j = 'false'::jsonb from s980 where k = 'off_on') and (select j = '{"ok": false, "why": "off"}'::jsonb from s980 where k = 'off_ask')
  and (select count(*) = 0 from public.gift_card_requests));
select pg_temp.check('GCO c: visitors cannot read the requests table or the staff list',
  (select ok from t980 where label = 'anon_table') and (select ok from t980 where label = 'anon_staff'));

update public.app_settings set value = 'true' where key = 'gift_cards_online';
set role anon;
insert into s980 select 'bad_amt', public.site_gift_card_request('{"amount": 0.5, "from": "x", "phone": "9055559801"}');
insert into s980 select 'bad_big', public.site_gift_card_request('{"amount": 5000.01, "from": "x", "phone": "9055559801"}');
insert into s980 select 'bad_txt', public.site_gift_card_request('{"amount": "lots", "from": "x", "phone": "9055559801"}');
insert into s980 select 'bad_from', public.site_gift_card_request('{"amount": 50, "from": "  ", "phone": "9055559801"}');
insert into s980 select 'bad_phone', public.site_gift_card_request('{"amount": 50, "from": "x", "phone": "555-1234"}');
insert into s980 select 'bad_choice', public.site_gift_card_request('{"amount": 50, "from": "x", "phone": "9055559801", "pay": "card"}');
insert into s980 select 'ask', public.site_gift_card_request('{"amount": 75, "from": " TEST Giver ", "for": "TEST Friend", "note": "Happy birthday", "phone": "1 (905) 555-9801", "delivery": "printable", "pay": "etransfer", "code": "givers9801"}');
insert into s980 select 'ask2', public.site_gift_card_request('{"amount": 37.255, "from": "TEST Walker", "phone": "9055559802", "delivery": "physical", "pay": "salon"}');
insert into s980 select 'view_wait', public.site_gift_card((select j ->> 'token' from s980 where k = 'ask'));
insert into s980 select 'view_bad', public.site_gift_card('nope');
insert into s980 select 'view_miss', public.site_gift_card(repeat('0', 64));
reset role;
select pg_temp.check('GCO d: bad amounts, a blank name, a bad phone and a bad choice are refused with a reason',
  (select j ->> 'why' = 'amount' from s980 where k = 'bad_amt') and (select j ->> 'why' = 'amount' from s980 where k = 'bad_big')
  and (select j ->> 'why' = 'amount' from s980 where k = 'bad_txt') and (select j ->> 'why' = 'from' from s980 where k = 'bad_from')
  and (select j ->> 'why' = 'phone' from s980 where k = 'bad_phone') and (select j ->> 'why' = 'choice' from s980 where k = 'bad_choice'));
select pg_temp.check('GCO e: a request gets a long private link and a GIFT- reference, tidied names and phone, and the client when asked from their link',
  (select (j ->> 'ok')::boolean and j ->> 'token' ~ '^[0-9a-f]{64}$' and j ->> 'ref' ~ '^GIFT-[A-HJKMNP-Z2-9]{4}$' from s980 where k = 'ask')
  and (select from_name = 'TEST Giver' and for_name = 'TEST Friend' and phone = '9055559801' and status = 'waiting' and gift_card_id is null
              and client_id = '10000000-0000-0000-0000-000000980a01'
         from public.gift_card_requests where token = (select j ->> 'token' from s980 where k = 'ask')));
select pg_temp.check('GCO f: any amount to the cent; physical card and pay at the salon are kept',
  (select amount = 37.26 and delivery = 'physical' and pay_how = 'salon' and client_id is null
     from public.gift_card_requests where token = (select j ->> 'token' from s980 where k = 'ask2')));
select pg_temp.check('GCO g: a request is not a card: no gift card, no payment, nothing owed',
  (select count(*) = 0 from public.gift_cards where buyer_name like 'TEST Giver%' or for_name = 'TEST Friend')
  and (select count(*) = 0 from public.payments where note like 'Online request%'));
select pg_temp.check('GCO h: the private link shows waiting with no code; a wrong link shows nothing',
  (select j ->> 'status' = 'waiting' and not (j ? 'code') and not (j ? 'balance') and (j ->> 'amount')::numeric = 75 and not (j ? 'phone') from s980 where k = 'view_wait')
  and (select j = '{"ok": false}'::jsonb from s980 where k = 'view_bad') and (select j = '{"ok": false}'::jsonb from s980 where k = 'view_miss'));

-- Staff
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';   -- Shauntra
set role authenticated;
insert into s980 select 'list', public.staff_gift_card_requests();
insert into s980 select 'rep_before', public.staff_money_report((now() at time zone 'America/Toronto')::date, (now() at time zone 'America/Toronto')::date);
do $$ declare rid uuid := (select id from public.gift_card_requests where from_name = 'TEST Giver');
              rid2 uuid := (select id from public.gift_card_requests where from_name = 'TEST Walker'); begin
  begin perform public.staff_gift_card_request_confirm(rid, 'etransfer', 'TEST-ET-9802'); insert into t980 values ('wrong_et', false);
  exception when others then insert into t980 values ('wrong_et', sqlerrm = 'etransfer_amount'); end;
  begin perform public.staff_gift_card_request_confirm(rid, 'debit', 'TEST-ET-9801'); insert into t980 values ('et_method', false);
  exception when others then insert into t980 values ('et_method', sqlerrm = 'bad_method'); end;
  begin perform public.staff_gift_card_request_confirm(rid, 'gift_card'); insert into t980 values ('bad_method', false);
  exception when others then insert into t980 values ('bad_method', sqlerrm = 'bad_method'); end;
  insert into s980 select 'confirm', public.staff_gift_card_request_confirm(rid, 'etransfer', 'TEST-ET-9801');
  begin perform public.staff_gift_card_request_confirm(rid, 'etransfer'); insert into t980 values ('twice', false);
  exception when others then insert into t980 values ('twice', sqlerrm = 'already_answered'); end;
  begin perform public.staff_gift_card_request_cancel(rid); insert into t980 values ('cancel_paid', false);
  exception when others then insert into t980 values ('cancel_paid', sqlerrm = 'already_answered'); end;
  perform public.staff_gift_card_request_cancel(rid2, ' never came in ');
  begin perform public.staff_gift_card_request_confirm(rid2, 'cash'); insert into t980 values ('confirm_cancelled', false);
  exception when others then insert into t980 values ('confirm_cancelled', sqlerrm = 'already_answered'); end;
end $$;
insert into s980 select 'list_after', public.staff_gift_card_requests();
insert into s980 select 'rep_after', public.staff_money_report((now() at time zone 'America/Toronto')::date, (now() at time zone 'America/Toronto')::date);
reset role;
select pg_temp.check('GCO i: staff see both requests waiting, with the same-amount e-Transfer as a hint',
  (select jsonb_array_length(j -> 'waiting') = 2 and (j ->> 'on')::boolean from s980 where k = 'list')
  and (select x -> 'etransfers' -> 0 ->> 'id' = 'TEST-ET-9801' and jsonb_array_length(x -> 'etransfers') = 1
         from s980, jsonb_array_elements(j -> 'waiting') x where k = 'list' and x ->> 'from' = 'TEST Giver'));
select pg_temp.check('GCO j: a wrong-amount e-Transfer, a mismatched method and a bad method are refused; nothing half done',
  (select ok from t980 where label = 'wrong_et') and (select ok from t980 where label = 'et_method') and (select ok from t980 where label = 'bad_method'));
select pg_temp.check('GCO k: confirming makes one real card for the amount, bought by the client, with one e-Transfer payment and no HST',
  (select g.code = (select j ->> 'code' from s980 where k = 'confirm') and g.amount = 75 and g.for_name = 'TEST Friend'
          and g.client_id = '10000000-0000-0000-0000-000000980a01' and g.sold_by = '00000000-0000-0000-0000-00000000000a' and r.status = 'paid'
          and r.decided_by = '00000000-0000-0000-0000-00000000000a'
     from public.gift_card_requests r join public.gift_cards g on g.id = r.gift_card_id where r.from_name = 'TEST Giver')
  and (select count(*) = 1 and sum(amount) = 75 and sum(services + products + fees + hst + tip) = 0 and min(method) = 'etransfer'
         from public.payments where note like 'Online request GIFT-%'));
select pg_temp.check('GCO l: the ticked e-Transfer leaves the to-check list, marked with the card; the other is untouched',
  (select status = 'ignored' and note like 'Gift card CZ-%' from public.etransfers where id = 'TEST-ET-9801')
  and (select status = 'check' from public.etransfers where id = 'TEST-ET-9802'));
select pg_temp.check('GCO m: a request cannot be confirmed or cancelled twice; a cancelled one makes no card and keeps the reason',
  (select ok from t980 where label = 'twice') and (select ok from t980 where label = 'cancel_paid') and (select ok from t980 where label = 'confirm_cancelled')
  and (select status = 'cancelled' and gift_card_id is null and decided_note = 'never came in' from public.gift_card_requests where from_name = 'TEST Walker'));
select pg_temp.check('GCO n: Reports count it as a gift card sold (money in, not a sale): +$75, one more card',
  (select (a.j -> 'gift_cards' ->> 'sold')::numeric - (b.j -> 'gift_cards' ->> 'sold')::numeric = 75
          and (a.j -> 'gift_cards' ->> 'sold_count')::int - (b.j -> 'gift_cards' ->> 'sold_count')::int = 1
     from s980 a, s980 b where a.k = 'rep_after' and b.k = 'rep_before'));
select pg_temp.check('GCO o: the staff list moves them to done, newest first, with the code',
  (select jsonb_array_length(j -> 'waiting') = 0 and jsonb_array_length(j -> 'done') = 2 from s980 where k = 'list_after')
  and (select bool_or(x ->> 'code' ~ '^CZ-' and x ->> 'status' = 'paid') from s980, jsonb_array_elements(j -> 'done') x where k = 'list_after'));

set role anon;
insert into s980 select 'view_paid', public.site_gift_card((select j ->> 'token' from s980 where k = 'ask'));
insert into s980 select 'view_cancelled', public.site_gift_card((select j ->> 'token' from s980 where k = 'ask2'));
reset role;
select pg_temp.check('GCO p: once paid, the private link shows the code and the full balance; a cancelled one shows no code',
  (select j ->> 'status' = 'paid' and j ->> 'code' = (select j ->> 'code' from s980 where k = 'confirm') and (j ->> 'balance')::numeric = 75 from s980 where k = 'view_paid')
  and (select j ->> 'status' = 'cancelled' and not (j ? 'code') from s980 where k = 'view_cancelled'));

-- Floods: 5 open requests per phone.
set role anon;
insert into s980 select 'flood' || n, public.site_gift_card_request('{"amount": 10, "from": "TEST Flood", "phone": "9055559803"}') from generate_series(1, 6) n;
reset role;
select pg_temp.check('GCO q: a sixth open request from one phone is refused',
  (select count(*) filter (where (j ->> 'ok')::boolean) = 5 and count(*) filter (where j ->> 'why' = 'busy') = 1 from s980 where k like 'flood%'));

-- A reviewer (look-only) is not staff.
update public.app_settings set value = 'false' where key = 'gift_cards_online';
set role anon;
insert into s980 select 'view_paid_off', public.site_gift_card((select j ->> 'token' from s980 where k = 'ask'));
reset role;
select pg_temp.check('GCO r: switching it off again keeps links already given out working',
  (select j ->> 'status' = 'paid' and j ? 'code' from s980 where k = 'view_paid_off'));
delete from public.gift_card_requests where from_name = 'TEST Flood';
