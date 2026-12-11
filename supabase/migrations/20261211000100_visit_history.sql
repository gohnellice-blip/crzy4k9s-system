-- =====================================================================
-- Paste-in 92: VISIT HISTORY (audit plan, stage 2 — approved Dec 11, 2026)
-- Every move, cancel, no-show and fee on a visit is written down once, with
-- when it happened, how much notice was given, and where it came from.
-- Nothing changes about how booking, moving or cancelling work: this only records.
--   * public.visit_changes: one row per change (staff can read; clients can't)
--   * filled automatically by triggers on appointments and balances
--   * public.staff_change_ours(change, on): "We asked for this" (a move the salon
--     asked for doesn't count against the client)
-- Undo: see the end of this file.
-- =====================================================================

create table if not exists public.visit_changes (
  id             uuid primary key default gen_random_uuid(),
  appointment_id uuid not null references public.appointments (id) on delete cascade,
  client_id      uuid references public.clients (id) on delete cascade,
  kind           text not null check (kind in ('moved', 'cancelled', 'no_show', 'restored', 'fee')),
  at             timestamptz not null default now(),
  old_starts_at  timestamptz,
  new_starts_at  timestamptz,
  notice_hours   numeric,          -- hours between "they told us" and the visit's (old) start
  fee_kind       text,             -- for kind = 'fee': cancellation_fee / no_show_fee / late_fee / other
  fee_amount     numeric,
  fee_status     text,             -- open / waived / paid
  reason         text,
  source         text not null check (source in ('staff', 'client', 'daysmart', 'system')),
  by_staff       uuid references public.staff (id) on delete set null,
  salon_asked    boolean not null default false   -- "We asked for this": never counts against the client
);
create index if not exists visit_changes_appt on public.visit_changes (appointment_id, at);
create index if not exists visit_changes_client on public.visit_changes (client_id, at);
comment on table public.visit_changes is 'History of each visit: moves, cancels, no-shows, fees (paste-in 92). Written by triggers; staff read only.';

alter table public.visit_changes enable row level security;
drop policy if exists "staff: read" on public.visit_changes;
create policy "staff: read" on public.visit_changes for select to authenticated using ((select private.is_staff()));
revoke all on public.visit_changes from anon, authenticated;
grant select on public.visit_changes to authenticated;

-- Where a change came from. Inside security-definer functions current_user is the owner,
-- but the "role" setting still says who is really calling (anon / authenticated / service_role).
create or replace function private.change_source() returns text
language sql stable security definer set search_path = '' as $$
  -- staff and clients first: staff actions also switch texts off at times (late arrival, quiet removal)
  select case
    when private.is_staff() then 'staff'
    when coalesce(current_setting('role', true), '') in ('anon', 'authenticated') then 'client'
    when coalesce(current_setting('app.no_texts', true), '') = 'on' then 'daysmart'   -- the DaySmart refresh (run in the SQL editor)
    else 'system' end
$$;
revoke all on function private.change_source() from public;

create or replace function private.log_visit_change() returns trigger
language plpgsql security definer set search_path = '' as $$
declare src text := private.change_source(); who uuid := case when private.is_staff() then (select auth.uid()) end;
        told timestamptz;
begin
  -- moved: the start time changed while the visit is still booked
  if new.status = 'booked' and old.status = 'booked' and new.starts_at is distinct from old.starts_at then
    insert into public.visit_changes (appointment_id, client_id, kind, old_starts_at, new_starts_at, notice_hours, source, by_staff)
    values (new.id, new.client_id, 'moved', old.starts_at, new.starts_at,
            round(extract(epoch from (old.starts_at - now())) / 3600.0, 1), src, who);
  end if;
  if new.status is distinct from old.status then
    if new.status = 'cancelled' then
      told := coalesce(nullif(current_setting('app.cancel_told_at', true), '')::timestamptz, new.cancelled_at, now());
      insert into public.visit_changes (appointment_id, client_id, kind, old_starts_at, notice_hours, reason, source, by_staff, salon_asked)
      values (new.id, new.client_id, 'cancelled', old.starts_at, round(extract(epoch from (old.starts_at - told)) / 3600.0, 1),
              new.cancel_reason, src, who,
              -- the salon's own cancellations never count against a client
              coalesce(new.cancel_reason, '') like 'Salon closed%' or coalesce(new.cancel_reason, '') = 'Online request declined');
    elsif new.status = 'no_show' then
      insert into public.visit_changes (appointment_id, client_id, kind, old_starts_at, notice_hours, source, by_staff)
      values (new.id, new.client_id, 'no_show', old.starts_at, 0, src, who);
    elsif old.status in ('cancelled', 'no_show') and new.status in ('booked', 'done') then
      insert into public.visit_changes (appointment_id, client_id, kind, new_starts_at, source, by_staff)
      values (new.id, new.client_id, 'restored', new.starts_at, src, who);
    end if;
  end if;
  return null;
end;
$$;
revoke all on function private.log_visit_change() from public;
drop trigger if exists appointments_log_change on public.appointments;
create trigger appointments_log_change after update of starts_at, status on public.appointments
  for each row execute function private.log_visit_change();

create or replace function private.log_fee_change() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.appointment_id is null then return null; end if;
  if tg_op = 'INSERT' or new.status is distinct from old.status or new.amount is distinct from old.amount then
    insert into public.visit_changes (appointment_id, client_id, kind, fee_kind, fee_amount, fee_status, reason, source, by_staff)
    values (new.appointment_id, new.client_id, 'fee', new.kind, new.amount, new.status, new.reason, private.change_source(),
            case when private.is_staff() then (select auth.uid()) end);
  end if;
  return null;
end;
$$;
revoke all on function private.log_fee_change() from public;
drop trigger if exists balances_log_change on public.balances;
create trigger balances_log_change after insert or update of status, amount on public.balances
  for each row execute function private.log_fee_change();

-- "We asked for this": staff mark a move/cancel as the salon's idea (or undo that).
create or replace function public.staff_change_ours(p_change uuid, p_on boolean)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  update public.visit_changes set salon_asked = p_on where id = p_change and kind in ('moved', 'cancelled');
  return found;
end;
$$;
revoke all on function public.staff_change_ours(uuid, boolean) from public, anon;
grant execute on function public.staff_change_ours(uuid, boolean) to authenticated;

-- ---------------------------------------------------------------------
-- UNDO (only if asked): run these lines in a new query.
--   drop trigger if exists appointments_log_change on public.appointments;
--   drop trigger if exists balances_log_change on public.balances;
--   drop function if exists public.staff_change_ours(uuid, boolean);
--   drop function if exists private.log_visit_change();
--   drop function if exists private.log_fee_change();
--   drop function if exists private.change_source();
--   drop table if exists public.visit_changes;
-- ---------------------------------------------------------------------
