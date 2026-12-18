-- Gift cards (SH-19 part 3) + tip override (Dec 18). Ellice's answers, Dec 18:
--   * Gift cards: any amount, no expiry and no fees, not cashable, physical card and printable, both.
--     HST: charged when a card is used to pay, not when it's sold (CRA GST/HST policy P-202; her "proceed", Dec 18).
--     Selling a card is money in but not a sale; what's left on cards is owed to clients until used.
--   * Tips: "sometimes people want to tip big": a tip bigger than what was paid over the total asks for a
--     confirmation, and staff can always override ("tip_ok": true).
-- What changes:
--   1. `gift_cards` (code like CZ-7K4M2Q, amount, buyer, "for", who sold it). Balance is always worked out,
--      never typed: amount - used + refunds back onto the card - money given back for the card.
--   2. Payments: `gift_card_sold_id` (selling a card) and `gift_card_used_id` (paying with one, method 'gift_card').
--      Paying with a card checks the balance first (locked, so two tills can't spend it twice).
--   3. staff_sell_gift_card(), staff_gift_cards() (list / look up with balances). Cash out and Sell a product
--      take "gift_card": "<code>" on a gift card payment.
--   4. Refunds: a gift card payment's refund goes back onto the card; a card's own sale can only give back
--      what isn't spent.
--   5. staff_money_report: gift cards sold (money in, not sales, no HST), paid with gift cards (sales, not
--      new money), owed on cards now; refunds back onto cards aren't money out.
-- Adds only; nothing existing is rewritten. Safe to run twice.

-- 1. Cards
create table if not exists public.gift_cards (
  id         uuid primary key default gen_random_uuid(),
  code       text not null unique check (code ~ '^CZ-[A-Z0-9]{6}$'),
  amount     numeric(8, 2) not null check (amount > 0 and amount <= 5000),
  client_id  uuid references public.clients (id) on delete restrict,   -- who bought it, if a client
  buyer_name text check (buyer_name is null or length(buyer_name) <= 80),
  for_name   text check (for_name is null or length(for_name) <= 80),
  note       text check (note is null or length(note) <= 300),
  sold_by    uuid references public.staff (id) on delete set null,
  sold_at    timestamptz not null default now()
);
create index if not exists gift_cards_client_id_idx on public.gift_cards (client_id);
alter table public.gift_cards enable row level security;
revoke all on table public.gift_cards from anon;
drop policy if exists "staff: read" on public.gift_cards;
create policy "staff: read" on public.gift_cards for select to authenticated using ((select private.is_staff()));
drop trigger if exists gift_cards_redirect_client on public.gift_cards;
create trigger gift_cards_redirect_client before insert on public.gift_cards
  for each row execute function private.redirect_client();

-- 2. Payments and refunds
alter table public.payments add column if not exists gift_card_sold_id uuid references public.gift_cards (id) on delete restrict;
alter table public.payments add column if not exists gift_card_used_id uuid references public.gift_cards (id) on delete restrict;
create index if not exists payments_gift_card_used_idx on public.payments (gift_card_used_id);
create index if not exists payments_gift_card_sold_idx on public.payments (gift_card_sold_id);
alter table public.payments drop constraint if exists payments_method_check;
alter table public.payments add constraint payments_method_check
  check (method in ('cash', 'debit', 'visa', 'mastercard', 'credit', 'etransfer', 'other', 'gift_card'));
alter table public.payments drop constraint if exists payments_gift_card_method;
alter table public.payments add constraint payments_gift_card_method check ((method = 'gift_card') = (gift_card_used_id is not null));
alter table public.payments drop constraint if exists payments_has_client;
alter table public.payments add constraint payments_has_client
  check (client_id is not null or sale_id is not null or gift_card_sold_id is not null);
alter table public.refunds drop constraint if exists refunds_method_check;
alter table public.refunds add constraint refunds_method_check
  check (method in ('cash', 'debit', 'visa', 'mastercard', 'etransfer', 'gift_card'));

-- What's left on a card, right now.
create or replace function private.gift_card_balance(p_card uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select g.amount
       - coalesce((select sum(p.amount) from public.payments p where p.gift_card_used_id = g.id), 0)
       + coalesce((select sum(r.amount) from public.refunds r join public.payments p on p.id = r.payment_id
                    where p.gift_card_used_id = g.id and r.method = 'gift_card'), 0)
       - coalesce((select sum(r.amount) from public.refunds r join public.payments p on p.id = r.payment_id
                    where p.gift_card_sold_id = g.id), 0)
    from public.gift_cards g where g.id = p_card;
$$;
revoke all on function private.gift_card_balance(uuid) from public, anon, authenticated;

-- A code typed at the till (any case, spaces or dashes) → the card.
create or replace function private.gift_card_id(p_code text)
returns uuid language plpgsql stable security definer set search_path = '' as $$
declare c text := upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g')); gid uuid;
begin
  if c like 'CZ%' then c := substr(c, 3); end if;
  select id into gid from public.gift_cards where code = 'CZ-' || c;
  if gid is null then raise exception 'no_such_gift_card' using hint = 'No gift card has that code. Check the card.'; end if;
  return gid;
end;
$$;
revoke all on function private.gift_card_id(text) from public, anon, authenticated;

-- Paying with a card: lock the card, then check what's left.
create or replace function private.gift_card_spend()
returns trigger language plpgsql security definer set search_path = '' as $$
declare bal numeric;
begin
  if new.method <> 'gift_card' then return new; end if;
  perform 1 from public.gift_cards where id = new.gift_card_used_id for update;
  bal := private.gift_card_balance(new.gift_card_used_id);
  if new.amount > bal + 0.004 then
    raise exception 'gift_card_short' using hint = 'This gift card has $' || to_char(bal, 'FM9999990.00') || ' left.';
  end if;
  return new;
end;
$$;
revoke all on function private.gift_card_spend() from public;
drop trigger if exists payments_gift_card_spend on public.payments;
create trigger payments_gift_card_spend before insert on public.payments
  for each row execute function private.gift_card_spend();

-- 3. Sell a card. p_payments: [{"amount": 100, "method": "debit"}] adding up to the card's amount exactly.
create or replace function public.staff_sell_gift_card(p_amount numeric, p_client uuid, p_buyer text, p_for text,
                                                       p_payments jsonb, p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare amt numeric := round(p_amount, 2); paid numeric; gid uuid; v_code text; pay jsonb; m text; a numeric; tries int := 0;
        letters constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';   -- no 0/O, 1/I/L: easy to read off a card
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if amt is null or amt <= 0 or amt > 5000 then raise exception 'bad_amount' using hint = 'Between $1 and $5,000.'; end if;
  if p_client is not null and not exists (select 1 from public.clients where id = p_client) then raise exception 'no_such_client'; end if;
  if jsonb_typeof(p_payments) <> 'array' or jsonb_array_length(p_payments) = 0 then
    raise exception 'no_payment' using hint = 'Record how they paid.';
  end if;
  select coalesce(sum((x ->> 'amount')::numeric), 0) into paid from jsonb_array_elements(p_payments) x;
  if abs(paid - amt) > 0.004 then
    raise exception 'gift_card_paid' using hint = 'The payment must equal the card: $' || to_char(amt, 'FM9999990.00') || '. No HST on a gift card.';
  end if;
  loop
    tries := tries + 1;
    v_code := 'CZ-' || (select string_agg(substr(letters, 1 + floor(random() * length(letters))::int, 1), '') from generate_series(1, 6));
    exit when not exists (select 1 from public.gift_cards g where g.code = v_code);
    if tries > 20 then raise exception 'code_trouble'; end if;
  end loop;
  insert into public.gift_cards (code, amount, client_id, buyer_name, for_name, note, sold_by)
  values (v_code, amt, p_client, case when p_client is null then nullif(btrim(left(p_buyer, 80)), '') end,
          nullif(btrim(left(p_for, 80)), ''), nullif(btrim(left(p_note, 300)), ''),
          (select id from public.staff where id = (select auth.uid())))
  returning id into gid;
  for pay in select * from jsonb_array_elements(p_payments) loop
    a := round((pay ->> 'amount')::numeric, 2); m := pay ->> 'method';
    if a is null or a <= 0 then raise exception 'bad_amount' using hint = 'Each payment must be more than $0.'; end if;
    if m is null or m not in ('cash', 'debit', 'visa', 'mastercard', 'etransfer') then
      raise exception 'bad_method' using hint = 'Debit, Visa, Mastercard, cash or e-Transfer.';
    end if;
    insert into public.payments (client_id, gift_card_sold_id, amount, method, taken_by, note, services, products, fees, hst, tip, tip_entered)
    values (p_client, gid, a, m, (select auth.uid()), nullif(btrim(pay ->> 'note'), ''), 0, 0, 0, 0, 0, false);
  end loop;
  return jsonb_build_object('id', gid, 'code', v_code, 'amount', amt);
end;
$$;
revoke all on function public.staff_sell_gift_card(numeric, uuid, text, text, jsonb, text) from public, anon;
grant execute on function public.staff_sell_gift_card(numeric, uuid, text, text, jsonb, text) to authenticated;

-- Every card with its balance and history (newest first). p_q: part of a code or a name.
create or replace function public.staff_gift_cards(p_q text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare q text := nullif(btrim(coalesce(p_q, '')), '');
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(x order by x ->> 'sold_at' desc) from (
    select jsonb_build_object('id', g.id, 'code', g.code, 'amount', g.amount, 'balance', private.gift_card_balance(g.id),
             'sold_at', g.sold_at, 'for', g.for_name, 'note', g.note,
             'buyer', coalesce(nullif(btrim(coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, '')), ''), g.buyer_name),
             'sold_by', (select display_name from public.staff where id = g.sold_by),
             'uses', coalesce((select jsonb_agg(jsonb_build_object('at', p.taken_at, 'amount', p.amount,
                        'refunded', (select coalesce(sum(r.amount), 0) from public.refunds r where r.payment_id = p.id and r.method = 'gift_card'),
                        'what', case when p.sale_id is not null then 'Product sale' else 'Visit' end) order by p.taken_at)
                        from public.payments p where p.gift_card_used_id = g.id), '[]'::jsonb)) as x
      from public.gift_cards g left join public.clients c on c.id = g.client_id
     where q is null or g.code ilike '%' || replace(upper(q), 'CZ-', '') || '%' or g.for_name ilike '%' || q || '%'
        or g.buyer_name ilike '%' || q || '%' or (c.first_name || ' ' || coalesce(c.last_name, '')) ilike '%' || q || '%'
     limit 500) y(x)), '[]'::jsonb);
end;
$$;
revoke all on function public.staff_gift_cards(text) from public, anon;
grant execute on function public.staff_gift_cards(text) to authenticated;

-- Cash out: a gift card payment carries "gift_card": "<code>" (same as before otherwise).
create or replace function public.close_appointment(p_appointment uuid, p_payments jsonb)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  a public.appointments;
  pay jsonb;
  paid numeric := 0;
begin
  if not private.is_staff() then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if jsonb_typeof(p_payments) <> 'array' then
    raise exception 'payments_must_be_a_list';
  end if;

  update public.appointments
     set status = 'done'
   where id = p_appointment and status in ('booked', 'done')
   returning * into a;
  if a.id is null then
    raise exception 'not_closable' using hint = 'Only booked appointments can be closed.';
  end if;

  for pay in select * from jsonb_array_elements(p_payments) loop
    insert into public.payments (appointment_id, client_id, amount, method, taken_by, note, gift_card_used_id)
    values (a.id, a.client_id, (pay ->> 'amount')::numeric, pay ->> 'method',
            (select auth.uid()), pay ->> 'note',
            case when pay ->> 'method' = 'gift_card' then private.gift_card_id(pay ->> 'gift_card') end);
    paid := paid + (pay ->> 'amount')::numeric;
  end loop;
  return paid;
end;
$$;
revoke all on function public.close_appointment(uuid, jsonb) from public, anon;
grant execute on function public.close_appointment(uuid, jsonb) to authenticated;

-- Sell a product: pay with a gift card too; a big tip asks first and staff can override (same as before otherwise).
create or replace function public.staff_sell(p_client uuid, p_walk_in text, p_items jsonb, p_payments jsonb, p_note text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare sid uuid; it jsonb; svc public.services; q int; pr numeric; reason text;
        prod numeric := 0; hst numeric; bill numeric; paid numeric := 0; typed numeric; v_tip numeric; is_typed boolean;
        n int; i int := 0; pay jsonb; share numeric; left_prod numeric; left_hst numeric; left_tip numeric; amt numeric; m text;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if p_client is not null and not exists (select 1 from public.clients where id = p_client) then
    raise exception 'no_such_client';
  end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'no_items' using hint = 'Add at least one product.';
  end if;
  if jsonb_typeof(p_payments) <> 'array' or jsonb_array_length(p_payments) = 0 then
    raise exception 'no_payment' using hint = 'Record how they paid.';
  end if;

  insert into public.sales (client_id, walk_in_name, sold_by, note)
  values (p_client, case when p_client is null then nullif(btrim(left(p_walk_in, 80)), '') end,
          (select id from public.staff where id = (select auth.uid())), nullif(btrim(left(p_note, 300)), ''))
  returning id into sid;

  for it in select * from jsonb_array_elements(p_items) loop
    select * into svc from public.services where id = nullif(it ->> 'service_id', '')::uuid and category = 'retail';
    if svc.id is null then raise exception 'not_a_product' using hint = 'Pick a take-home product.'; end if;
    q := coalesce(nullif(it ->> 'qty', '')::int, 1);
    if q < 1 or q > 20 then raise exception 'bad_quantity' using hint = 'Between 1 and 20.'; end if;
    pr := round(coalesce(nullif(it ->> 'price', '')::numeric, svc.base_price), 2);
    if pr < 0 then raise exception 'bad_price'; end if;
    reason := nullif(btrim(it ->> 'reason'), '');
    if pr <> svc.base_price and reason is null then
      raise exception 'price_reason_needed' using hint = 'Say why the price is different from the menu.';
    end if;
    insert into public.sale_items (sale_id, service_id, description, qty, price, menu_price, price_reason)
    values (sid, svc.id, svc.name, q, pr, svc.base_price, reason);
    prod := prod + pr * q;
  end loop;

  hst := round(prod * 0.13, 2);
  bill := prod + hst;
  select count(*), coalesce(sum((x ->> 'amount')::numeric), 0) into n, paid from jsonb_array_elements(p_payments) x;
  if paid < bill - 0.004 then
    raise exception 'short' using hint = 'A product sale is paid in full: the total is $' || to_char(bill, 'FM9999990.00') || '.';
  end if;
  select sum(nullif(x ->> 'tip', '')::numeric) into typed from jsonb_array_elements(p_payments) x
   where x ? 'tip' and jsonb_typeof(x -> 'tip') = 'number';
  -- Staff can override (Ellice, Dec 18): "tip_ok": true on a payment saves the tip as typed.
  if typed is not null and round(typed, 2) > paid - bill + 0.004
     and not exists (select 1 from jsonb_array_elements(p_payments) x where (x ->> 'tip_ok') = 'true') then
    raise exception 'tip_too_big' using hint = 'The tip is more than what was paid over the total ($'
      || to_char(bill, 'FM9999990.00') || '). Check the amount paid.';
  end if;
  if typed is not null then v_tip := greatest(round(typed, 2), 0); is_typed := true;
  else v_tip := greatest(round(paid - bill, 2), 0); is_typed := false; end if;

  left_prod := prod; left_hst := hst; left_tip := v_tip;
  for pay in select * from jsonb_array_elements(p_payments) loop
    i := i + 1;
    amt := round((pay ->> 'amount')::numeric, 2);
    m := pay ->> 'method';
    if amt is null or amt <= 0 then raise exception 'bad_amount' using hint = 'Each payment must be more than $0.'; end if;
    if m is null or m not in ('cash', 'debit', 'visa', 'mastercard', 'etransfer', 'gift_card') then
      raise exception 'bad_method' using hint = 'Debit, Visa, Mastercard, cash, e-Transfer or gift card.';
    end if;
    share := case when paid > 0 then amt / paid else 1.0 / n end;
    insert into public.payments (client_id, sale_id, amount, method, taken_by, note, services, products, fees, hst, tip, tip_entered, gift_card_used_id)
    values (p_client, sid, amt, m, (select auth.uid()), nullif(btrim(pay ->> 'note'), ''), 0,
            case when i < n then round(prod * share, 2) else left_prod end, 0,
            case when i < n then round(hst * share, 2) else left_hst end,
            case when i < n then round(v_tip * share, 2) else left_tip end, is_typed,
            case when m = 'gift_card' then private.gift_card_id(pay ->> 'gift_card') end);
    left_prod := left_prod - round(prod * share, 2); left_hst := left_hst - round(hst * share, 2); left_tip := left_tip - round(v_tip * share, 2);
  end loop;
  return sid;
end;
$$;
revoke all on function public.staff_sell(uuid, text, jsonb, jsonb, text) from public, anon;
grant execute on function public.staff_sell(uuid, text, jsonb, jsonb, text) to authenticated;

-- 4. Refunds and gift cards (same as before otherwise).
create or replace function public.staff_refund(p_payment uuid, p_amount numeric, p_method text, p_reason text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare p public.payments; done numeric; amt numeric; share numeric; rid uuid;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into p from public.payments where id = p_payment for update;
  if p.id is null then raise exception 'no_such_payment'; end if;
  amt := round(p_amount, 2);
  if amt is null or amt <= 0 then raise exception 'bad_amount' using hint = 'The refund must be more than $0.'; end if;
  select coalesce(sum(amount), 0) into done from public.refunds where payment_id = p.id;
  if amt > p.amount - done + 0.004 then
    raise exception 'too_much' using hint = 'Only $' || to_char(p.amount - done, 'FM9999990.00') || ' of this payment is left to refund.';
  end if;
  if p_method is null or p_method not in ('cash', 'debit', 'visa', 'mastercard', 'etransfer', 'gift_card') then
    raise exception 'bad_method' using hint = 'Debit, Visa, Mastercard, cash, e-Transfer, or back to the gift card.';
  end if;
  -- Paid with a gift card: the refund goes back onto that card. Back to a card only for gift card payments.
  if (p.method = 'gift_card') <> (p_method = 'gift_card') then
    raise exception 'gift_card_refund' using hint = case when p.method = 'gift_card'
      then 'This was paid with a gift card: the refund goes back onto the card.' else 'Only a gift card payment can go back onto a gift card.' end;
  end if;
  -- Selling a gift card: only the part not spent yet can be given back.
  if p.gift_card_sold_id is not null and amt > private.gift_card_balance(p.gift_card_sold_id) + 0.004 then
    raise exception 'gift_card_spent' using hint = 'Only $' || to_char(private.gift_card_balance(p.gift_card_sold_id), 'FM9999990.00')
      || ' is left on this gift card to give back.';
  end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'reason_needed' using hint = 'Say why, in a few words.'; end if;
  share := amt / p.amount;
  if abs(amt - (p.amount - done)) < 0.005 then
    -- This refund empties the payment: take exactly what's left of each part, so the refunds add up to the payment to the cent.
    insert into public.refunds (payment_id, amount, method, reason, services, products, fees, hst, tip, refunded_by)
    select p.id, amt, p_method, left(btrim(p_reason), 300),
           coalesce(p.services, 0) - coalesce(sum(r.services), 0), coalesce(p.products, 0) - coalesce(sum(r.products), 0),
           coalesce(p.fees, 0) - coalesce(sum(r.fees), 0), coalesce(p.hst, 0) - coalesce(sum(r.hst), 0),
           coalesce(p.tip, 0) - coalesce(sum(r.tip), 0), (select id from public.staff where id = (select auth.uid()))
      from public.refunds r where r.payment_id = p.id
    returning id into rid;
  else
    insert into public.refunds (payment_id, amount, method, reason, services, products, fees, hst, tip, refunded_by)
    values (p.id, amt, p_method, left(btrim(p_reason), 300),
            round(coalesce(p.services, 0) * share, 2), round(coalesce(p.products, 0) * share, 2), round(coalesce(p.fees, 0) * share, 2),
            round(coalesce(p.hst, 0) * share, 2), round(coalesce(p.tip, 0) * share, 2),
            (select id from public.staff where id = (select auth.uid())))
    returning id into rid;
  end if;
  return rid;
end;
$$;
revoke all on function public.staff_refund(uuid, numeric, text, text) from public, anon;
grant execute on function public.staff_refund(uuid, numeric, text, text) to authenticated;

-- 5. The report, now with gift cards (same as 20261218011000_sales_refunds_fixes otherwise).
create or replace function public.staff_money_report(p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare res jsonb; today date := (now() at time zone 'America/Toronto')::date;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if p_from is null or p_to is null or p_to < p_from then raise exception 'bad_dates'; end if;
  if p_to - p_from > 1100 then raise exception 'range_too_long'; end if;

  with pay as (
    select p.*, (p.taken_at at time zone 'America/Toronto')::date as d
      from public.payments p
     where (p.taken_at at time zone 'America/Toronto')::date between p_from and p_to
  ), fee_paid as (
    select b.id, b.client_id, b.kind, b.amount, b.paid_method as method, b.resolved_at,
           (b.resolved_at at time zone 'America/Toronto')::date as d
      from public.balances b
     where b.status = 'paid' and (b.resolved_at at time zone 'America/Toronto')::date between p_from and p_to
  ), gw as (  -- goodwill visits held in the range (by visit date)
    select g.appointment_id, g.reason, g.full_value, g.charged,
           (a.starts_at at time zone 'America/Toronto')::date as day,
           extract(epoch from case when a.arrived_at is not null and a.ready_at > a.arrived_at
                                   then a.ready_at - a.arrived_at else a.ends_at - a.starts_at end) / 60.0 as minutes
      from public.goodwill g join public.appointments a on a.id = g.appointment_id
     where a.status = 'done' and (a.starts_at at time zone 'America/Toronto')::date between p_from and p_to
  ), refund_in as (  -- refunds count on the day they were given (Toronto)
    select r.*, (r.refunded_at at time zone 'America/Toronto')::date as d
      from public.refunds r
     where (r.refunded_at at time zone 'America/Toronto')::date between p_from and p_to
  ), money_in as (  -- money that came in: paying with a gift card isn't new money (the card sale was)
    select method, amount, d from pay where method <> 'gift_card'
    union all select method, amount, d from fee_paid
  ), by_groomer as (
    select staff_id, sum(services) as services, sum(tips) as tips, count(distinct appointment_id) as visits
      from (select g.staff_id, coalesce(p.services, 0) * g.share as services, coalesce(p.tip, 0) * g.share as tips, p.appointment_id
              from pay p cross join lateral private.groomer_shares(p.appointment_id) g
             where p.appointment_id is not null
            union all  -- a tip on a product sale goes to whoever rang it up (Ellice, Dec 18)
            select s.sold_by, 0, coalesce(p.tip, 0), null
              from pay p join public.sales s on s.id = p.sale_id
             where s.sold_by is not null
            union all  -- refunds take back their share of services and tips, on the day given
            select g.staff_id, -r.services * g.share, -r.tip * g.share, null
              from refund_in r join public.payments p on p.id = r.payment_id
              cross join lateral private.groomer_shares(p.appointment_id) g
             where p.appointment_id is not null
            union all
            select s.sold_by, 0, -r.tip, null
              from refund_in r join public.payments p on p.id = r.payment_id join public.sales s on s.id = p.sale_id
             where s.sold_by is not null) x
     group by staff_id
  ), visit_paid as (  -- how much of each visit's payments fall in the range (for service types)
    select p.appointment_id, sum(p.amount) / nullif((select sum(x.amount) from public.payments x where x.appointment_id = p.appointment_id), 0) as part
      from pay p where p.appointment_id is not null group by p.appointment_id
  ), by_kind as (
    select coalesce(s.category, 'other') as kind,
           sum(coalesce(i.final_price, i.quoted_price, 0) * coalesce(v.part, 1)
               * case when s.category = 'retail' then 1 else coalesce(gf.factor, 1) end) as total
      from visit_paid v join public.appointment_items i on i.appointment_id = v.appointment_id
      left join public.services s on s.id = i.service_id
      left join lateral (select case when g.full_value > 0 then g.charged / g.full_value else 0 end as factor
                           from public.goodwill g where g.appointment_id = v.appointment_id) gf on true
     group by 1
    union all  -- products sold without a visit
    select 'retail', coalesce(sum(si.price * si.qty), 0)
      from public.sale_items si where si.sale_id in (select sale_id from pay where sale_id is not null)
  ), visit_bill as (
    select p.appointment_id, sum(p.amount) as paid,
           round((coalesce(private.goodwill_charged(p.appointment_id),
                           private.appointment_total(p.appointment_id) - private.visit_products(p.appointment_id))
                  + private.visit_products(p.appointment_id)) * 1.13, 2)
             + coalesce((select sum(b.amount) from public.balances b where b.applied_to = p.appointment_id and b.status = 'applied'), 0) as bill
      from pay p where p.appointment_id is not null group by p.appointment_id
  ), lines as (  -- every payment, for the list and the downloads
    select p.taken_at as at, p.appointment_id, p.client_id, p.method, p.amount, p.services, p.products, p.fees, p.hst, p.tip,
           p.tip_entered, case when p.sale_id is not null then 'product_sale' when p.gift_card_sold_id is not null then 'gift_card_sale' else 'visit' end as what,
           case when p.sale_id is not null
                then (select st.display_name from public.sales s join public.staff st on st.id = s.sold_by where s.id = p.sale_id)
                when p.gift_card_sold_id is not null
                then (select st.display_name from public.gift_cards g join public.staff st on st.id = g.sold_by where g.id = p.gift_card_sold_id)
                else (select string_agg(st.display_name, ' & ' order by case st.display_name when 'Shauntra' then 0 else 1 end)
                        from public.appointment_staff x join public.staff st on st.id = x.staff_id where x.appointment_id = p.appointment_id) end as groomer,
           (select a.starts_at from public.appointments a where a.id = p.appointment_id) as visit_at,
           p.sale_id, coalesce((select nullif(btrim(s.walk_in_name), '') from public.sales s where s.id = p.sale_id),
                               (select nullif(btrim(g.buyer_name), '') from public.gift_cards g where g.id = p.gift_card_sold_id)) as walk_in,
           p.id as payment_id, null::uuid as refund_id, null::text as reason,
           (select coalesce(sum(r.amount), 0) from public.refunds r where r.payment_id = p.id) as refunded,
           (select g.code from public.gift_cards g where g.id = coalesce(p.gift_card_sold_id, p.gift_card_used_id)) as gift_card
      from pay p
    union all
    select f.resolved_at, null, f.client_id, f.method, f.amount, 0, 0, f.amount, round(f.amount * 13 / 113.0, 2), 0, false,
           'fee:' || f.kind, null, null, null, null, null, null, null, 0, null
      from fee_paid f
    union all  -- refunds: negative amounts, on the day given
    select r.refunded_at, p.appointment_id, p.client_id, r.method, -r.amount, -r.services, -r.products, -r.fees, -r.hst, -r.tip,
           false, 'refund', (select st.display_name from public.staff st where st.id = r.refunded_by),
           (select a.starts_at from public.appointments a where a.id = p.appointment_id),
           p.sale_id, (select nullif(btrim(s.walk_in_name), '') from public.sales s where s.id = p.sale_id),
           p.id, r.id, r.reason, 0,
           (select g.code from public.gift_cards g where g.id = coalesce(p.gift_card_sold_id, p.gift_card_used_id))
      from refund_in r join public.payments p on p.id = r.payment_id
  )
  select jsonb_build_object(
    'from', p_from, 'to', p_to,
    'money_in', jsonb_build_object(
      'total', (select coalesce(sum(amount), 0) from money_in),
      'count', (select count(*) from money_in),
      'by_method', (select coalesce(jsonb_object_agg(m, jsonb_build_object('total', t, 'count', c)), '{}'::jsonb)
                      from (select method as m, sum(amount) as t, count(*) as c from money_in group by method) x),
      'after_refunds', (select coalesce(sum(amount), 0) from money_in)
                       - (select coalesce(sum(amount), 0) from refund_in where method <> 'gift_card')),
    'gift_cards', jsonb_build_object(
      'sold', (select coalesce(sum(amount), 0) from pay where gift_card_sold_id is not null),
      'sold_count', (select count(distinct gift_card_sold_id) from pay where gift_card_sold_id is not null),
      'used', (select coalesce(sum(amount), 0) from pay where method = 'gift_card'),
      'refunded_to_cards', (select coalesce(sum(amount), 0) from refund_in where method = 'gift_card'),
      'owed_now', (select coalesce(sum(private.gift_card_balance(id)), 0) from public.gift_cards),
      'open_now', (select count(*) from public.gift_cards g where private.gift_card_balance(g.id) > 0)),
    'refunds', jsonb_build_object(
      'total', (select coalesce(sum(amount), 0) from refund_in where method <> 'gift_card'),   -- money given back
      'to_gift_cards', (select coalesce(sum(amount), 0) from refund_in where method = 'gift_card'),
      'count', (select count(*) from refund_in),
      'services', (select coalesce(sum(services), 0) from refund_in),
      'products', (select coalesce(sum(products), 0) from refund_in),
      'fees', (select coalesce(sum(fees), 0) from refund_in),
      'hst', (select coalesce(sum(hst), 0) from refund_in),
      'tips', (select coalesce(sum(tip), 0) from refund_in),
      'by_method', (select coalesce(jsonb_object_agg(m, jsonb_build_object('total', t, 'count', c)), '{}'::jsonb)
                      from (select method as m, sum(amount) as t, count(*) as c from refund_in group by method) x)),
    'sales', jsonb_build_object(
      'services', (select coalesce(sum(services), 0) from pay),
      'products', (select coalesce(sum(products), 0) from pay),
      'fees', (select coalesce(sum(fees), 0) from pay) + (select coalesce(sum(amount), 0) from fee_paid),
      'hst', (select coalesce(sum(hst), 0) from pay) + (select coalesce(round(sum(amount) * 13 / 113.0, 2), 0) from fee_paid),
      'hst_in_fees', (select coalesce(sum(round(coalesce(fees, 0) * 13 / 113.0, 2)), 0) from pay)
                     + (select coalesce(round(sum(amount) * 13 / 113.0, 2), 0) from fee_paid),
      'tips', (select coalesce(sum(tip), 0) from pay),
      'tips_typed', (select coalesce(sum(tip), 0) from pay where tip_entered),
      'not_split', (select count(*) from pay where hst is null),
      'visits', (select count(distinct appointment_id) from pay),
      'product_sales', (select count(distinct sale_id) from pay)),
    'by_groomer', (select coalesce(jsonb_agg(jsonb_build_object('staff_id', g.staff_id, 'name', s.display_name,
                      'services', round(g.services, 2), 'tips', round(g.tips, 2), 'visits', g.visits)
                      order by case s.display_name when 'Shauntra' then 0 when 'Ellice' then 1 else 2 end, s.display_name), '[]'::jsonb)
                     from by_groomer g join public.staff s on s.id = g.staff_id),
    'by_kind', (select coalesce(jsonb_object_agg(kind, round(total, 2)), '{}'::jsonb)
                  from (select kind, sum(total) as total from by_kind group by kind) k),
    'fees', jsonb_build_object(
      'charged', (select coalesce(sum(amount), 0) from public.balances
                   where kind <> 'credit' and (created_at at time zone 'America/Toronto')::date between p_from and p_to),
      'waived', (select coalesce(sum(amount), 0) from public.balances
                  where status = 'waived' and (resolved_at at time zone 'America/Toronto')::date between p_from and p_to),
      'waived_count', (select count(*) from public.balances
                  where status = 'waived' and (resolved_at at time zone 'America/Toronto')::date between p_from and p_to),
      'owing_now', (select coalesce(sum(amount), 0) from public.balances where status = 'open' and kind <> 'credit')),
    'goodwill', (select jsonb_build_object(
                     'count', count(*), 'full_value', coalesce(sum(full_value), 0), 'charged', coalesce(sum(charged), 0),
                     'given', coalesce(sum(full_value - charged), 0), 'minutes', coalesce(round(sum(minutes)), 0),
                     'by_reason', coalesce((select jsonb_agg(jsonb_build_object('reason', reason, 'count', c, 'full_value', fv,
                                     'charged', ch, 'given', fv - ch, 'minutes', round(m)) order by fv - ch desc)
                                     from (select reason, count(*) as c, sum(full_value) as fv, sum(charged) as ch, sum(minutes) as m
                                             from gw group by reason) x), '[]'::jsonb),
                     'by_groomer', coalesce((select jsonb_agg(jsonb_build_object('name', s.display_name, 'count', x.c,
                                     'given', round(x.given, 2), 'minutes', round(x.m))
                                     order by case s.display_name when 'Shauntra' then 0 when 'Ellice' then 1 else 2 end, s.display_name)
                                     from (select sh.staff_id, count(distinct gw.appointment_id) as c,
                                                  sum((gw.full_value - gw.charged) * sh.share) as given, sum(gw.minutes * sh.share) as m
                                             from gw cross join lateral private.groomer_shares(gw.appointment_id) sh
                                            group by sh.staff_id) x join public.staff s on s.id = x.staff_id), '[]'::jsonb),
                     'by_month', coalesce((select jsonb_agg(jsonb_build_object('month', m, 'count', c, 'full_value', fv,
                                     'charged', ch, 'given', fv - ch) order by m)
                                     from (select to_char(day, 'YYYY-MM') as m, count(*) as c, sum(full_value) as fv, sum(charged) as ch
                                             from gw group by 1) x), '[]'::jsonb))
                   from gw),
    'by_day', (select coalesce(jsonb_agg(jsonb_build_object('day', d, 'received', r, 'count', c) order by d desc), '[]'::jsonb)
                 from (select d, sum(amount) as r, count(*) as c from money_in group by d) x),
    'by_month', (select coalesce(jsonb_agg(jsonb_build_object('month', m, 'received', r, 'services', s, 'products', pr,
                     'hst', h, 'tips', t, 'fees', f,
                     'refunds', (select coalesce(sum(r.amount), 0) from refund_in r where to_char(r.d, 'YYYY-MM') = x.m and r.method <> 'gift_card'),
                     'gift_cards_sold', (select coalesce(sum(p.amount), 0) from pay p where p.gift_card_sold_id is not null and to_char(p.d, 'YYYY-MM') = x.m),
                     'paid_with_gift_cards', (select coalesce(sum(p.amount), 0) from pay p where p.method = 'gift_card' and to_char(p.d, 'YYYY-MM') = x.m)) order by m), '[]'::jsonb)
                   from (select to_char(d, 'YYYY-MM') as m, sum(amount) filter (where method <> 'gift_card') as r, sum(coalesce(services, 0)) as s,
                                sum(coalesce(products, 0)) as pr, sum(coalesce(hst, 0)) as h, sum(coalesce(tip, 0)) as t,
                                sum(coalesce(fees, 0)) as f
                           from pay group by 1) x),
    'payments', (select coalesce(jsonb_agg(jsonb_build_object('at', l.at, 'visit_at', l.visit_at, 'appointment_id', l.appointment_id,
                     'client', coalesce(nullif(btrim(coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, '')), ''),
                                        l.walk_in, case when l.sale_id is not null or l.what = 'gift_card_sale' then 'Walk-in' end),
                     'sale_id', l.sale_id, 'payment_id', l.payment_id, 'refund_id', l.refund_id, 'reason', l.reason,
                     'refunded', l.refunded, 'gift_card', l.gift_card,
                     'groomer', l.groomer, 'what', l.what, 'method', l.method, 'amount', l.amount, 'services', l.services,
                     'products', l.products, 'fees', l.fees, 'hst', l.hst, 'tip', l.tip, 'tip_typed', l.tip_entered)
                     order by l.at desc), '[]'::jsonb)
                   from (select * from lines order by at desc limit 5000) l left join public.clients c on c.id = l.client_id),
    'checks', jsonb_build_object(
      'not_cashed_out', (select count(*) from public.appointments a
                          where a.status = 'booked' and (a.starts_at at time zone 'America/Toronto')::date between p_from and least(p_to, today - 1)),
      'not_cashed_out_list', (select coalesce(jsonb_agg(jsonb_build_object('appointment_id', a.id, 'starts_at', a.starts_at,
                                 'client_id', a.client_id, 'source', a.source) order by a.starts_at), '[]'::jsonb)
                                from (select * from public.appointments a
                                       where a.status = 'booked' and (a.starts_at at time zone 'America/Toronto')::date between p_from and least(p_to, today - 1)
                                       order by a.starts_at limit 100) a),
      'underpaid', (select coalesce(jsonb_agg(jsonb_build_object('appointment_id', appointment_id, 'paid', paid, 'bill', bill)), '[]'::jsonb)
                      from visit_bill where paid < bill - 0.5),
      'etransfers_to_check', (select count(*) from public.etransfers where status = 'check'))
  ) into res;
  return res;
end;
$$;
revoke all on function public.staff_money_report(date, date) from public, anon;
grant execute on function public.staff_money_report(date, date) to authenticated;

-- Undo (by hand, only if needed; never once a card is sold): re-run close_appointment from 20261202000300,
-- staff_sell / staff_refund / staff_money_report from 20261218011000; then drop the functions and trigger above,
-- the payments/refunds constraints back to their earlier lists, the two payments columns, and the gift_cards table.
