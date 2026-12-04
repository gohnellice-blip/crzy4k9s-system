-- =====================================================================
-- Changing an appointment after it's booked
--
-- Plain English:
--   * Service, length, groomer, pet and notes can be changed from the
--     appointment details. Every change re-checks the schedule rules.
--   * Prices: the system always works out the price. Either groomer can
--     change it, but only on purpose: a reason must be picked, and every
--     price change (by anyone, any way) is saved in price_changes with
--     who, when, old price, new price and why. Ellice reviews the list.
--   * Closing: records the payment(s) and locks in each line's final price.
-- =====================================================================

create table if not exists public.price_changes (
  id                  uuid primary key default gen_random_uuid(),
  appointment_id      uuid references public.appointments (id) on delete cascade,
  appointment_item_id uuid references public.appointment_items (id) on delete set null,
  what                text not null,               -- e.g. "Small Full Service Grooming"
  old_price           numeric(8, 2),
  new_price           numeric(8, 2),
  reason              text not null,
  note                text,
  changed_by          uuid references public.staff (id) on delete set null,
  changed_at          timestamptz not null default now()
);
create index if not exists price_changes_changed_at_idx on public.price_changes (changed_at);
alter table public.price_changes enable row level security;
drop policy if exists "staff: read price changes" on public.price_changes;
create policy "staff: read price changes" on public.price_changes for select to authenticated
  using ((select private.is_staff()));
grant select on public.price_changes to authenticated;
-- No insert/update/delete policy: entries are only written by the system (below), never edited.

-- The reasons a person can pick when they change a price by hand.
create or replace function private.price_reason_ok(p text)
returns boolean language sql immutable as $$
  select p in ('Goodwill', 'Vet staff', 'Trade', 'Care case', 'Fixing a mistake', 'Other')
$$;

-- Every price change on a line is logged, whatever caused it.
create or replace function private.log_price_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.quoted_price is distinct from old.quoted_price or new.final_price is distinct from old.final_price then
    insert into public.price_changes (appointment_id, appointment_item_id, what, old_price, new_price, reason, note, changed_by)
    values (new.appointment_id, new.id, coalesce(new.description, 'Service'),
            coalesce(old.final_price, old.quoted_price), coalesce(new.final_price, new.quoted_price),
            coalesce(nullif(current_setting('crzy.price_reason', true), ''), 'Changed directly (no reason given)'),
            nullif(current_setting('crzy.price_note', true), ''),
            (select auth.uid()));
  end if;
  return new;
end;
$$;
drop trigger if exists appointment_items_log_price on public.appointment_items;
create trigger appointment_items_log_price after update of quoted_price, final_price on public.appointment_items
  for each row execute function private.log_price_change();

-- ---------- helpers ----------
create or replace function private.editable(p_appointment uuid)
returns public.appointments language plpgsql security definer set search_path = '' as $$
declare a public.appointments;
begin
  if not private.is_staff() then raise exception 'Only staff can change appointments.' using errcode = '42501'; end if;
  select * into a from public.appointments where id = p_appointment;
  if a.id is null then raise exception 'That appointment no longer exists.'; end if;
  if a.status <> 'booked' then raise exception 'Only booked appointments can be changed.'; end if;
  return a;
end;
$$;

-- Re-check every groomer on the appointment for a new start/end.
create or replace function private.recheck(p_appointment uuid, p_starts timestamptz, p_ends timestamptz)
returns void language plpgsql security definer set search_path = '' as $$
declare st uuid; cat boolean; cat_cat text;
begin
  select bool_or(p.species = 'cat'), max(s.category) into cat, cat_cat
    from public.appointment_items i
    left join public.pets p on p.id = i.pet_id
    left join public.services s on s.id = i.service_id
   where i.appointment_id = p_appointment;
  if (select allow_overlap from public.appointments where id = p_appointment) then return; end if;
  for st in select staff_id from public.appointment_staff where appointment_id = p_appointment loop
    perform private.check_slot(st, p_starts, p_ends, coalesce(cat_cat, 'groom'), coalesce(cat, false), p_appointment);
  end loop;
end;
$$;

-- ---------- length ----------
create or replace function public.set_appointment_length(p_appointment uuid, p_minutes integer)
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments;
begin
  a := private.editable(p_appointment);
  if p_minutes is null or p_minutes < 5 or p_minutes > 600 then raise exception 'Length must be between 5 minutes and 10 hours.'; end if;
  perform private.recheck(a.id, a.starts_at, a.starts_at + make_interval(mins => p_minutes));
  update public.appointments set ends_at = starts_at + make_interval(mins => p_minutes) where id = a.id;
end;
$$;

-- ---------- service on a line (price recalculated by the system) ----------
create or replace function public.change_item_service(
  p_item uuid, p_service uuid, p_needs_level integer default 0, p_days_late integer default 0)
returns void language plpgsql security definer set search_path = '' as $$
declare i public.appointment_items; a public.appointments; svc public.services; pet public.pets; extra integer;
begin
  select * into i from public.appointment_items where id = p_item;
  if i.id is null then raise exception 'That line no longer exists.'; end if;
  a := private.editable(i.appointment_id);
  select * into svc from public.services where id = p_service and active;
  if svc.id is null then raise exception 'Choose an active service.'; end if;
  select * into pet from public.pets where id = i.pet_id;
  if pet.id is not null and svc.species <> 'any' and svc.species <> pet.species then
    raise exception '% is a % service, and % is a %.', svc.name, svc.species, pet.name, pet.species;
  end if;
  extra := svc.planned_minutes - coalesce(i.planned_minutes, 0);
  perform private.recheck(a.id, a.starts_at, a.ends_at + make_interval(mins => greatest(extra, 0)));
  perform set_config('crzy.price_reason', 'Service changed (system price)', true);
  update public.appointment_items
     set service_id = svc.id, description = svc.name, planned_minutes = svc.planned_minutes,
         quoted_price = public.quote_price(svc.id, coalesce(p_needs_level, 0), coalesce(p_days_late, 0)),
         notes = case when coalesce(p_needs_level, 0) > 0 or coalesce(p_days_late, 0) > 7
                      then concat_ws('; ',
                        case when p_needs_level > 0 then 'Handling level ' || p_needs_level end,
                        case when p_days_late between 8 and 28 then 'Catch-up' when p_days_late > 28 then 'Reset' end)
                 end
   where id = i.id;
  update public.appointments set ends_at = ends_at + make_interval(mins => extra) where id = a.id and extra <> 0
     and ends_at + make_interval(mins => extra) > starts_at;
  perform set_config('crzy.price_reason', '', true);
end;
$$;

-- ---------- add a line (add-on or another pet) ----------
create or replace function public.add_item(
  p_appointment uuid, p_pet uuid, p_service uuid, p_needs_level integer default 0, p_days_late integer default 0)
returns uuid language plpgsql security definer set search_path = '' as $$
declare a public.appointments; svc public.services; pet public.pets; new_id uuid;
begin
  a := private.editable(p_appointment);
  select * into svc from public.services where id = p_service and active;
  if svc.id is null then raise exception 'Choose an active service.'; end if;
  select * into pet from public.pets where id = p_pet and client_id = a.client_id;
  if pet.id is null then raise exception 'Choose one of this client''s pets.'; end if;
  if svc.species <> 'any' and svc.species <> pet.species then
    raise exception '% is a % service, and % is a %.', svc.name, svc.species, pet.name, pet.species;
  end if;
  perform private.recheck(a.id, a.starts_at, a.ends_at + make_interval(mins => svc.planned_minutes));
  insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, planned_minutes)
  values (a.id, pet.id, svc.id, svc.name, public.quote_price(svc.id, coalesce(p_needs_level, 0), coalesce(p_days_late, 0)), svc.planned_minutes)
  returning id into new_id;
  update public.appointments set ends_at = ends_at + make_interval(mins => svc.planned_minutes) where id = a.id;
  return new_id;
end;
$$;

-- ---------- remove a line (never the last one: cancel instead) ----------
create or replace function public.remove_item(p_item uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare i public.appointment_items; a public.appointments;
begin
  select * into i from public.appointment_items where id = p_item;
  if i.id is null then return; end if;
  a := private.editable(i.appointment_id);
  if (select count(*) from public.appointment_items where appointment_id = a.id) <= 1 then
    raise exception 'This is the only service on the appointment. Use Cancel instead.';
  end if;
  insert into public.price_changes (appointment_id, what, old_price, new_price, reason, changed_by)
  values (a.id, coalesce(i.description, 'Service'), i.quoted_price, 0, 'Service removed', (select auth.uid()));
  delete from public.appointment_items where id = i.id;
  if coalesce(i.planned_minutes, 0) > 0 and a.ends_at - make_interval(mins => i.planned_minutes) > a.starts_at then
    update public.appointments set ends_at = ends_at - make_interval(mins => i.planned_minutes) where id = a.id;
  end if;
end;
$$;

-- ---------- price by hand: reason required, always logged ----------
create or replace function public.change_price(p_item uuid, p_new_price numeric, p_reason text, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare i public.appointment_items;
begin
  select * into i from public.appointment_items where id = p_item;
  if i.id is null then raise exception 'That line no longer exists.'; end if;
  perform private.editable(i.appointment_id);
  if p_new_price is null or p_new_price < 0 or p_new_price > 5000 then raise exception 'Enter a price between $0 and $5,000.'; end if;
  if not private.price_reason_ok(p_reason) then raise exception 'Pick a reason for changing the price.'; end if;
  if p_reason = 'Other' and coalesce(btrim(p_note), '') = '' then raise exception 'Add a short note when the reason is "Other".'; end if;
  perform set_config('crzy.price_reason', p_reason, true);
  perform set_config('crzy.price_note', coalesce(p_note, ''), true);
  update public.appointment_items set quoted_price = round(p_new_price, 2) where id = i.id;
  perform set_config('crzy.price_reason', '', true);
  perform set_config('crzy.price_note', '', true);
end;
$$;

-- ---------- groomer(s) ----------
create or replace function public.change_groomers(p_appointment uuid, p_staff uuid[])
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments; st uuid; cat boolean; cat_cat text;
begin
  a := private.editable(p_appointment);
  if coalesce(array_length(p_staff, 1), 0) = 0 then raise exception 'Pick at least one groomer.'; end if;
  if exists (select 1 from unnest(p_staff) x where not exists (select 1 from public.staff s where s.id = x and s.active)) then
    raise exception 'Pick active staff only.';
  end if;
  select bool_or(p.species = 'cat'), max(s.category) into cat, cat_cat
    from public.appointment_items i left join public.pets p on p.id = i.pet_id left join public.services s on s.id = i.service_id
   where i.appointment_id = a.id;
  delete from public.appointment_staff where appointment_id = a.id and staff_id <> all (p_staff);
  foreach st in array p_staff loop
    if not a.allow_overlap then
      perform private.check_slot(st, a.starts_at, a.ends_at, coalesce(cat_cat, 'groom'), coalesce(cat, false), a.id);
    end if;
    insert into public.appointment_staff (appointment_id, staff_id) values (a.id, st) on conflict do nothing;
  end loop;
end;
$$;

-- ---------- pet on a line (must be the same household) ----------
create or replace function public.change_item_pet(p_item uuid, p_pet uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare i public.appointment_items; a public.appointments; pet public.pets; svc public.services;
begin
  select * into i from public.appointment_items where id = p_item;
  if i.id is null then raise exception 'That line no longer exists.'; end if;
  a := private.editable(i.appointment_id);
  select * into pet from public.pets where id = p_pet and client_id = a.client_id;
  if pet.id is null then raise exception 'Choose one of this client''s pets.'; end if;
  select * into svc from public.services where id = i.service_id;
  if svc.id is not null and svc.species <> 'any' and svc.species <> pet.species then
    raise exception '% is a % service, and % is a %. Change the service first.', svc.name, svc.species, pet.name, pet.species;
  end if;
  update public.appointment_items set pet_id = pet.id where id = i.id;
end;
$$;

-- ---------- notes ----------
create or replace function public.set_appointment_notes(p_appointment uuid, p_notes text)
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments;
begin
  a := private.editable(p_appointment);
  update public.appointments set notes = nullif(left(btrim(coalesce(p_notes, '')), 2000), '') where id = a.id;
end;
$$;

-- ---------- close: lock in final prices, then record payment(s) ----------
create or replace function public.close_with_payment(p_appointment uuid, p_payments jsonb)
returns numeric language plpgsql security definer set search_path = '' as $$
begin
  perform private.editable(p_appointment);
  perform set_config('crzy.price_reason', 'Closed (final price locked in)', true);
  update public.appointment_items set final_price = quoted_price
   where appointment_id = p_appointment and final_price is null and quoted_price is not null;
  perform set_config('crzy.price_reason', '', true);
  return public.close_appointment(p_appointment, p_payments);
end;
$$;

-- Locking in the final price isn't a price change; don't list it.
create or replace function private.log_price_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.final_price is not distinct from old.quoted_price and old.final_price is null
     and new.quoted_price is not distinct from old.quoted_price then
    return new;
  end if;
  if new.quoted_price is distinct from old.quoted_price or new.final_price is distinct from old.final_price then
    insert into public.price_changes (appointment_id, appointment_item_id, what, old_price, new_price, reason, note, changed_by)
    values (new.appointment_id, new.id, coalesce(new.description, 'Service'),
            coalesce(old.final_price, old.quoted_price), coalesce(new.final_price, new.quoted_price),
            coalesce(nullif(current_setting('crzy.price_reason', true), ''), 'Changed directly (no reason given)'),
            nullif(current_setting('crzy.price_note', true), ''),
            (select auth.uid()));
  end if;
  return new;
end;
$$;

revoke all on function private.price_reason_ok(text), private.log_price_change(), private.editable(uuid),
  private.recheck(uuid, timestamptz, timestamptz) from public;
revoke all on function public.set_appointment_length(uuid, integer), public.change_item_service(uuid, uuid, integer, integer),
  public.add_item(uuid, uuid, uuid, integer, integer), public.remove_item(uuid), public.change_price(uuid, numeric, text, text),
  public.change_groomers(uuid, uuid[]), public.change_item_pet(uuid, uuid), public.set_appointment_notes(uuid, text),
  public.close_with_payment(uuid, jsonb) from public, anon;
grant execute on function public.set_appointment_length(uuid, integer), public.change_item_service(uuid, uuid, integer, integer),
  public.add_item(uuid, uuid, uuid, integer, integer), public.remove_item(uuid), public.change_price(uuid, numeric, text, text),
  public.change_groomers(uuid, uuid[]), public.change_item_pet(uuid, uuid), public.set_appointment_notes(uuid, text),
  public.close_with_payment(uuid, jsonb) to authenticated;
