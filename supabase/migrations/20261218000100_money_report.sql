-- Money report (SH-5): every payment now records its tip and HST, and staff get one report function.
--
-- 1. New columns on payments: services (before HST), fees (fees on the bill, HST included),
--    hst (HST on the services + HST inside the fees), tip, tip_entered (true when staff typed the tip).
--    They are filled automatically whenever a payment is added or its amount changes, from the visit's
--    final prices and the fees added to that visit at cash out. Cash out can also pass the tip directly.
-- 2. Existing payments get the same split filled in once (new columns only; amounts are untouched).
-- 3. public.staff_money_report(from, to): read-only, staff only (Shauntra and Ellice).
--    Money in, sales, HST, tips, by groomer (helper time from 🤝 helped), fees, goodwill, per month, checks.
-- Safe to run twice. Undo at the bottom.

alter table public.payments add column if not exists services    numeric(8, 2);
alter table public.payments add column if not exists fees        numeric(8, 2);
alter table public.payments add column if not exists hst         numeric(8, 2);
alter table public.payments add column if not exists tip         numeric(8, 2);
alter table public.payments add column if not exists tip_entered boolean not null default false;

-- Split every payment on one visit into services / fees / HST / tip.
-- HST on services = 13% of the final prices. Fees already include their HST (paste-in 101): HST inside = fee x 13/113.
-- Tip = paid minus the bill, when more was paid, unless staff typed the tip (p_tip, or kept from an earlier typed tip).
-- With more than one payment on a visit, each payment gets its share by amount.
create or replace function private.split_visit_payments(p_appointment uuid, p_tip numeric default null)
returns void language plpgsql security definer set search_path = '' as $$
declare svc numeric; fee numeric; svc_hst numeric; fee_hst numeric; bill numeric; paid numeric;
        v_tip numeric; typed boolean; n int; r record; i int := 0;
        left_svc numeric; left_fee numeric; left_hst numeric; left_tip numeric; share numeric;
begin
  if p_appointment is null then return; end if;
  select coalesce(sum(amount), 0), count(*) into paid, n from public.payments where appointment_id = p_appointment;
  if n = 0 then return; end if;
  svc := private.appointment_total(p_appointment);
  select coalesce(sum(amount), 0) into fee from public.balances
   where applied_to = p_appointment and status = 'applied';
  svc_hst := round(svc * 0.13, 2);
  fee_hst := round(fee * 13 / 113.0, 2);
  bill := round(svc * 1.13, 2) + fee;
  if p_tip is not null then
    v_tip := greatest(round(p_tip, 2), 0); typed := true;
  elsif exists (select 1 from public.payments where appointment_id = p_appointment and tip_entered) then
    select coalesce(sum(p.tip), 0) into v_tip from public.payments p where p.appointment_id = p_appointment;
    typed := true;
  else
    v_tip := greatest(round(paid - bill, 2), 0); typed := false;
  end if;
  left_svc := svc; left_fee := fee; left_hst := svc_hst + fee_hst; left_tip := v_tip;
  for r in select id, amount from public.payments where appointment_id = p_appointment order by amount, id loop
    i := i + 1;
    if i < n then  -- share by amount; the last (largest) payment takes what's left, so totals add up to the cent
      share := case when paid > 0 then r.amount / paid else 1.0 / n end;
      update public.payments set services = round(svc * share, 2), fees = round(fee * share, 2),
             hst = round((svc_hst + fee_hst) * share, 2), tip = round(v_tip * share, 2), tip_entered = typed
       where id = r.id;
      left_svc := left_svc - round(svc * share, 2); left_fee := left_fee - round(fee * share, 2);
      left_hst := left_hst - round((svc_hst + fee_hst) * share, 2); left_tip := left_tip - round(v_tip * share, 2);
    else
      update public.payments set services = left_svc, fees = left_fee, hst = left_hst, tip = left_tip, tip_entered = typed
       where id = r.id;
    end if;
  end loop;
end;
$$;
revoke all on function private.split_visit_payments(uuid, numeric) from public, anon, authenticated;

-- Fill the split whenever a payment is added, moved to another visit or its amount changes
-- (cash out, the e-Transfer matcher, "recorded $x, received $y" corrections).
create or replace function private.payments_split_trigger()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'UPDATE' and old.appointment_id is distinct from new.appointment_id then
    perform private.split_visit_payments(old.appointment_id);
  end if;
  perform private.split_visit_payments(new.appointment_id);
  return null;
end;
$$;
drop trigger if exists payments_split on public.payments;
create trigger payments_split after insert or update of amount, appointment_id on public.payments
  for each row execute function private.payments_split_trigger();

-- Cash out: same as before, plus an optional typed tip ("tip" on any payment in the list),
-- and the split is redone after the ticked fees are added to the visit.
create or replace function public.close_with_payment(p_appointment uuid, p_payments jsonb, p_fees uuid[] default '{}')
returns numeric language plpgsql security definer set search_path = '' as $$
declare paid numeric; cid uuid; typed numeric;
begin
  perform private.editable(p_appointment);
  perform set_config('crzy.price_reason', 'Closed (final price locked in)', true);
  update public.appointment_items set final_price = quoted_price
   where appointment_id = p_appointment and final_price is null and quoted_price is not null;
  perform set_config('crzy.price_reason', '', true);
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
revoke all on function public.close_with_payment(uuid, jsonb, uuid[]) from public, anon;
grant execute on function public.close_with_payment(uuid, jsonb, uuid[]) to authenticated;

-- Fill the split for payments that already exist (new columns only).
do $$ declare r record; begin
  for r in select distinct appointment_id from public.payments where appointment_id is not null and hst is null loop
    perform private.split_visit_payments(r.appointment_id);
  end loop;
end $$;

-- Each groomer's share of a visit. Helpers (🤝 helped) get their helped minutes out of the visit's length
-- (Here → Ready; if not tapped, the booked minutes). The groomer(s) on the visit share the rest evenly.
-- No helper time recorded = the groomer(s) on the visit share it evenly.
create or replace function private.groomer_shares(p_appointment uuid)
returns table (staff_id uuid, share numeric) language sql stable security definer set search_path = '' as $$
  with a as (
    select ap.id,
           coalesce(case when ap.arrived_at is not null and ap.ready_at > ap.arrived_at
                         then extract(epoch from ap.ready_at - ap.arrived_at) / 60.0 end,
                    (select nullif(sum(i.planned_minutes), 0) from public.appointment_items i where i.appointment_id = ap.id),
                    nullif(extract(epoch from ap.ends_at - ap.starts_at) / 60.0, 0)) as visit_min,
           (select count(*) from public.appointment_staff s where s.appointment_id = ap.id) as mains
      from public.appointments ap where ap.id = p_appointment
  ), helped as (
    select h.staff_id, sum(extract(epoch from h.ended_at - h.started_at) / 60.0) as mins
      from public.visit_help h
     where h.appointment_id = p_appointment and h.ended_at is not null
       and not exists (select 1 from public.appointment_staff s where s.appointment_id = p_appointment and s.staff_id = h.staff_id)
     group by h.staff_id
  ), scaled as (  -- helpers can't take more than the whole visit
    select h.staff_id,
           h.mins / a.visit_min / greatest((select sum(mins) from helped) / a.visit_min, 1) as part
      from helped h, a where a.visit_min is not null and a.mains > 0
  )
  select staff_id, round(part, 4) from scaled where part > 0
  union all
  select s.staff_id, round((1 - coalesce((select sum(part) from scaled), 0)) / a.mains, 4)
    from public.appointment_staff s, a where s.appointment_id = p_appointment;
$$;
revoke all on function private.groomer_shares(uuid) from public, anon, authenticated;

-- The report. Dates are salon dates (Toronto). Read-only; staff only.
-- Money in counts by the day it was recorded: cash-out payments plus fees paid on their own ("Mark paid").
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
  ), fee_paid as (  -- fees paid on their own, not through a cash out (HST is inside the amount)
    select b.amount, b.paid_method as method, (b.resolved_at at time zone 'America/Toronto')::date as d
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
  ), visit_bill as (
    select p.appointment_id, sum(p.amount) as paid,
           round(private.appointment_total(p.appointment_id) * 1.13, 2)
             + coalesce((select sum(b.amount) from public.balances b where b.applied_to = p.appointment_id and b.status = 'applied'), 0) as bill
      from pay p where p.appointment_id is not null group by p.appointment_id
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
      'fees', (select coalesce(sum(fees), 0) from pay) + (select coalesce(sum(amount), 0) from fee_paid),
      'hst', (select coalesce(sum(hst), 0) from pay) + (select coalesce(round(sum(amount) * 13 / 113.0, 2), 0) from fee_paid),
      'hst_on_services', (select coalesce(sum(hst - round(coalesce(fees, 0) * 13 / 113.0, 2)), 0) from pay),
      'tips', (select coalesce(sum(tip), 0) from pay),
      'tips_typed', (select coalesce(sum(tip), 0) from pay where tip_entered),
      'not_split', (select count(*) from pay where hst is null)),
    'by_groomer', (select coalesce(jsonb_agg(jsonb_build_object('staff_id', g.staff_id, 'name', s.display_name,
                      'services', round(g.services, 2), 'tips', round(g.tips, 2), 'visits', g.visits)
                      order by case s.display_name when 'Shauntra' then 0 when 'Ellice' then 1 else 2 end, s.display_name), '[]'::jsonb)
                     from by_groomer g join public.staff s on s.id = g.staff_id),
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
    'by_month', (select coalesce(jsonb_agg(jsonb_build_object('month', m, 'received', r, 'services', s, 'hst', h, 'tips', t) order by m), '[]'::jsonb)
                   from (select to_char(d, 'YYYY-MM') as m, sum(amount) as r, sum(coalesce(services, 0)) as s,
                                sum(coalesce(hst, 0)) as h, sum(coalesce(tip, 0)) as t
                           from pay group by 1) x),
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

-- Undo (run by hand only if needed):
--   drop function if exists public.staff_money_report(date, date);
--   drop function if exists private.groomer_shares(uuid);
--   drop trigger if exists payments_split on public.payments;
--   drop function if exists private.payments_split_trigger();
--   then re-run close_with_payment from 20261212000700_fees_paid.sql, and
--   drop function if exists private.split_visit_payments(uuid, numeric);
--   alter table public.payments drop column if exists services, drop column if exists fees, drop column if exists hst,
--     drop column if exists tip, drop column if exists tip_entered;
