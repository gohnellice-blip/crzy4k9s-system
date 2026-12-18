-- Reports, part 2 (SH-5): products sold at cash out, Visa / Mastercard, and a fuller money report.
--
-- 1. Payment types: Visa and Mastercard join cash, debit and e-Transfer (on payments and on fees paid on their own).
--    "credit" and "other" stay allowed so older payments keep their type.
-- 2. Products: staff add take-home items (the menu's retail lines) to a visit at cash out. No time is added.
--    Each payment now also records `products` (before HST); `services` no longer includes products.
-- 3. staff_money_report gains: products, by service type, day by day, and every payment (for the downloads).
-- Safe to run twice. Undo at the bottom.

-- 1. Payment types
alter table public.payments drop constraint if exists payments_method_check;
alter table public.payments add constraint payments_method_check
  check (method in ('cash', 'debit', 'visa', 'mastercard', 'credit', 'etransfer', 'other'));
alter table public.balances drop constraint if exists balances_paid_method_check;
alter table public.balances add constraint balances_paid_method_check
  check (paid_method is null or paid_method in ('etransfer', 'debit', 'visa', 'mastercard', 'credit', 'cash'));

create or replace function public.staff_fee_paid(p_balance uuid, p_method text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if p_method not in ('etransfer', 'debit', 'visa', 'mastercard', 'cash') then
    raise exception 'bad_method' using hint = 'e-Transfer, debit, Visa, Mastercard or cash only.';
  end if;
  update public.balances set status = 'paid', paid_method = p_method, resolved_at = now(), resolved_by = (select auth.uid())
   where id = p_balance and status = 'open';
  if not found then raise exception 'not_open' using hint = 'That fee is already cleared.'; end if;
end;
$$;
revoke all on function public.staff_fee_paid(uuid, text) from public, anon;
grant execute on function public.staff_fee_paid(uuid, text) to authenticated;

-- 2. Products
alter table public.payments add column if not exists products numeric(8, 2);

-- Products on a visit, before HST.
create or replace function private.visit_products(p_appointment uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce(sum(coalesce(i.final_price, i.quoted_price, 0)), 0)::numeric(8, 2)
    from public.appointment_items i join public.services s on s.id = i.service_id
   where i.appointment_id = p_appointment and s.category = 'retail';
$$;
revoke all on function private.visit_products(uuid) from public, anon, authenticated;

-- Staff: add a take-home product to a visit (one line per item). Price from the menu; no time added.
create or replace function public.staff_add_product(p_appointment uuid, p_service uuid, p_qty int default 1)
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments; s public.services; n int;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  a := private.editable(p_appointment);
  select * into s from public.services where id = p_service and category = 'retail';
  if s.id is null then raise exception 'not_a_product' using hint = 'Pick a take-home product.'; end if;
  if p_qty is null or p_qty < 1 or p_qty > 20 then raise exception 'bad_quantity' using hint = 'Between 1 and 20.'; end if;
  for n in 1 .. p_qty loop
    insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, planned_minutes)
    values (a.id, null, s.id, s.name, s.base_price, null);
  end loop;
end;
$$;
revoke all on function public.staff_add_product(uuid, uuid, int) from public, anon;
grant execute on function public.staff_add_product(uuid, uuid, int) to authenticated;

-- The split, now with products kept apart from services.
create or replace function private.split_visit_payments(p_appointment uuid, p_tip numeric default null)
returns void language plpgsql security definer set search_path = '' as $$
declare svc numeric; prod numeric; fee numeric; svc_hst numeric; fee_hst numeric; bill numeric; paid numeric;
        v_tip numeric; typed boolean; n int; r record; i int := 0;
        left_svc numeric; left_prod numeric; left_fee numeric; left_hst numeric; left_tip numeric; share numeric;
begin
  if p_appointment is null then return; end if;
  select coalesce(sum(amount), 0), count(*) into paid, n from public.payments where appointment_id = p_appointment;
  if n = 0 then return; end if;
  prod := private.visit_products(p_appointment);
  svc := private.appointment_total(p_appointment) - prod;
  select coalesce(sum(amount), 0) into fee from public.balances
   where applied_to = p_appointment and status = 'applied';
  svc_hst := round((svc + prod) * 0.13, 2);
  fee_hst := round(fee * 13 / 113.0, 2);
  bill := round((svc + prod) * 1.13, 2) + fee;
  if p_tip is not null then
    v_tip := greatest(round(p_tip, 2), 0); typed := true;
  elsif exists (select 1 from public.payments where appointment_id = p_appointment and tip_entered) then
    select coalesce(sum(p.tip), 0) into v_tip from public.payments p where p.appointment_id = p_appointment;
    typed := true;
  else
    v_tip := greatest(round(paid - bill, 2), 0); typed := false;
  end if;
  left_svc := svc; left_prod := prod; left_fee := fee; left_hst := svc_hst + fee_hst; left_tip := v_tip;
  for r in select id, amount from public.payments where appointment_id = p_appointment order by amount, id loop
    i := i + 1;
    if i < n then
      share := case when paid > 0 then r.amount / paid else 1.0 / n end;
      update public.payments set services = round(svc * share, 2), products = round(prod * share, 2), fees = round(fee * share, 2),
             hst = round((svc_hst + fee_hst) * share, 2), tip = round(v_tip * share, 2), tip_entered = typed
       where id = r.id;
      left_svc := left_svc - round(svc * share, 2); left_prod := left_prod - round(prod * share, 2);
      left_fee := left_fee - round(fee * share, 2);
      left_hst := left_hst - round((svc_hst + fee_hst) * share, 2); left_tip := left_tip - round(v_tip * share, 2);
    else
      update public.payments set services = left_svc, products = left_prod, fees = left_fee, hst = left_hst,
             tip = left_tip, tip_entered = typed
       where id = r.id;
    end if;
  end loop;
end;
$$;
revoke all on function private.split_visit_payments(uuid, numeric) from public, anon, authenticated;

-- Redo the split for payments already recorded (fills `products`; amounts untouched).
do $$ declare r record; begin
  for r in select distinct appointment_id from public.payments where appointment_id is not null and products is null loop
    perform private.split_visit_payments(r.appointment_id);
  end loop;
end $$;

-- 3. The report. Dates are salon dates (Toronto). Read-only; staff only (Shauntra and Ellice).
-- Money in counts by the day it was recorded: cash-out payments plus fees paid on their own.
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
    select g.staff_id, sum(coalesce(p.services, 0) * g.share) as services, sum(coalesce(p.tip, 0) * g.share) as tips,
           count(distinct p.appointment_id) as visits
      from pay p cross join lateral private.groomer_shares(p.appointment_id) g
     where p.appointment_id is not null
     group by g.staff_id
  ), visit_paid as (  -- how much of each visit's payments fall in the range (for service types)
    select p.appointment_id, sum(p.amount) / nullif((select sum(x.amount) from public.payments x where x.appointment_id = p.appointment_id), 0) as part
      from pay p where p.appointment_id is not null group by p.appointment_id
  ), by_kind as (
    select coalesce(s.category, 'other') as kind, sum(coalesce(i.final_price, i.quoted_price, 0) * coalesce(v.part, 1)) as total
      from visit_paid v join public.appointment_items i on i.appointment_id = v.appointment_id
      left join public.services s on s.id = i.service_id
     group by 1
  ), visit_bill as (
    select p.appointment_id, sum(p.amount) as paid,
           round(private.appointment_total(p.appointment_id) * 1.13, 2)
             + coalesce((select sum(b.amount) from public.balances b where b.applied_to = p.appointment_id and b.status = 'applied'), 0) as bill
      from pay p where p.appointment_id is not null group by p.appointment_id
  ), lines as (  -- every payment, for the list and the downloads
    select p.taken_at as at, p.appointment_id, p.client_id, p.method, p.amount, p.services, p.products, p.fees, p.hst, p.tip,
           p.tip_entered, 'visit' as what,
           (select string_agg(st.display_name, ' & ' order by case st.display_name when 'Shauntra' then 0 else 1 end)
              from public.appointment_staff x join public.staff st on st.id = x.staff_id where x.appointment_id = p.appointment_id) as groomer,
           (select a.starts_at from public.appointments a where a.id = p.appointment_id) as visit_at
      from pay p
    union all
    select f.resolved_at, null, f.client_id, f.method, f.amount, 0, 0, f.amount, round(f.amount * 13 / 113.0, 2), 0, false,
           'fee:' || f.kind, null, null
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
      'visits', (select count(distinct appointment_id) from pay)),
    'by_groomer', (select coalesce(jsonb_agg(jsonb_build_object('staff_id', g.staff_id, 'name', s.display_name,
                      'services', round(g.services, 2), 'tips', round(g.tips, 2), 'visits', g.visits)
                      order by case s.display_name when 'Shauntra' then 0 when 'Ellice' then 1 else 2 end, s.display_name), '[]'::jsonb)
                     from by_groomer g join public.staff s on s.id = g.staff_id),
    'by_kind', (select coalesce(jsonb_object_agg(kind, round(total, 2)), '{}'::jsonb) from by_kind),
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
                     'client', nullif(btrim(coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, '')), ''),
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

-- Undo (by hand, only if needed): re-run 20261218000100_money_report.sql (report + split) and
-- 20261212000700_fees_paid.sql (staff_fee_paid); then
--   drop function if exists public.staff_add_product(uuid, uuid, int);
--   drop function if exists private.visit_products(uuid);
--   alter table public.payments drop column if exists products;
--   (put the old method checks back only once no payment uses visa or mastercard)
