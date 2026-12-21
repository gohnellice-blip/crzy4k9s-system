-- Flea check at check-in, and receipts (Ellice, Dec 20: "check for fleas at check in"; "hst number LATER").
-- Plain English:
--   * Flea check (staff only, never shown to clients): on each visit staff tap "No fleas" or "Fleas found".
--     Fleas found puts a hold on the pet: no new visit can be booked for it (online, by text or by staff) until staff
--     tap "Treated: OK to book" on the pet, saying how they know. Online, the family just sees "please call us".
--     Visits already booked stay as they are, for staff to decide. DaySmart imports are never held.
--   * Receipts: a family can open a receipt for any paid visit in Visit history, and staff can open one from the
--     visit. It shows the business name and address, the date, each service and product, HST, fees, tip, total paid
--     and how it was paid. The GST/HST number comes from Settings (business.hst_number); until she types it in,
--     the receipt simply leaves that line out.
-- No prices, fees or texts change. Safe to run twice.

-- 1. Flea check ----------------------------------------------------------------------------------------
alter table public.appointments add column if not exists flea_check_at timestamptz;
alter table public.appointments add column if not exists flea_check_by uuid;
alter table public.appointments add column if not exists fleas_found boolean;
alter table public.pets add column if not exists fleas_found_at timestamptz;
alter table public.pets add column if not exists fleas_cleared_at timestamptz;
alter table public.pets add column if not exists fleas_cleared_how text;
comment on column public.pets.fleas_found_at is 'Staff found fleas (Dec 20). While fleas_cleared_at is empty or older, no new visit can be booked for this pet.';

create or replace function private.flea_hold(p_pet uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select p.fleas_found_at is not null and (p.fleas_cleared_at is null or p.fleas_cleared_at < p.fleas_found_at)
                     from public.pets p where p.id = p_pet), false);
$$;
revoke all on function private.flea_hold(uuid) from public;

-- Staff: record the check on a visit. Found = hold on that pet (or every pet on the visit when none is named).
create or replace function public.staff_flea_check(p_appointment uuid, p_found boolean, p_pet uuid default null)
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments;
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  select * into a from public.appointments where id = p_appointment for update;
  if a.id is null then raise exception 'Visit not found.'; end if;
  if p_found is null then raise exception 'Pick No fleas or Fleas found.'; end if;
  update public.appointments set flea_check_at = now(), flea_check_by = (select auth.uid()), fleas_found = p_found where id = a.id;
  if p_found then
    update public.pets p set fleas_found_at = now()
     where p.id in (select i.pet_id from public.appointment_items i where i.appointment_id = a.id and i.pet_id is not null
                      and (p_pet is null or i.pet_id = p_pet));
    insert into public.pet_care_notes (pet_id, kind, body, author_id, appointment_id)
    select distinct i.pet_id, 'groomer_note', 'Fleas found ' || to_char(now() at time zone 'America/Toronto', 'Mon DD, YYYY') ||
           '. No new bookings until staff confirm treated.', (select auth.uid()), a.id
      from public.appointment_items i where i.appointment_id = a.id and i.pet_id is not null and (p_pet is null or i.pet_id = p_pet);
  end if;
end;
$$;

-- Staff: the pet has been treated (how we know: vet record, the family's word, seen clear).
create or replace function public.staff_fleas_cleared(p_pet uuid, p_how text)
returns void language plpgsql security definer set search_path = '' as $$
declare how text := nullif(btrim(coalesce(p_how, '')), '');
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  if how is null then raise exception 'Say how you know (e.g. vet record, family told us, checked clear).'; end if;
  update public.pets set fleas_cleared_at = now(), fleas_cleared_how = left(how, 200) where id = p_pet and fleas_found_at is not null;
end;
$$;

-- The hold: refuses a new visit line for a held pet on any booking path. Imports are never held.
create or replace function private.flea_hold_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
declare src text; st text;
begin
  if new.pet_id is null or not private.flea_hold(new.pet_id) then return new; end if;
  select a.source, a.status into src, st from public.appointments a where a.id = new.appointment_id;
  if src = 'daysmart' or st not in ('booked', 'requested') then return new; end if;
  raise exception 'FLEAS_HOLD: fleas were found on this pet. Tap "Treated: OK to book" on the pet first.'
    using errcode = 'P0001', hint = 'Please call or text us to book.';
end;
$$;
revoke all on function private.flea_hold_guard() from public;
drop trigger if exists appointment_items_flea_hold on public.appointment_items;
create trigger appointment_items_flea_hold before insert on public.appointment_items
  for each row execute function private.flea_hold_guard();

-- 2. Receipts ------------------------------------------------------------------------------------------
insert into public.app_settings (key, value)
values ('business', jsonb_build_object('name', 'Crzy4k9s & Cats 2', 'address', '45 Grist Mill Rd, Unit 11, Holland Landing, ON',
                                       'phone', '(905) 960-2142', 'hst_number', null))
on conflict (key) do nothing;

create or replace function private.receipt(p_appointment uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare a public.appointments; b jsonb := (select value from public.app_settings where key = 'business');
begin
  select * into a from public.appointments where id = p_appointment;
  if a.id is null or not exists (select 1 from public.payments p where p.appointment_id = a.id) then return null; end if;
  return jsonb_build_object(
    'business', b,
    'date', private.local_date(a.starts_at),
    'items', coalesce((select jsonb_agg(jsonb_build_object('pet', coalesce(pp.name, ''), 'what', coalesce(i.description, s.name, ''),
                                                           'price', coalesce(i.final_price, i.quoted_price, 0)) order by pp.name, i.description)
                         from public.appointment_items i left join public.pets pp on pp.id = i.pet_id
                         left join public.services s on s.id = i.service_id where i.appointment_id = a.id), '[]'::jsonb),
    'services', (select coalesce(sum(services), 0) from public.payments where appointment_id = a.id),
    'products', (select coalesce(sum(products), 0) from public.payments where appointment_id = a.id),
    'fees', (select coalesce(sum(fees), 0) from public.payments where appointment_id = a.id),
    'hst', (select coalesce(sum(hst), 0) from public.payments where appointment_id = a.id),
    'tip', (select coalesce(sum(tip), 0) from public.payments where appointment_id = a.id),
    'paid', (select coalesce(sum(amount), 0) from public.payments where appointment_id = a.id),
    'payments', (select jsonb_agg(jsonb_build_object('method', method, 'amount', amount, 'at', taken_at) order by taken_at)
                   from public.payments where appointment_id = a.id),
    'refunded', (select coalesce(sum(r.amount), 0) from public.refunds r join public.payments p on p.id = r.payment_id
                  where p.appointment_id = a.id),
    'client', (select btrim(coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, '')) from public.clients c where c.id = a.client_id));
end;
$$;
revoke all on function private.receipt(uuid) from public;

-- Client site: only their own visits.
create or replace function public.site_receipt(p jsonb) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p ->> 'code'); appt uuid; r jsonb;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  begin appt := (p ->> 'visit')::uuid; exception when others then return jsonb_build_object('ok', false, 'error', 'notfound'); end;
  if not exists (select 1 from public.appointments a where a.id = appt and a.client_id = c.id and a.status = 'done') then
    return jsonb_build_object('ok', false, 'error', 'notfound');
  end if;
  r := private.receipt(appt);
  if r is null then return jsonb_build_object('ok', false, 'error', 'unpaid'); end if;
  return jsonb_build_object('ok', true, 'receipt', r);
end;
$$;

create or replace function public.staff_receipt(p_appointment uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  return private.receipt(p_appointment);
end;
$$;

-- Staff: save the GST/HST number shown on receipts (blank = leave it off).
create or replace function public.staff_set_hst_number(p_number text) returns void
language plpgsql security definer set search_path = '' as $$
declare n text := nullif(btrim(coalesce(p_number, '')), '');
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  if n is not null and length(n) > 30 then raise exception 'That number looks too long.'; end if;
  update public.app_settings set value = value || jsonb_build_object('hst_number', n) where key = 'business';
end;
$$;

-- Visit history: each visit now carries its id, so the family can open its receipt.
create or replace function public.site_history(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code);
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  return jsonb_build_object('ok', true,
    'visits', coalesce((select jsonb_agg(v order by v ->> 'date' desc) from (
        select jsonb_build_object(
          'id', a.id,
          'date', private.local_date(a.starts_at),
          'items', (select jsonb_agg(jsonb_build_object('pet', coalesce(pp.name, ''), 'service', coalesce(i.description, s.name, ''),
                                                        'price', coalesce(i.final_price, i.quoted_price)) order by pp.name)
                      from public.appointment_items i left join public.pets pp on pp.id = i.pet_id
                      left join public.services s on s.id = i.service_id
                     where i.appointment_id = a.id),
          'paid', (select sum(amount) from public.payments pay where pay.appointment_id = a.id)) as v
          from public.appointments a
         where a.client_id = c.id and a.status = 'done' and a.starts_at > now() - interval '3 years'
         order by a.starts_at desc limit 100) x), '[]'::jsonb),
    'balance', coalesce((select sum(case when kind = 'credit' then -amount else amount end) from public.balances
                          where client_id = c.id and status = 'open'), 0),
    'balanceItems', coalesce((select jsonb_agg(jsonb_build_object(
          'date', private.local_date(b.created_at), 'amount', b.amount,
          'what', case b.kind when 'cancellation_fee' then 'Late cancellation fee' when 'late_fee' then 'Late arrival fee'
                              when 'no_show_fee' then 'Missed appointment fee' when 'credit' then 'Credit' else 'Other' end,
          'reason', coalesce(b.reason, '')) order by b.created_at desc)
        from public.balances b where b.client_id = c.id and b.status = 'open'), '[]'::jsonb));
end;
$$;

revoke all on function public.staff_flea_check(uuid, boolean, uuid), public.staff_fleas_cleared(uuid, text),
  public.site_receipt(jsonb), public.staff_receipt(uuid), public.staff_set_hst_number(text) from public, anon;
grant execute on function public.staff_flea_check(uuid, boolean, uuid), public.staff_fleas_cleared(uuid, text),
  public.staff_receipt(uuid), public.staff_set_hst_number(text) to authenticated;
grant execute on function public.site_receipt(jsonb) to anon, authenticated;
