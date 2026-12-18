-- =====================================================================
-- SH-30: a look-only login for the salon's accountant
--
-- Plain English:
--   * A new kind of staff row, 'accountant'. It is never staff: every staff
--     action and every table rule checks private.is_staff(), which now says
--     no for an accountant (and for the TEST reviewer, as before).
--   * The accountant can open Reports only (staff_money_report). She can't
--     see the calendar, clients, pets, notes, texts or settings, and can't
--     change anything.
--   * Client names are hidden from her by default. Each payment carries a
--     short reference (C- and 6 characters) that staff can look up. Staff can
--     switch names on for her in Settings (app_settings
--     'accountant_sees_names'). She never sees phone numbers, emails or
--     addresses. Gift card codes show only their last 4 characters.
--   * Reports also gain (for everyone): a reference on each payment, a
--     goodwill visit list (no names), and what was still owed at the end of
--     the range (gift cards with money left, fees and unpaid parts).
--
-- How it's turned on (no SQL): make the login in Supabase (Authentication >
-- Users > Add user, her email, a password, Auto Confirm), then in the staff
-- screen: More > Settings > Accountant login > type the email > Link.
-- Turn off: the same place > Remove (or delete the user in Supabase).
-- No names, emails or passwords are stored in this file.
--
-- Undo (by hand, only if needed): delete staff rows with role 'accountant';
-- re-run staff_money_report from 20261218012000_gift_cards.sql and
-- private.is_staff() from 20261216000100_test_reviewer.sql; drop the
-- functions below and the "accountant: own row" policy; put the role check
-- back to ('owner', 'groomer', 'reviewer').
-- =====================================================================

-- 1. A fourth kind of staff row.
alter table public.staff drop constraint if exists staff_role_check;
alter table public.staff add constraint staff_role_check
  check (role in ('owner', 'groomer', 'reviewer', 'accountant'));

-- 2. Neither the reviewer nor the accountant is ever staff, even if "active" gets ticked by mistake.
create or replace function private.is_staff()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.staff s
    where s.id = (select auth.uid()) and s.active and s.role not in ('reviewer', 'accountant')
  );
$$;

create or replace function private.is_accountant()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.staff s
    where s.id = (select auth.uid()) and s.role = 'accountant'
  );
$$;

-- Staff choose in Settings whether the accountant sees client names (off unless switched on).
create or replace function private.accountant_sees_names()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((select s.value = 'true'::jsonb from public.app_settings s where s.key = 'accountant_sees_names'), false);
$$;

-- A short, stable reference for a household, so a payment can be looked up without a name.
create or replace function private.client_ref(p_client uuid)
returns text
language sql
immutable
set search_path = ''
as $$
  select case when p_client is null then null else 'C-' || upper(substr(replace(p_client::text, '-', ''), 1, 6)) end;
$$;

revoke all on function private.is_accountant() from public;
revoke all on function private.accountant_sees_names() from public;
revoke all on function private.client_ref(uuid) from public;
grant execute on function private.is_accountant() to authenticated;
grant execute on function private.accountant_sees_names() to authenticated;
grant execute on function private.client_ref(uuid) to authenticated;

-- 3. She can read her own staff row (so the staff screen knows who signed in). Nothing else.
drop policy if exists "accountant: own row" on public.staff;
create policy "accountant: own row" on public.staff
  for select to authenticated
  using ((select private.is_accountant()) and id = (select auth.uid()));

-- 4. Staff link or remove the accountant login (Settings). One accountant login at a time.
create or replace function public.staff_accountant()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return jsonb_build_object(
    'email', (select u.email from public.staff s join auth.users u on u.id = s.id where s.role = 'accountant' limit 1),
    'names', private.accountant_sees_names());
end;
$$;

create or replace function public.staff_set_accountant(p_email text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare uid uuid; existing text;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select u.id into uid from auth.users u where lower(btrim(u.email)) = lower(btrim(p_email)) limit 1;
  if uid is null then
    raise exception 'no_such_login' using hint = 'Make the login first: Supabase > Authentication > Users > Add user (tick Auto Confirm).';
  end if;
  select s.role into existing from public.staff s where s.id = uid;
  if existing is not null and existing <> 'accountant' then
    raise exception 'already_staff' using hint = 'That login already belongs to staff or the TEST reviewer. Use a different email.';
  end if;
  delete from public.staff where role = 'accountant' and id <> uid;    -- one accountant login at a time
  insert into public.staff (id, display_name, role, active)
  values (uid, 'Accountant', 'accountant', false)
  on conflict (id) do nothing;
  return public.staff_accountant();
end;
$$;

create or replace function public.staff_remove_accountant()
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  delete from public.staff where role = 'accountant';
  return public.staff_accountant();
end;
$$;

revoke all on function public.staff_accountant() from public, anon;
revoke all on function public.staff_set_accountant(text) from public, anon;
revoke all on function public.staff_remove_accountant() from public, anon;
grant execute on function public.staff_accountant() to authenticated;
grant execute on function public.staff_set_accountant(text) to authenticated;
grant execute on function public.staff_remove_accountant() to authenticated;

-- 5. Reports: the accountant may run it (names hidden unless switched on), plus the reference,
--    goodwill visit list and "owed at the end of the range" for the accountant pack.
--    Copied from 20261218012000_gift_cards.sql; changes are marked SH-30 or noted above.
create or replace function public.staff_money_report(p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare res jsonb; today date := (now() at time zone 'America/Toronto')::date;
        acct boolean := private.is_accountant();
        hide boolean := private.is_accountant() and not private.accountant_sees_names();
begin
  -- Staff, or the look-only accountant login (SH-30).
  if not (private.is_staff() or acct) then raise exception 'not_allowed' using errcode = '42501'; end if;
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
                                             from gw group by 1) x), '[]'::jsonb),
                     'visits', coalesce((select jsonb_agg(jsonb_build_object('day', day, 'reason', reason, 'full_value', full_value,
                                     'charged', charged, 'given', full_value - charged, 'minutes', round(minutes)) order by day)
                                     from gw), '[]'::jsonb))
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
                     'client', case when hide then null else
                                 coalesce(nullif(btrim(coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, '')), ''),
                                        l.walk_in, case when l.sale_id is not null or l.what = 'gift_card_sale' then 'Walk-in' end) end,
                     'client_ref', case when c.id is not null then private.client_ref(c.id)
                                        when l.sale_id is not null or l.what = 'gift_card_sale' then 'Walk-in' end,
                     'sale_id', l.sale_id, 'payment_id', l.payment_id, 'refund_id', l.refund_id, 'reason', l.reason,
                     'refunded', l.refunded, 'gift_card', case when acct and l.gift_card is not null then '…' || right(l.gift_card, 4) else l.gift_card end,
                     'groomer', l.groomer, 'what', l.what, 'method', l.method, 'amount', l.amount, 'services', l.services,
                     'products', l.products, 'fees', l.fees, 'hst', l.hst, 'tip', l.tip, 'tip_typed', l.tip_entered)
                     order by l.at desc), '[]'::jsonb)
                   from (select * from lines order by at desc limit 5000) l left join public.clients c on c.id = l.client_id),
    'checks', jsonb_build_object(
      'not_cashed_out', (select count(*) from public.appointments a
                          where a.status = 'booked' and (a.starts_at at time zone 'America/Toronto')::date between p_from and least(p_to, today - 1)),
      'not_cashed_out_list', (select coalesce(jsonb_agg(jsonb_build_object('appointment_id', a.id, 'starts_at', a.starts_at,
                                 'client_id', case when acct then null else a.client_id end, 'source', a.source) order by a.starts_at), '[]'::jsonb)
                                from (select * from public.appointments a
                                       where a.status = 'booked' and (a.starts_at at time zone 'America/Toronto')::date between p_from and least(p_to, today - 1)
                                       order by a.starts_at limit 100) a),
      'underpaid', (select coalesce(jsonb_agg(jsonb_build_object('appointment_id', appointment_id, 'paid', paid, 'bill', bill)), '[]'::jsonb)
                      from visit_bill where paid < bill - 0.5),
      'etransfers_to_check', (select count(*) from public.etransfers where status = 'check')),
    -- SH-30: what was still owed at the end of the last day of the range (for the accountant pack).
    'period_end', jsonb_build_object(
      'day', p_to,
      'gift_cards', (select coalesce(jsonb_agg(jsonb_build_object('card', '…' || right(x.code, 4), 'sold_on', x.sold_on,
                        'amount', x.amount, 'balance', x.bal) order by x.sold_on), '[]'::jsonb)
                       from (select g.code, g.amount, (g.sold_at at time zone 'America/Toronto')::date as sold_on,
                                    g.amount
                                    - coalesce((select sum(p.amount) from public.payments p where p.gift_card_used_id = g.id
                                                 and (p.taken_at at time zone 'America/Toronto')::date <= p_to), 0)
                                    + coalesce((select sum(r.amount) from public.refunds r join public.payments p on p.id = r.payment_id
                                                 where p.gift_card_used_id = g.id and r.method = 'gift_card'
                                                   and (r.refunded_at at time zone 'America/Toronto')::date <= p_to), 0)
                                    - coalesce((select sum(r.amount) from public.refunds r join public.payments p on p.id = r.payment_id
                                                 where p.gift_card_sold_id = g.id
                                                   and (r.refunded_at at time zone 'America/Toronto')::date <= p_to), 0) as bal
                               from public.gift_cards g
                              where (g.sold_at at time zone 'America/Toronto')::date <= p_to) x
                      where x.bal > 0),
      'owing', (select coalesce(jsonb_agg(jsonb_build_object('client_ref', private.client_ref(b.client_id), 'kind', b.kind,
                   'amount', b.amount, 'since', (b.created_at at time zone 'America/Toronto')::date) order by b.created_at), '[]'::jsonb)
                  from public.balances b
                 where b.kind <> 'credit' and (b.created_at at time zone 'America/Toronto')::date <= p_to
                   and (b.status = 'open' or (b.resolved_at is not null and (b.resolved_at at time zone 'America/Toronto')::date > p_to)))),
    'names_hidden', hide
  ) into res;
  return res;
end;
$$;
revoke all on function public.staff_money_report(date, date) from public, anon;
grant execute on function public.staff_money_report(date, date) to authenticated;
