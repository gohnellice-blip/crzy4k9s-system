-- =====================================================================
-- Confirm mode: Interac emails double-check the e-Transfers you record
-- yourself at pickup (Ellice, Dec 4)
--
-- Plain English:
--   * You cash out normally. If a client pays by e-Transfer, you close the
--     visit and tap E-Transfer, as always.
--   * When the Interac email arrives, the system finds that visit (same
--     client name, within 30 days, amount covers the total with tax; tips
--     are fine) and marks it ✓ Confirmed. The payment is updated to what
--     actually arrived, and the tip is noted. No review needed: you closed it.
--   * Doesn't match: the name fits a visit you closed as e-Transfer but the
--     amount is short or way over → it waits on "E-Transfers to check" and
--     says why.
--   * Never arrived: a visit you closed as e-Transfer with no email after
--     7 days goes on "🔔 E-Transfers not received". Tap "Found it / paid"
--     or "Still owed" (moves it to the client's balance for the next visit).
--   * Counts from the last 30 days show how often your cash-out and the
--     emails agree.
-- =====================================================================

alter table public.etransfers drop constraint if exists etransfers_status_check;
alter table public.etransfers add constraint etransfers_status_check
  check (status in ('matched', 'confirmed', 'check', 'ignored'));

alter table public.payments add column if not exists verified_at timestamptz;

-- "Never arrived" only counts payments recorded from now on (not the backlog).
insert into private.settings (key, value) values ('etransfer_confirm_since', now()::text)
on conflict (key) do nothing;

-- Does this e-Transfer's sender look like this client?
create or replace function private.etransfer_name_fits(p_sender text, p_client uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.clients cl
     where cl.id = p_client
       and (upper(btrim(p_sender)) in (select upper(btrim(x)) from unnest(cl.payer_names) x)
            or exists (select 1 from regexp_split_to_table(upper(coalesce(cl.last_name, '')), '[^A-Z]+') t
                        where length(t) >= 3
                          and (' ' || upper(regexp_replace(p_sender, '[^A-Za-z]+', ' ', 'g')) || ' ') like '% ' || t || ' %')))
$$;

create or replace function private.etransfer_match(p_id text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare e public.etransfers; n int; clients_n int; pick record; short record;
begin
  select * into e from public.etransfers where id = p_id;
  if e.id is null or e.status <> 'check' then return false; end if;
  perform set_config('client_min_messages', 'warning', true);
  create temp table if not exists etr_c (appointment_id uuid, client_id uuid, starts_at timestamptz, due numeric, payment_id uuid) on commit drop;

  -- 1. Confirm mode: a visit staff already closed as e-Transfer, not yet confirmed by an email.
  delete from etr_c;
  insert into etr_c
  select a.id, a.client_id, a.starts_at, private.visit_due(a.id), p.id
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
  delete from etr_c;
  insert into etr_c
  select a.id, a.client_id, a.starts_at, private.visit_due(a.id), null
    from public.appointments a
   where a.status in ('booked', 'done')
     and a.ends_at < e.received_at + interval '1 day'
     and a.starts_at > e.received_at - interval '30 days'
     and not exists (select 1 from public.payments p where p.appointment_id = a.id)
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

-- Visits closed as e-Transfer with no email after 7 days (from when confirm mode started).
create or replace view public.etransfers_not_received
with (security_invoker = true) as
  select p.id as payment_id, p.appointment_id, p.client_id, p.amount, p.taken_at, a.starts_at,
         c.first_name, c.last_name
    from public.payments p
    join public.appointments a on a.id = p.appointment_id
    join public.clients c on c.id = p.client_id
   where p.method = 'etransfer' and p.verified_at is null
     and p.taken_at < now() - interval '7 days'
     and p.taken_at >= (select value::timestamptz from private.settings where key = 'etransfer_confirm_since')
     and not exists (select 1 from public.etransfers x where x.payment_id = p.id);
revoke all on public.etransfers_not_received from anon;
grant select on public.etransfers_not_received to authenticated;

-- Staff: "Found it / paid another way".
create or replace function public.staff_etransfer_found(p_payment uuid, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  update public.payments set verified_at = now(),
         note = concat_ws(' · ', nullif(note, ''), coalesce(nullif(btrim(p_note), ''), 'Checked by staff: received'))
   where id = p_payment and method = 'etransfer' and verified_at is null;
end;
$$;

-- Staff: "Still owed": the payment never came. Remove it and put the amount on the client's balance.
create or replace function public.staff_etransfer_still_owed(p_payment uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare p public.payments;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into p from public.payments where id = p_payment and method = 'etransfer' and verified_at is null;
  if p.id is null then raise exception 'not_found'; end if;
  insert into public.balances (client_id, appointment_id, kind, amount, reason, created_by)
  values (p.client_id, p.appointment_id, 'other', p.amount,
          'E-Transfer for the visit on ' || to_char((select starts_at from public.appointments where id = p.appointment_id) at time zone 'America/Toronto', 'Mon DD, YYYY')
          || ' never arrived', (select auth.uid()));
  delete from public.payments where id = p.id;
end;
$$;

-- How well your cash-out and the emails agree (last 30 days).
create or replace function public.staff_etransfer_scorecard()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return jsonb_build_object(
    'confirmed', (select count(*) from public.etransfers where status = 'confirmed' and received_at > now() - interval '30 days'),
    'auto_closed', (select count(*) from public.etransfers where status = 'matched' and received_at > now() - interval '30 days'),
    'mismatch', (select count(*) from public.etransfers where status = 'check' and note like 'Doesn''t match%' and received_at > now() - interval '30 days'),
    'not_received', (select count(*) from public.etransfers_not_received));
end;
$$;

revoke all on function private.etransfer_name_fits(text, uuid) from public;
revoke all on function public.staff_etransfer_found(uuid, text), public.staff_etransfer_still_owed(uuid),
  public.staff_etransfer_scorecard() from public, anon;
grant execute on function public.staff_etransfer_found(uuid, text), public.staff_etransfer_still_owed(uuid),
  public.staff_etransfer_scorecard() to authenticated;
