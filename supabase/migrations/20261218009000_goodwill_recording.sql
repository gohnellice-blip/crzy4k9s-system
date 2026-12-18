-- Goodwill recording (SH-18 step 1, Dec 18). Ellice's answers, Dec 18:
--   * They do free and reduced grooming for people who can't afford it and want the value given tracked
--     (what counts for tax is the accountant's call; nothing here claims anything).
--   * Program visits can be free or at a small price the client picks; one long-standing care case stays separate.
-- Before this, nothing ever wrote a `goodwill` row, so Reports always showed 0 goodwill visits.
-- What changes:
--   1. `goodwill` gets `charged` (the agreed price before HST, 0 = free) and `recorded_by`; reasons add 'program'.
--   2. close_with_payment() takes an optional goodwill part: {reason, charged, note}. The visit's lines keep their full
--      value; the goodwill row records the full value (services only, products are sold normally) and the agreed price.
--   3. The payment split bills a goodwill visit at its agreed price (+ HST, + products, + fees), so sales, HST and
--      tips are what was really charged, and it isn't listed as short-paid.
--   4. staff_money_report: goodwill = count, full value, charged, given (full value − charged), minutes,
--      by reason, by groomer and by month. Service types count goodwill visits at what was charged.
-- Safe to run twice.

-- 1. Table
alter table public.goodwill add column if not exists charged numeric(8, 2) not null default 0 check (charged >= 0);
alter table public.goodwill add column if not exists recorded_by uuid references public.staff (id) on delete set null;
alter table public.goodwill drop constraint if exists goodwill_reason_check;
alter table public.goodwill add constraint goodwill_reason_check
  check (reason in ('program', 'care_case', 'vet_staff', 'trade', 'other'));
alter table public.goodwill drop constraint if exists goodwill_charged_not_over;
alter table public.goodwill add constraint goodwill_charged_not_over check (charged <= full_value);

-- The agreed price (before HST) of a goodwill visit, or null if it isn't one.
create or replace function private.goodwill_charged(p_appointment uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select charged from public.goodwill where appointment_id = p_appointment;
$$;
revoke all on function private.goodwill_charged(uuid) from public, anon, authenticated;

-- 2. The payment split (same as 20261218000200, plus the goodwill price).
create or replace function private.split_visit_payments(p_appointment uuid, p_tip numeric default null)
returns void language plpgsql security definer set search_path = '' as $$
declare svc numeric; prod numeric; fee numeric; svc_hst numeric; fee_hst numeric; bill numeric; paid numeric;
        v_tip numeric; typed boolean; n int; r record; i int := 0; gw numeric;
        left_svc numeric; left_prod numeric; left_fee numeric; left_hst numeric; left_tip numeric; share numeric;
begin
  if p_appointment is null then return; end if;
  select coalesce(sum(amount), 0), count(*) into paid, n from public.payments where appointment_id = p_appointment;
  if n = 0 then return; end if;
  prod := private.visit_products(p_appointment);
  svc := private.appointment_total(p_appointment) - prod;
  gw := private.goodwill_charged(p_appointment);
  if gw is not null then svc := least(gw, svc); end if;  -- goodwill: billed at the agreed price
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

-- 3. Cash out, with an optional goodwill part. Replaces the 3-argument version (same behaviour without it).
drop function if exists public.close_with_payment(uuid, jsonb, uuid[]);
create or replace function public.close_with_payment(p_appointment uuid, p_payments jsonb, p_fees uuid[] default '{}',
                                                     p_goodwill jsonb default null)
returns numeric language plpgsql security definer set search_path = '' as $$
declare paid numeric; cid uuid; typed numeric; g_reason text; g_charged numeric; g_note text; full_svc numeric;
begin
  perform private.editable(p_appointment);
  if p_goodwill is not null and jsonb_typeof(p_goodwill) = 'object' then
    g_reason := p_goodwill ->> 'reason';
    g_charged := round(coalesce(nullif(p_goodwill ->> 'charged', '')::numeric, 0), 2);
    g_note := nullif(btrim(coalesce(p_goodwill ->> 'note', '')), '');
    if g_reason is null or g_reason not in ('program', 'care_case', 'vet_staff', 'trade', 'other') then
      raise exception 'goodwill_reason' using hint = 'Pick a goodwill reason.';
    end if;
    if g_reason = 'other' and g_note is null then
      raise exception 'goodwill_note' using hint = 'Add a note for "Other".';
    end if;
    if g_note is not null and length(g_note) > 300 then raise exception 'goodwill_note_too_long'; end if;
    if g_charged < 0 then raise exception 'goodwill_price' using hint = 'The price can''t be below 0.'; end if;
  end if;
  perform set_config('crzy.price_reason', 'Closed (final price locked in)', true);
  update public.appointment_items set final_price = quoted_price
   where appointment_id = p_appointment and final_price is null and quoted_price is not null;
  perform set_config('crzy.price_reason', '', true);
  if g_reason is not null then
    full_svc := private.appointment_total(p_appointment) - private.visit_products(p_appointment);
    if g_charged > full_svc then
      raise exception 'goodwill_price' using hint = 'The goodwill price can''t be more than the full price.';
    end if;
    insert into public.goodwill (appointment_id, full_value, reason, note, charged, recorded_by)
    values (p_appointment, full_svc, g_reason, g_note, g_charged, (select auth.uid()))
    on conflict (appointment_id) do update
      set full_value = excluded.full_value, reason = excluded.reason, note = excluded.note,
          charged = excluded.charged, recorded_by = excluded.recorded_by;
  end if;
  paid := public.close_appointment(p_appointment, p_payments);
  select client_id into cid from public.appointments where id = p_appointment;
  update public.balances set status = 'applied', applied_to = p_appointment, resolved_at = now(), resolved_by = (select auth.uid())
   where id = any (coalesce(p_fees, '{}')) and client_id = cid and status = 'open';
  if jsonb_typeof(p_payments) = 'array' then
    select sum(nullif(x ->> 'tip', '')::numeric) into typed from jsonb_array_elements(p_payments) x
     where x ? 'tip' and jsonb_typeof(x -> 'tip') = 'number';
  end if;
  perform private.split_visit_payments(p_appointment, typed);
  return paid;
end;
$$;
revoke all on function public.close_with_payment(uuid, jsonb, uuid[], jsonb) from public, anon;
grant execute on function public.close_with_payment(uuid, jsonb, uuid[], jsonb) to authenticated;

-- 4. The report (same as 20261218006000, plus the goodwill detail).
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
