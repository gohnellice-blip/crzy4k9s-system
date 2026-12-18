-- Refunds (SH-19 part 2, Dec 18). Ellice's answers, Dec 18:
--   * Refunds almost never happen, but there should be a proper way to record one.
--   * Shauntra and Ellice can both record a refund (Shauntra is never locked out).
-- What changes:
--   1. New table `refunds`: which payment, how much, how it went back, why, who, when, and the split
--      (services / products / fees / HST / tip) worked out from the original payment.
--   2. Never more than was paid, a reason is required, and a new payment can't be negative
--      (so nobody "refunds" by typing a minus; $0 stays allowed for free visits; older rows are left as they are).
--   3. staff_refund() records one; staff_undo_refund() takes back a mistake, same day only.
--   4. staff_money_report: refunds count on the day given, as their own lines (negative in Payments
--      and the CSV), with "Money in after refunds". Earlier days are never changed.
-- The money itself still goes back on the TD terminal, in cash or by e-Transfer; this only records it.
-- Adds only; nothing existing is rewritten. Safe to run twice.

-- 1. Table
create table if not exists public.refunds (
  id          uuid primary key default gen_random_uuid(),
  payment_id  uuid not null references public.payments (id) on delete restrict,
  amount      numeric(8, 2) not null check (amount > 0),
  method      text not null check (method in ('cash', 'debit', 'visa', 'mastercard', 'etransfer')),
  reason      text not null check (length(btrim(reason)) between 1 and 300),
  services    numeric(8, 2) not null default 0,
  products    numeric(8, 2) not null default 0,
  fees        numeric(8, 2) not null default 0,
  hst         numeric(8, 2) not null default 0,
  tip         numeric(8, 2) not null default 0,
  refunded_by uuid references public.staff (id) on delete set null,
  refunded_at timestamptz not null default now()
);
create index if not exists refunds_payment_id_idx on public.refunds (payment_id);
create index if not exists refunds_refunded_at_idx on public.refunds (refunded_at);
alter table public.refunds enable row level security;
revoke all on table public.refunds from anon;
drop policy if exists "staff: read" on public.refunds;
create policy "staff: read" on public.refunds for select to authenticated using ((select private.is_staff()));
-- Writes only through staff_refund / staff_undo_refund (they check the limits).

-- 2. New payments can't be negative ($0 is fine for free visits; existing rows are not checked).
alter table public.payments drop constraint if exists payments_not_negative;
alter table public.payments add constraint payments_not_negative check (amount >= 0) not valid;

-- 3. Record a refund. The split follows the original payment's own split, in proportion.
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
  if p_method is null or p_method not in ('cash', 'debit', 'visa', 'mastercard', 'etransfer') then
    raise exception 'bad_method' using hint = 'Debit, Visa, Mastercard, cash or e-Transfer.';
  end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'reason_needed' using hint = 'Say why, in a few words.'; end if;
  share := amt / p.amount;
  insert into public.refunds (payment_id, amount, method, reason, services, products, fees, hst, tip, refunded_by)
  values (p.id, amt, p_method, left(btrim(p_reason), 300),
          round(coalesce(p.services, 0) * share, 2), round(coalesce(p.products, 0) * share, 2), round(coalesce(p.fees, 0) * share, 2),
          round(coalesce(p.hst, 0) * share, 2), round(coalesce(p.tip, 0) * share, 2),
          (select id from public.staff where id = (select auth.uid())))
  returning id into rid;
  return rid;
end;
$$;
revoke all on function public.staff_refund(uuid, numeric, text, text) from public, anon;
grant execute on function public.staff_refund(uuid, numeric, text, text) to authenticated;

-- Take back a refund recorded by mistake: same salon day only.
create or replace function public.staff_undo_refund(p_refund uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.refunds;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into r from public.refunds where id = p_refund;
  if r.id is null then raise exception 'no_such_refund'; end if;
  if (r.refunded_at at time zone 'America/Toronto')::date <> (now() at time zone 'America/Toronto')::date then
    raise exception 'too_late' using hint = 'Only today''s refunds can be undone.';
  end if;
  delete from public.refunds where id = p_refund;
end;
$$;
revoke all on function public.staff_undo_refund(uuid) from public, anon;
grant execute on function public.staff_undo_refund(uuid) to authenticated;

-- A sale that has a refund can't be "undone" as a mistake (its payment has a refund on it).
-- (staff_undo_sale deletes the payment; the refund's foreign key stops that, with this message.)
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
  if exists (select 1 from public.refunds r join public.payments p on p.id = r.payment_id where p.sale_id = p_sale) then
    raise exception 'has_refund' using hint = 'This sale has a refund on it. Undo the refund first.';
  end if;
  delete from public.payments where sale_id = p_sale;
  delete from public.sales where id = p_sale;
end;
$$;

-- 4. The report, now with refunds (same as 20261218009000_goodwill_recording otherwise).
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
           p.tip_entered, case when p.sale_id is not null then 'product_sale' else 'visit' end as what,
           case when p.sale_id is not null
                then (select st.display_name from public.sales s join public.staff st on st.id = s.sold_by where s.id = p.sale_id)
                else (select string_agg(st.display_name, ' & ' order by case st.display_name when 'Shauntra' then 0 else 1 end)
                        from public.appointment_staff x join public.staff st on st.id = x.staff_id where x.appointment_id = p.appointment_id) end as groomer,
           (select a.starts_at from public.appointments a where a.id = p.appointment_id) as visit_at,
           p.sale_id, (select nullif(btrim(s.walk_in_name), '') from public.sales s where s.id = p.sale_id) as walk_in,
           p.id as payment_id, null::uuid as refund_id, null::text as reason,
           (select coalesce(sum(r.amount), 0) from public.refunds r where r.payment_id = p.id) as refunded
      from pay p
    union all
    select f.resolved_at, null, f.client_id, f.method, f.amount, 0, 0, f.amount, round(f.amount * 13 / 113.0, 2), 0, false,
           'fee:' || f.kind, null, null, null, null, null, null, null, 0
      from fee_paid f
    union all  -- refunds: negative amounts, on the day given
    select r.refunded_at, p.appointment_id, p.client_id, r.method, -r.amount, -r.services, -r.products, -r.fees, -r.hst, -r.tip,
           false, 'refund', (select st.display_name from public.staff st where st.id = r.refunded_by),
           (select a.starts_at from public.appointments a where a.id = p.appointment_id),
           p.sale_id, (select nullif(btrim(s.walk_in_name), '') from public.sales s where s.id = p.sale_id),
           p.id, r.id, r.reason, 0
      from refund_in r join public.payments p on p.id = r.payment_id
  )
  select jsonb_build_object(
    'from', p_from, 'to', p_to,
    'money_in', jsonb_build_object(
      'total', (select coalesce(sum(amount), 0) from money_in),
      'count', (select count(*) from money_in),
      'by_method', (select coalesce(jsonb_object_agg(m, jsonb_build_object('total', t, 'count', c)), '{}'::jsonb)
                      from (select method as m, sum(amount) as t, count(*) as c from money_in group by method) x),
      'after_refunds', (select coalesce(sum(amount), 0) from money_in) - (select coalesce(sum(amount), 0) from refund_in)),
    'refunds', jsonb_build_object(
      'total', (select coalesce(sum(amount), 0) from refund_in),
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
                     'refunds', (select coalesce(sum(r.amount), 0) from refund_in r where to_char(r.d, 'YYYY-MM') = x.m)) order by m), '[]'::jsonb)
                   from (select to_char(d, 'YYYY-MM') as m, sum(amount) as r, sum(coalesce(services, 0)) as s,
                                sum(coalesce(products, 0)) as pr, sum(coalesce(hst, 0)) as h, sum(coalesce(tip, 0)) as t,
                                sum(coalesce(fees, 0)) as f
                           from pay group by 1) x),
    'payments', (select coalesce(jsonb_agg(jsonb_build_object('at', l.at, 'visit_at', l.visit_at, 'appointment_id', l.appointment_id,
                     'client', coalesce(nullif(btrim(coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, '')), ''),
                                        l.walk_in, case when l.sale_id is not null then 'Walk-in' end),
                     'sale_id', l.sale_id, 'payment_id', l.payment_id, 'refund_id', l.refund_id, 'reason', l.reason,
                     'refunded', l.refunded,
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


-- Undo (by hand, only if needed): re-run the staff_money_report part of 20261218009000_goodwill_recording.sql and
-- staff_undo_sale from 20261218006000_product_sales.sql; then
--   drop function if exists public.staff_undo_refund(uuid);
--   drop function if exists public.staff_refund(uuid, numeric, text, text);
--   alter table public.payments drop constraint if exists payments_not_negative;
--   drop table if exists public.refunds;   -- only after writing any refunds down elsewhere
