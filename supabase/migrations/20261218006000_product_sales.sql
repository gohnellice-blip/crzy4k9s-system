-- Sell a product with no grooming visit (SH-19 part 1, Dec 18). Ellice's answers, Dec 18:
--   * Sometimes someone buys a take-home product without a visit. Record it like any other money in.
--   * Walk-ins are fine with no client attached (an optional name is kept on the sale).
--   * A tip on a product sale goes to whoever rang it up.
-- What changes:
--   1. New tables `sales` (one per non-visit sale) and `sale_items` (what was sold).
--   2. `payments.sale_id` links a payment to a sale. A payment belongs to a visit or a sale, never both.
--      `payments.client_id` may be empty only for a walk-in sale.
--   3. staff_sell(): records the sale and its payment in one go (HST 13%, must be paid in full).
--      staff_undo_sale(): takes back a sale recorded by mistake, same day only (refunds are part 2).
--   4. staff_money_report: product sales count in money in, products, HST, tips, "Products" by type,
--      and show in every payment as "Product sale".
-- Adds only; nothing existing is rewritten. Safe to run twice.

-- 1. Tables
create table if not exists public.sales (
  id           uuid primary key default gen_random_uuid(),
  client_id    uuid references public.clients (id) on delete restrict,
  walk_in_name text check (walk_in_name is null or length(walk_in_name) <= 80),
  sold_by      uuid references public.staff (id) on delete set null,
  sold_at      timestamptz not null default now(),
  note         text check (note is null or length(note) <= 300)
);
create index if not exists sales_client_id_idx on public.sales (client_id);
create index if not exists sales_sold_at_idx on public.sales (sold_at);

create table if not exists public.sale_items (
  id           uuid primary key default gen_random_uuid(),
  sale_id      uuid not null references public.sales (id) on delete cascade,
  service_id   uuid references public.services (id) on delete set null,
  description  text not null,
  qty          integer not null check (qty between 1 and 20),
  price        numeric(8, 2) not null check (price >= 0),   -- each, before HST
  menu_price   numeric(8, 2),                               -- the menu price at the time, to spot changes
  price_reason text
);
create index if not exists sale_items_sale_id_idx on public.sale_items (sale_id);

alter table public.sales enable row level security;
alter table public.sale_items enable row level security;
revoke all on table public.sales from anon;
revoke all on table public.sale_items from anon;
drop policy if exists "staff: full access" on public.sales;
create policy "staff: full access" on public.sales for all to authenticated
  using ((select private.is_staff())) with check ((select private.is_staff()));
drop policy if exists "staff: full access" on public.sale_items;
create policy "staff: full access" on public.sale_items for all to authenticated
  using ((select private.is_staff())) with check ((select private.is_staff()));

-- 2. Payments
alter table public.payments add column if not exists sale_id uuid references public.sales (id) on delete restrict;
create index if not exists payments_sale_id_idx on public.payments (sale_id);
alter table public.payments alter column client_id drop not null;
alter table public.payments drop constraint if exists payments_has_client;
alter table public.payments add constraint payments_has_client check (client_id is not null or sale_id is not null);
alter table public.payments drop constraint if exists payments_visit_or_sale;
alter table public.payments add constraint payments_visit_or_sale check (appointment_id is null or sale_id is null);

-- 3. Sell. p_items: [{"service_id": uuid, "qty": 1, "price": 19.99 (optional), "reason": "..." (needed if the price differs)}]
--    p_payments: [{"amount": 22.59, "method": "debit", "tip": 0 (optional)}]. Returns the sale id.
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
  if typed is not null then v_tip := greatest(round(typed, 2), 0); is_typed := true;
  else v_tip := greatest(round(paid - bill, 2), 0); is_typed := false; end if;

  left_prod := prod; left_hst := hst; left_tip := v_tip;
  for pay in select * from jsonb_array_elements(p_payments) loop
    i := i + 1;
    amt := round((pay ->> 'amount')::numeric, 2);
    m := pay ->> 'method';
    if amt is null or amt <= 0 then raise exception 'bad_amount' using hint = 'Each payment must be more than $0.'; end if;
    if m is null or m not in ('cash', 'debit', 'visa', 'mastercard', 'etransfer') then
      raise exception 'bad_method' using hint = 'Debit, Visa, Mastercard, cash or e-Transfer.';
    end if;
    share := case when paid > 0 then amt / paid else 1.0 / n end;
    insert into public.payments (client_id, sale_id, amount, method, taken_by, note, services, products, fees, hst, tip, tip_entered)
    values (p_client, sid, amt, m, (select auth.uid()), nullif(btrim(pay ->> 'note'), ''), 0,
            case when i < n then round(prod * share, 2) else left_prod end, 0,
            case when i < n then round(hst * share, 2) else left_hst end,
            case when i < n then round(v_tip * share, 2) else left_tip end, is_typed);
    left_prod := left_prod - round(prod * share, 2); left_hst := left_hst - round(hst * share, 2); left_tip := left_tip - round(v_tip * share, 2);
  end loop;
  return sid;
end;
$$;
revoke all on function public.staff_sell(uuid, text, jsonb, jsonb, text) from public, anon;
grant execute on function public.staff_sell(uuid, text, jsonb, jsonb, text) to authenticated;

-- Take back a sale recorded by mistake: same salon day only. After that, it's a refund (part 2).
create or replace function public.staff_undo_sale(p_sale uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare s public.sales;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into s from public.sales where id = p_sale;
  if s.id is null then raise exception 'no_such_sale'; end if;
  if (s.sold_at at time zone 'America/Toronto')::date <> (now() at time zone 'America/Toronto')::date then
    raise exception 'too_late' using hint = 'Only today''s sales can be undone. Older ones need a refund.';
  end if;
  delete from public.payments where sale_id = p_sale;
  delete from public.sales where id = p_sale;
end;
$$;
revoke all on function public.staff_undo_sale(uuid) from public, anon;
grant execute on function public.staff_undo_sale(uuid) to authenticated;

-- 4. The report, now with product sales (same as 20261218000200 otherwise).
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
  ), money_in as (
    select method, amount, d from pay
    union all select method, amount, d from fee_paid
  ), by_groomer as (
    select staff_id, sum(services) as services, sum(tips) as tips, count(distinct appointment_id) as visits
      from (select g.staff_id, coalesce(p.services, 0) * g.share as services, coalesce(p.tip, 0) * g.share as tips, p.appointment_id
              from pay p cross join lateral private.groomer_shares(p.appointment_id) g
             where p.appointment_id is not null
            union all  -- a tip on a product sale goes to whoever rang it up (Ellice, Dec 18)
            select s.sold_by, 0, coalesce(p.tip, 0), null
              from pay p join public.sales s on s.id = p.sale_id
             where s.sold_by is not null) x
     group by staff_id
  ), visit_paid as (  -- how much of each visit's payments fall in the range (for service types)
    select p.appointment_id, sum(p.amount) / nullif((select sum(x.amount) from public.payments x where x.appointment_id = p.appointment_id), 0) as part
      from pay p where p.appointment_id is not null group by p.appointment_id
  ), by_kind as (
    select coalesce(s.category, 'other') as kind, sum(coalesce(i.final_price, i.quoted_price, 0) * coalesce(v.part, 1)) as total
      from visit_paid v join public.appointment_items i on i.appointment_id = v.appointment_id
      left join public.services s on s.id = i.service_id
     group by 1
    union all  -- products sold without a visit
    select 'retail', coalesce(sum(si.price * si.qty), 0)
      from public.sale_items si where si.sale_id in (select sale_id from pay where sale_id is not null)
  ), visit_bill as (
    select p.appointment_id, sum(p.amount) as paid,
           round(private.appointment_total(p.appointment_id) * 1.13, 2)
             + coalesce((select sum(b.amount) from public.balances b where b.applied_to = p.appointment_id and b.status = 'applied'), 0) as bill
      from pay p where p.appointment_id is not null group by p.appointment_id
  ), lines as (  -- every payment, for the list and the downloads
    select p.taken_at as at, p.appointment_id, p.client_id, p.method, p.amount, p.services, p.products, p.fees, p.hst, p.tip,
           p.tip_entered, case when p.sale_id is not null then 'product_sale' else 'visit' end as what,
           case when p.sale_id is not null
                then (select st.display_name from public.sales s join public.staff st on st.id = s.sold_by where s.id = p.sale_id)
                else (select string_agg(st.display_name, ' & ' order by case st.display_name when 'Shauntra' then 0 else 1 end)
                        from public.appointment_staff x join public.staff st on st.id = x.staff_id where x.appointment_id = p.appointment_id) end as groomer,
           (select a.starts_at from public.appointments a where a.id = p.appointment_id) as visit_at,
           p.sale_id, (select nullif(btrim(s.walk_in_name), '') from public.sales s where s.id = p.sale_id) as walk_in
      from pay p
    union all
    select f.resolved_at, null, f.client_id, f.method, f.amount, 0, 0, f.amount, round(f.amount * 13 / 113.0, 2), 0, false,
           'fee:' || f.kind, null, null, null, null
      from fee_paid f
  )
  select jsonb_build_object(
    'from', p_from, 'to', p_to,
    'money_in', jsonb_build_object(
      'total', (select coalesce(sum(amount), 0) from money_in),
      'count', (select count(*) from money_in),
      'by_method', (select coalesce(jsonb_object_agg(m, jsonb_build_object('total', t, 'count', c)), '{}'::jsonb)
                      from (select method as m, sum(amount) as t, count(*) as c from money_in group by method) x)),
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
    'goodwill', (select jsonb_build_object('count', count(*), 'full_value', coalesce(sum(g.full_value), 0))
                   from public.goodwill g join public.appointments a on a.id = g.appointment_id
                  where a.status = 'done' and (a.starts_at at time zone 'America/Toronto')::date between p_from and p_to),
    'by_day', (select coalesce(jsonb_agg(jsonb_build_object('day', d, 'received', r, 'count', c) order by d desc), '[]'::jsonb)
                 from (select d, sum(amount) as r, count(*) as c from money_in group by d) x),
    'by_month', (select coalesce(jsonb_agg(jsonb_build_object('month', m, 'received', r, 'services', s, 'products', pr,
                     'hst', h, 'tips', t, 'fees', f) order by m), '[]'::jsonb)
                   from (select to_char(d, 'YYYY-MM') as m, sum(amount) as r, sum(coalesce(services, 0)) as s,
                                sum(coalesce(products, 0)) as pr, sum(coalesce(hst, 0)) as h, sum(coalesce(tip, 0)) as t,
                                sum(coalesce(fees, 0)) as f
                           from pay group by 1) x),
    'payments', (select coalesce(jsonb_agg(jsonb_build_object('at', l.at, 'visit_at', l.visit_at, 'appointment_id', l.appointment_id,
                     'client', coalesce(nullif(btrim(coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, '')), ''),
                                        l.walk_in, case when l.sale_id is not null then 'Walk-in' end),
                     'sale_id', l.sale_id,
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

-- Undo (by hand, only if needed): re-run the staff_money_report part of 20261218000200_reports_products_cards.sql; then
--   drop function if exists public.staff_undo_sale(uuid);
--   drop function if exists public.staff_sell(uuid, text, jsonb, jsonb, text);
--   delete from public.payments where sale_id is not null;   -- only after writing them down elsewhere
--   alter table public.payments drop constraint if exists payments_visit_or_sale, drop constraint if exists payments_has_client;
--   alter table public.payments alter column client_id set not null;
--   alter table public.payments drop column if exists sale_id;
--   drop table if exists public.sale_items; drop table if exists public.sales;
