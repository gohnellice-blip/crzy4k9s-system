-- =====================================================================
-- A human checks every automatic e-Transfer match (Ellice, Dec 4)
--
-- Plain English:
--   * Every visit the system closes from an e-Transfer stays on
--     "Auto-matched: please check" until Shauntra or Ellice taps
--     "Looks right". Nothing drops off the list on its own.
--   * "Undo" puts everything back exactly as it was: the payment is removed,
--     the visit goes back on "To close", the e-Transfer goes back to
--     "E-Transfers to check", and the name it learned is forgotten.
-- =====================================================================

alter table public.etransfers
  add column if not exists payment_id   uuid references public.payments (id) on delete set null,
  add column if not exists learned_name boolean not null default false,
  add column if not exists reviewed_at  timestamptz,
  add column if not exists reviewed_by  uuid references public.staff (id) on delete set null;

-- Matches made before this change: link their payments so they can be undone too.
update public.etransfers e set payment_id = p.id
  from public.payments p
 where e.status = 'matched' and e.payment_id is null and p.appointment_id = e.appointment_id and p.method = 'etransfer';

-- Remember the payment and whether the name was new, every time a match is made.
create or replace function private.etransfer_link(p_id text)
returns void language plpgsql security definer set search_path = '' as $$
declare e public.etransfers; pay uuid; had boolean;
begin
  select * into e from public.etransfers where id = p_id;
  select id into pay from public.payments where appointment_id = e.appointment_id and method = 'etransfer'
   order by taken_at desc limit 1;
  update public.etransfers set payment_id = pay where id = p_id;
end;
$$;

create or replace function private.etransfer_after_match()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'matched' and old.status is distinct from 'matched' then
    perform private.etransfer_link(new.id);
  end if;
  return new;
end;
$$;
drop trigger if exists etransfers_after_match on public.etransfers;
create trigger etransfers_after_match after update of status on public.etransfers
  for each row execute function private.etransfer_after_match();

-- Note when a match teaches the system a new payer name (so Undo can forget it).
create or replace function private.etransfer_name_learned()
returns trigger language plpgsql security definer set search_path = '' as $$
declare e record;
begin
  if cardinality(new.payer_names) > cardinality(old.payer_names) then
    update public.etransfers set learned_name = true
     where client_id = new.id and status = 'matched' and reviewed_at is null
       and upper(btrim(sender)) = upper(btrim(new.payer_names[cardinality(new.payer_names)]));
  end if;
  return new;
end;
$$;
drop trigger if exists clients_payer_name_learned on public.clients;
create trigger clients_payer_name_learned after update of payer_names on public.clients
  for each row execute function private.etransfer_name_learned();

-- Staff: this automatic match is right.
create or replace function public.staff_etransfer_ok(p_id text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  update public.etransfers set reviewed_at = now(), reviewed_by = (select auth.uid())
   where id = p_id and status = 'matched' and reviewed_at is null;
end;
$$;

-- Staff: this match is wrong. Put everything back.
create or replace function public.staff_etransfer_undo(p_id text)
returns void language plpgsql security definer set search_path = '' as $$
declare e public.etransfers;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into e from public.etransfers where id = p_id;
  if e.id is null or e.status <> 'matched' then raise exception 'not_matched'; end if;
  perform set_config('app.no_texts', 'on', true);
  if e.payment_id is not null then delete from public.payments where id = e.payment_id; end if;
  if e.appointment_id is not null and not exists (select 1 from public.payments where appointment_id = e.appointment_id) then
    perform set_config('crzy.price_reason', 'Closed (final price locked in)', true);
    update public.appointment_items set final_price = null
     where appointment_id = e.appointment_id and final_price is not distinct from quoted_price;
    perform set_config('crzy.price_reason', '', true);
    update public.appointments set status = 'booked' where id = e.appointment_id and status = 'done';
  end if;
  if e.learned_name and e.client_id is not null then
    update public.clients set payer_names = array_remove(payer_names, btrim(e.sender)) where id = e.client_id;
  end if;
  update public.etransfers set status = 'check', appointment_id = null, client_id = null, payment_id = null, tip = null,
         learned_name = false, reviewed_at = null, reviewed_by = null, note = 'Undone by staff: match it by hand'
   where id = e.id;
end;
$$;

-- Staff matches count as already checked (a person chose them).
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
         tip = greatest(round(e.amount - due, 2), 0), note = null,
         reviewed_at = now(), reviewed_by = (select auth.uid()) where id = e.id;
  update public.clients set payer_names = array_append(payer_names, btrim(e.sender))
   where id = a.client_id and not (upper(btrim(e.sender)) in (select upper(btrim(x)) from unnest(payer_names) x));
end;
$$;

revoke all on function private.etransfer_link(text), private.etransfer_after_match(), private.etransfer_name_learned() from public;
revoke all on function public.staff_etransfer_ok(text), public.staff_etransfer_undo(text) from public, anon;
grant execute on function public.staff_etransfer_ok(text), public.staff_etransfer_undo(text) to authenticated;
