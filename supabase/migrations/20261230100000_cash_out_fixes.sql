-- Cash out fixes (Ellice's "Yes, build all four", Dec 30, 2026)
-- 1. e-Transfer matching works again. The live API refuses a DELETE with no WHERE, so every match failed
--    ("DELETE requires a WHERE clause"). It also understands a visit paid in two ways now.
-- 2. staff_undo_cash_out: take back a wrong cash out (within 7 days) and do it again.
-- 3. Split payments need no change here: close_with_payment already takes several.
-- 4. A start date for cash out (app_settings.cash_out_from). DaySmart visits before it stay exactly as they are,
--    off the To cash out list, and e-Transfers never cash them out by themselves.
-- Changes no existing visit, payment, price or text. Safe to run twice.

insert into public.app_settings (key, value) values ('cash_out_from', '"2027-01-04"') on conflict (key) do nothing;

-- True for a DaySmart visit from before the start date: left alone.
create or replace function private.cash_out_on_hold(p_source text, p_starts_at timestamptz)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(p_source = 'daysmart' and private.local_date(p_starts_at)
           < (select nullif(value #>> '{}', '')::date from public.app_settings where key = 'cash_out_from'), false)
$$;
revoke all on function private.cash_out_on_hold(text, timestamptz) from public;

create or replace function public.staff_set_cash_out_from(p_from date)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if p_from is null then raise exception 'date_needed' using hint = 'Pick a date.'; end if;
  insert into public.app_settings (key, value) values ('cash_out_from', to_jsonb(p_from::text))
  on conflict (key) do update set value = excluded.value;
end;
$$;
revoke all on function public.staff_set_cash_out_from(date) from public, anon;
grant execute on function public.staff_set_cash_out_from(date) to authenticated;

create or replace function private.etransfer_match(p_id text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare e public.etransfers; n int; clients_n int; pick record; short record;
begin
  select * into e from public.etransfers where id = p_id;
  if e.id is null or e.status <> 'check' then return false; end if;
  perform set_config('client_min_messages', 'warning', true);
  create temp table if not exists etr_c (appointment_id uuid, client_id uuid, starts_at timestamptz, due numeric, payment_id uuid) on commit drop;

  -- 1. Confirm mode: a visit staff already closed as e-Transfer, not yet confirmed by an email.
  delete from etr_c where true;
  insert into etr_c
  select a.id, a.client_id, a.starts_at,
         -- paid in two ways: the email is for the e-Transfer part, not the whole bill
         case when (select count(*) from public.payments x where x.appointment_id = a.id) > 1 then p.amount else private.visit_due(a.id) end, p.id
    from public.payments p join public.appointments a on a.id = p.appointment_id
   where p.method = 'etransfer' and p.verified_at is null
     and not exists (select 1 from public.etransfers x where x.payment_id = p.id)
     and a.starts_at > e.received_at - interval '30 days' and a.starts_at < e.received_at + interval '1 day'
     and private.etransfer_name_fits(e.sender, a.client_id);
  -- (keep any that don't fit the amount aside, to explain a mismatch)
  select * into short from etr_c where not (e.amount between due - 1 and due * 1.45 + 5) order by starts_at desc limit 1;
  delete from etr_c where not (e.amount between due - 1 and due * 1.45 + 5) or due <= 0;
  select count(*), count(distinct client_id) into n, clients_n from etr_c;
  if n > 0 and clients_n = 1 then
    select * into pick from etr_c order by starts_at desc limit 1;
    update public.payments
       set note = concat_ws(' · ', nullif(note, ''), 'Confirmed by Interac e-Transfer from ' || e.sender
                  || case when amount is distinct from e.amount then ' (recorded $' || to_char(amount, 'FM9990.00') || ', received $' || to_char(e.amount, 'FM9990.00') || ')' else '' end),
           amount = e.amount, verified_at = now()
     where id = pick.payment_id;
    update public.etransfers set status = 'confirmed', appointment_id = pick.appointment_id, client_id = pick.client_id,
           payment_id = pick.payment_id, tip = greatest(round(e.amount - pick.due, 2), 0), note = null,
           reviewed_at = now()
     where id = e.id;
    return true;
  end if;

  -- 2. An open visit (not closed yet): close it, and a person checks the match.
  delete from etr_c where true;
  insert into etr_c
  select a.id, a.client_id, a.starts_at, private.visit_due(a.id), null
    from public.appointments a
   where a.status in ('booked', 'done')
     and a.ends_at < e.received_at + interval '1 day'
     and a.starts_at > e.received_at - interval '30 days'
     and not exists (select 1 from public.payments p where p.appointment_id = a.id)
     and not private.cash_out_on_hold(a.source, a.starts_at)
     and private.etransfer_name_fits(e.sender, a.client_id);
  delete from etr_c where not (e.amount between due - 1 and due * 1.45 + 5) or due <= 0;
  select count(*), count(distinct client_id) into n, clients_n from etr_c;
  if n = 0 or clients_n <> 1 then
    update public.etransfers set note = case
        when short.appointment_id is not null then
          'Doesn''t match: the visit on ' || to_char(short.starts_at at time zone 'America/Toronto', 'Mon DD')
          || ' was closed as e-Transfer for $' || to_char(short.due, 'FM9990.00') || ' with tax'
        when n = 0 then 'No open visit with this name and amount'
        else 'More than one client could match' end
     where id = e.id;
    return false;
  end if;
  select * into pick from etr_c order by (starts_at <= e.received_at) desc, starts_at desc limit 1;
  perform private.close_paid(pick.appointment_id, e.amount, 'etransfer', e.received_at,
    'Auto: Interac e-Transfer from ' || e.sender
    || case when e.amount - pick.due > 0.5 then ' (includes $' || to_char(e.amount - pick.due, 'FM9990.00') || ' tip)' else '' end);
  update public.etransfers set status = 'matched', appointment_id = pick.appointment_id, client_id = pick.client_id,
         tip = greatest(round(e.amount - pick.due, 2), 0), note = null
   where id = e.id;
  update public.payments set verified_at = now()
   where id = (select payment_id from public.etransfers where id = e.id);
  update public.clients set payer_names = array_append(payer_names, btrim(e.sender))
   where id = pick.client_id and not (upper(btrim(e.sender)) in (select upper(btrim(x)) from unnest(payer_names) x));
  return true;
end;
$$;

-- History can say "Cash out undone".
alter table public.visit_changes drop constraint if exists visit_changes_kind_check;
alter table public.visit_changes add constraint visit_changes_kind_check
  check (kind in ('moved', 'cancelled', 'no_show', 'restored', 'fee', 'cash_out_undone'));

-- Take back a cash out: the visit is open again, exactly as before it. Nothing is texted.
create or replace function public.staff_undo_cash_out(p_appointment uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments; n int; closed_at timestamptz; said text;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into a from public.appointments where id = p_appointment for update;
  if a.id is null or a.status <> 'done' then
    raise exception 'not_cashed_out' using hint = 'This visit isn''t cashed out.';
  end if;
  select count(*), max(taken_at),
         string_agg('$' || to_char(amount, 'FM9999990.00') || ' ' || case method when 'etransfer' then 'e-Transfer' when 'gift_card' then 'gift card' else method end, ' + ' order by amount desc)
    into n, closed_at, said from public.payments where appointment_id = a.id;
  -- A free goodwill visit has no payment; its goodwill record shows it was cashed out here.
  if n = 0 then
    if not exists (select 1 from public.goodwill where appointment_id = a.id) then
      raise exception 'not_cashed_out_here' using hint = 'This visit has no payment recorded here, so there is nothing to undo.';
    end if;
    closed_at := a.starts_at; said := 'free goodwill visit';
  end if;
  if closed_at < now() - interval '7 days' then
    raise exception 'too_late' using hint = 'Only cash outs from the last 7 days can be undone. Older ones need a refund.';
  end if;
  if exists (select 1 from public.refunds r join public.payments p on p.id = r.payment_id where p.appointment_id = a.id) then
    raise exception 'has_refund' using hint = 'This visit has a refund on it. Undo the refund first (Reports, Payments).';
  end if;
  if exists (select 1 from public.balances where unpaid_of = a.id and status in ('paid', 'applied')) then
    raise exception 'rest_paid' using hint = 'The unpaid part of this visit has already been paid, so it can''t be undone.';
  end if;

  perform set_config('app.no_texts', 'on', true);
  -- A payer name learned only from this match is forgotten, like Undo on an automatic match.
  update public.clients c set payer_names = array_remove(c.payer_names, btrim(e.sender))
    from public.etransfers e where e.appointment_id = a.id and e.learned_name and e.client_id = c.id;
  -- e-Transfers go back to "to check", to be matched by hand (never guessed again by themselves).
  update public.etransfers set status = 'check', appointment_id = null, client_id = null, payment_id = null, tip = null,
         learned_name = false, reviewed_at = null, reviewed_by = null, note = 'Undone by staff: match it by hand'
   where status in ('matched', 'confirmed')
     and (appointment_id = a.id or payment_id in (select id from public.payments where appointment_id = a.id));
  delete from public.payments where appointment_id = a.id;           -- a gift card gets its money back with this
  delete from public.goodwill where appointment_id = a.id;
  delete from public.balances where unpaid_of = a.id;                -- the "left owing" part of this cash out
  update public.balances set status = 'open', applied_to = null, resolved_at = null, resolved_by = null
   where applied_to = a.id and status = 'applied';                   -- fees that were on this bill are owing again
  perform set_config('crzy.price_reason', 'Cash out undone', true);
  update public.appointment_items set final_price = null
   where appointment_id = a.id and final_price is not distinct from quoted_price;
  perform set_config('crzy.price_reason', '', true);
  update public.appointments set status = 'booked' where id = a.id;
  -- salon_asked: our own correction never counts against the client.
  insert into public.visit_changes (appointment_id, client_id, kind, reason, source, by_staff, salon_asked)
  values (a.id, a.client_id, 'cash_out_undone', said, 'staff', (select auth.uid()), true);
  perform set_config('app.no_texts', '', true);
end;
$$;
revoke all on function public.staff_undo_cash_out(uuid) from public, anon;
grant execute on function public.staff_undo_cash_out(uuid) to authenticated;

-- Undo steps: restore private.etransfer_match from 20261204003400_etransfer_confirm.sql (with "where true" on its two
-- bare deletes); drop function public.staff_undo_cash_out(uuid), public.staff_set_cash_out_from(date),
-- private.cash_out_on_hold(text, timestamptz); delete from public.app_settings where key = 'cash_out_from';
