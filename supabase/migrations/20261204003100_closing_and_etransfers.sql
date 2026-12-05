-- =====================================================================
-- Closing out visits: e-Transfers close themselves, a "To close" list,
-- a 6 pm nudge, and a clean-up path for the DaySmart backlog (Ellice, Dec 4)
--
-- Plain English:
--   * E-Transfers: a small script in the crzy4k9s Gmail sends each Interac
--     notification (date, amount, sender's name) here. The system finds the
--     visit it pays for (same last name or a name the client has paid from
--     before, within 30 days, amount covers the total with tax; tips are
--     fine, up to about 45% over) and closes it as paid by e-Transfer.
--     Anything unclear waits on "E-Transfers to check". Nothing is guessed.
--   * Only the e-Transfer's date, amount and sender name are stored. The
--     script needs a secret (kept in the private schema, never in GitHub).
--   * A visit that happened but isn't closed still counts as a visit for
--     catch-up / reset timing (before, only closed visits counted).
--   * Staff: match or ignore an e-Transfer, mark a stale visit "didn't
--     happen" (no fee, no text), or close old DaySmart visits in one go.
--   * Every day at 6 pm: a note to each groomer listing today's visits that
--     still aren't closed.
-- =====================================================================

-- ---------- private settings (not reachable through the website API) ----------
create table if not exists private.settings (key text primary key, value text not null);
revoke all on private.settings from public;
insert into private.settings (key, value)
values ('etransfer_secret', md5(random()::text || clock_timestamp()::text) || md5(random()::text || clock_timestamp()::text))
on conflict (key) do nothing;

-- ---------- names a client pays from (e.g. a partner) ----------
alter table public.clients add column if not exists payer_names text[] not null default '{}';

-- ---------- e-Transfers received ----------
create table if not exists public.etransfers (
  id             text primary key,               -- the Gmail message id (stops duplicates)
  received_at    timestamptz not null,
  amount         numeric(8, 2) not null check (amount > 0),
  sender         text not null,
  status         text not null default 'check' check (status in ('matched', 'check', 'ignored')),
  appointment_id uuid references public.appointments (id) on delete set null,
  client_id      uuid references public.clients (id) on delete set null,
  tip            numeric(8, 2),
  note           text,
  created_at     timestamptz not null default now()
);
create index if not exists etransfers_status_idx on public.etransfers (status, received_at);
alter table public.etransfers enable row level security;
drop policy if exists "staff: full access" on public.etransfers;
create policy "staff: full access" on public.etransfers for all to authenticated
  using ((select private.is_staff())) with check ((select private.is_staff()));
grant select, insert, update, delete on public.etransfers to authenticated;
revoke all on public.etransfers from anon;

-- ---------- a visit that happened counts, even if it isn't closed yet ----------
create or replace function private.days_late_for(p_pet uuid, p_day date)
returns integer language sql stable security definer set search_path = '' as $$
  select greatest(0, coalesce(p_day - (max(private.local_date(a.starts_at)) + 42), 0))::integer
    from public.appointments a join public.appointment_items i on i.appointment_id = a.id
   where i.pet_id = p_pet and (a.status = 'done' or (a.status = 'booked' and a.ends_at < now()))
     and private.local_date(a.starts_at) <= p_day
$$;

-- What a visit comes to with tax (what the client is asked to pay).
create or replace function private.visit_due(p_appointment uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select round(private.appointment_total(p_appointment) * 1.13, 2)
$$;

-- Close a visit as paid (used by the e-Transfer matcher and staff matching).
create or replace function private.close_paid(p_appointment uuid, p_amount numeric, p_method text, p_at timestamptz, p_note text)
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments;
begin
  select * into a from public.appointments where id = p_appointment;
  if a.id is null or a.status not in ('booked', 'done') then raise exception 'not_closable'; end if;
  perform set_config('app.no_texts', 'on', true);               -- closing never texts the client
  perform set_config('crzy.price_reason', 'Closed (final price locked in)', true);
  update public.appointment_items set final_price = quoted_price
   where appointment_id = a.id and final_price is null and quoted_price is not null;
  perform set_config('crzy.price_reason', '', true);
  update public.appointments set status = 'done' where id = a.id and status = 'booked';
  insert into public.payments (appointment_id, client_id, amount, method, taken_by, taken_at, note)
  values (a.id, a.client_id, p_amount, p_method, (select auth.uid()), coalesce(p_at, now()), p_note);
end;
$$;

-- Try to match one e-Transfer to the visit it pays for. Returns true if it closed one.
create or replace function private.etransfer_match(p_id text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare e public.etransfers; s text; n int; clients_n int; pick record;
begin
  select * into e from public.etransfers where id = p_id;
  if e.id is null or e.status <> 'check' then return false; end if;
  s := ' ' || upper(regexp_replace(e.sender, '[^A-Za-z]+', ' ', 'g')) || ' ';
  perform set_config('client_min_messages', 'warning', true);
  create temp table if not exists etr_c (appointment_id uuid, client_id uuid, starts_at timestamptz, due numeric) on commit drop;
  delete from etr_c;
  insert into etr_c
  select a.id, a.client_id, a.starts_at, private.visit_due(a.id)
    from public.appointments a join public.clients cl on cl.id = a.client_id
   where a.status in ('booked', 'done')
     and a.ends_at < e.received_at + interval '1 day'
     and a.starts_at > e.received_at - interval '30 days'
     and not exists (select 1 from public.payments p where p.appointment_id = a.id)
     and (upper(btrim(e.sender)) in (select upper(btrim(x)) from unnest(cl.payer_names) x)
          or exists (select 1 from regexp_split_to_table(upper(coalesce(cl.last_name, '')), '[^A-Z]+') t
                      where length(t) >= 3 and s like '% ' || t || ' %'));
  delete from etr_c where not (e.amount between due - 1 and due * 1.45 + 5) or due <= 0;
  select count(*), count(distinct client_id) into n, clients_n from etr_c;
  if n = 0 or clients_n <> 1 then
    update public.etransfers set note = case when n = 0 then 'No open visit with this name and amount' else 'More than one client could match' end
     where id = e.id;
    return false;
  end if;
  -- One client: the most recent open visit before the e-Transfer.
  select * into pick from etr_c order by (starts_at <= e.received_at) desc, starts_at desc limit 1;
  perform private.close_paid(pick.appointment_id, e.amount, 'etransfer', e.received_at,
    'Auto: Interac e-Transfer from ' || e.sender
    || case when e.amount - pick.due > 0.5 then ' (includes $' || to_char(e.amount - pick.due, 'FM9990.00') || ' tip)' else '' end);
  update public.etransfers set status = 'matched', appointment_id = pick.appointment_id, client_id = pick.client_id,
         tip = greatest(round(e.amount - pick.due, 2), 0), note = null
   where id = e.id;
  update public.clients set payer_names = array_append(payer_names, btrim(e.sender))
   where id = pick.client_id and not (upper(btrim(e.sender)) in (select upper(btrim(x)) from unnest(payer_names) x));
  return true;
end;
$$;

-- Called by the Gmail script. p_items: [{"id": "...", "at": "2026-12-02T12:35:51Z", "amount": 200.79, "sender": "JANE Q PUBLIC"}]
create or replace function public.etransfers_incoming(p_secret text, p_items jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare it jsonb; added int := 0; matched int := 0; ok boolean;
begin
  if p_secret is null or p_secret is distinct from (select value from private.settings where key = 'etransfer_secret') then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) > 500 then raise exception 'bad_items'; end if;
  for it in select * from jsonb_array_elements(p_items) loop
    ok := false;
    begin
      insert into public.etransfers (id, received_at, amount, sender)
      values (left(it ->> 'id', 80), (it ->> 'at')::timestamptz, (it ->> 'amount')::numeric, left(btrim(it ->> 'sender'), 120))
      on conflict (id) do nothing;
      ok := found;
    exception when others then ok := false;   -- one odd email never stops the rest
    end;
    if ok then
      added := added + 1;
      begin
        if private.etransfer_match(left(it ->> 'id', 80)) then matched := matched + 1; end if;
      exception when others then
        update public.etransfers set note = 'Could not match automatically: ' || left(sqlerrm, 100) where id = left(it ->> 'id', 80);
      end;
    end if;
  end loop;
  return jsonb_build_object('received', jsonb_array_length(p_items), 'new', added, 'matched', matched);
end;
$$;

-- Staff: this e-Transfer pays this visit (remembers the sender's name for next time).
create or replace function public.staff_etransfer_assign(p_id text, p_appointment uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare e public.etransfers; a public.appointments; due numeric;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into e from public.etransfers where id = p_id;
  select * into a from public.appointments where id = p_appointment;
  if e.id is null or a.id is null then raise exception 'not_found'; end if;
  if e.status = 'matched' then raise exception 'already_matched'; end if;
  due := private.visit_due(a.id);
  perform private.close_paid(a.id, e.amount, 'etransfer', e.received_at,
    'Interac e-Transfer from ' || e.sender || ' (matched by staff)');
  update public.etransfers set status = 'matched', appointment_id = a.id, client_id = a.client_id,
         tip = greatest(round(e.amount - due, 2), 0), note = null where id = e.id;
  update public.clients set payer_names = array_append(payer_names, btrim(e.sender))
   where id = a.client_id and not (upper(btrim(e.sender)) in (select upper(btrim(x)) from unnest(payer_names) x));
end;
$$;

-- Staff: not a payment for a visit (deposit, product, refund ...).
create or replace function public.staff_etransfer_ignore(p_id text, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  update public.etransfers set status = 'ignored', note = coalesce(nullif(btrim(p_note), ''), 'Not for a visit')
   where id = p_id and status = 'check';
end;
$$;

-- Staff: a visit on the "To close" list that never happened. No fee, no text.
create or replace function public.staff_didnt_happen(p_appointment uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  perform set_config('app.no_texts', 'on', true);
  update public.appointments set status = 'cancelled', cancelled_at = now(),
         cancel_reason = 'Didn''t happen (cleaned up from the To close list)'
   where id = p_appointment and status = 'booked' and ends_at < now();
  if not found then raise exception 'not_closable' using hint = 'Only past visits that are still open.'; end if;
end;
$$;

-- Staff: close every old DaySmart visit before a date as paid outside the new system.
-- (For the backlog: card and cash payments DaySmart never recorded.)
create or replace function public.staff_close_backlog(p_before date)
returns integer language plpgsql security definer set search_path = '' as $$
declare r record; n int := 0;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if p_before > private.local_date(now()) - 6 then raise exception 'too_recent' using hint = 'Pick a date at least a week ago.'; end if;
  for r in select a.id from public.appointments a
            where a.source = 'daysmart' and a.status = 'booked' and private.local_date(a.starts_at) < p_before
              and not exists (select 1 from public.payments p where p.appointment_id = a.id) loop
    perform private.close_paid(r.id, private.visit_due(r.id), 'other', null,
      'Backlog clean-up: paid before the new system (DaySmart ticket never closed; method not recorded)');
    n := n + 1;
  end loop;
  return n;
end;
$$;

-- 6 pm: tell each groomer what's still open from today.
create or replace function private.closing_nudge()
returns void language plpgsql security definer set search_path = '' as $$
declare r record;
begin
  for r in
    select s.staff_id, count(distinct a.id) as n,
           string_agg(distinct coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, ''), ', ') as who
      from public.appointments a
      join public.appointment_staff s on s.appointment_id = a.id
      join public.clients c on c.id = a.client_id
     where a.status = 'booked' and a.ends_at < now()
       and private.local_date(a.starts_at) = private.local_date(now())
       and a.client_id not in (select personal_client_id from public.staff where personal_client_id is not null)
     group by s.staff_id
  loop
    insert into public.staff_notes (author_id, to_id, body)
    values (null, r.staff_id, left('🧾 ' || r.n || ' visit' || case when r.n = 1 then '' else 's' end
      || ' from today still not closed: ' || r.who || '. Tap "To close" at the top of the List.', 500));
  end loop;
end;
$$;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'closing-nudge-6pm';
    perform cron.schedule('closing-nudge-6pm', '0 23 * * *', 'select private.closing_nudge();');  -- 6 pm EST / 7 pm EDT
  end if;
end $$;

revoke all on function private.visit_due(uuid), private.close_paid(uuid, numeric, text, timestamptz, text),
  private.etransfer_match(text), private.closing_nudge() from public;
revoke all on function public.etransfers_incoming(text, jsonb) from public;
grant execute on function public.etransfers_incoming(text, jsonb) to anon, authenticated;
revoke all on function public.staff_etransfer_assign(text, uuid), public.staff_etransfer_ignore(text, text),
  public.staff_didnt_happen(uuid), public.staff_close_backlog(date) from public, anon;
grant execute on function public.staff_etransfer_assign(text, uuid), public.staff_etransfer_ignore(text, text),
  public.staff_didnt_happen(uuid), public.staff_close_backlog(date) to authenticated;
