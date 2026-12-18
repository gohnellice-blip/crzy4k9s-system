-- =====================================================================
-- Add-ons clients can choose (SH-27 step 2, Dec 18). Ellice, Dec 18: "use your best recs, tell me
-- what you decided, implemented, and why"; anything that affects time or labour needs an approval step.
--
-- Plain English (the rules themselves live in the private project docs):
--   * New setting "client_add_ons", OFF when this is merged. While it is off, clients see nothing new.
--   * Two kinds of add-on on a visit that is already booked:
--       ADD NOW   (no real extra time): goes on the visit the moment the client taps it. They see the
--                 price first, and their agreed estimate moves with it (they chose it themselves).
--       ASK FIRST (time or labour): the client asks. Nothing changes on the visit until staff answer
--                 Yes (it goes on, at the menu price) or "Not this visit" with an optional short reason.
--   * Add now works until the visit starts. Ask first closes 48 hours before the visit.
--   * Booking itself (site_book) is not touched. Add-ons are a separate step on an existing visit.
--   * Spa Upgrade already includes the balm application and breath spray, so those are not offered
--     with it, and are taken off (with their price) if a client adds Spa Upgrade after them.
--   * Three NEW menu lines (they show on the public menu once merged):
--       Nose and Paw Balm Application  $8   (add now)
--       Fancy Accessory                $10  (add now)
--       Extra Deshedding               $25  (ask first; with a bath or groom only)
--   * No text or email is sent by this change. No existing price changes.
-- Adds only. Safe to run twice.
--
-- Undo (by hand, only if needed): update public.app_settings set value = 'false' where key = 'client_add_ons';
--   update public.services set active = false where name in ('Nose and Paw Balm Application', 'Fancy Accessory', 'Extra Deshedding');
--   then drop the functions below and the visit_add_ons table; the three services columns can stay.
-- =====================================================================

insert into public.app_settings (key, value) values ('client_add_ons', 'false') on conflict (key) do nothing;

alter table public.services add column if not exists add_on_mode text check (add_on_mode in ('now', 'ask'));
alter table public.services add column if not exists add_on_needs_bath boolean not null default false;
alter table public.services add column if not exists add_on_in_spa boolean not null default false;
comment on column public.services.add_on_mode is 'Clients can add this to a booked visit: now = straight away, ask = staff answer first. Null = staff only.';
comment on column public.services.add_on_needs_bath is 'Only offered when that pet has a groom or bath on the visit.';
comment on column public.services.add_on_in_spa is 'Already part of Spa Upgrade, so not offered with it.';

insert into public.services (name, category, species, base_price, size_label, sort_order, online_bookable, planned_minutes, can_add_on, notes)
select v.name, 'add_on', 'any', v.price, 'Any', v.sort, true, v.mins, true, v.notes
  from (values
    ('Nose and Paw Balm Application', 8::numeric, 414, 5,  'Add-on only. Included in Spa Upgrade.'),
    ('Fancy Accessory',               10,         415, 2,  'Add-on only.'),
    ('Extra Deshedding',              25,         416, 15, 'Add-on only, with a bath or groom. Staff answer first.')
  ) as v(name, price, sort, mins, notes)
 where not exists (select 1 from public.services s where s.name = v.name);

update public.services set add_on_mode = 'now' where add_on_mode is null and active
   and name in ('Spa Upgrade', 'Triple Oil Application', 'Breath Spray', 'Nail Grinding',
                'Nose and Paw Balm Application', 'Fancy Accessory', 'Themed Photo Package (take home)');
update public.services set add_on_mode = 'ask' where add_on_mode is null and active
   and name in ('Extra Deshedding', 'Brushing / Combing', 'Feline Brushing / Combing', 'Small Area Matting Removal',
                'Feline Small Area Matting Removal', 'Eye Trim', 'Impawfect Paw Tidy', 'Sanitary Trim');
update public.services set add_on_needs_bath = true where name in ('Spa Upgrade', 'Extra Deshedding');
update public.services set add_on_in_spa = true where name in ('Nose and Paw Balm Application', 'Breath Spray');

-- Every add-on a client added or asked for, and what became of it.
create table if not exists public.visit_add_ons (
  id             uuid primary key default gen_random_uuid(),
  appointment_id uuid not null references public.appointments (id) on delete cascade,
  client_id      uuid not null references public.clients (id) on delete cascade,
  pet_id         uuid references public.pets (id) on delete set null,
  service_id     uuid not null references public.services (id) on delete restrict,
  item_id        uuid references public.appointment_items (id) on delete set null,   -- the line on the visit, once it is on
  mode           text not null check (mode in ('now', 'ask')),
  status         text not null check (status in ('added', 'asked', 'declined', 'removed', 'withdrawn')),
  price          numeric(8, 2) not null check (price >= 0),
  asked_at       timestamptz not null default now(),
  answered_at    timestamptz,
  answered_by    uuid references public.staff (id) on delete set null,
  staff_note     text check (staff_note is null or length(staff_note) <= 200)
);
create index if not exists visit_add_ons_appt_idx on public.visit_add_ons (appointment_id);
create index if not exists visit_add_ons_client_idx on public.visit_add_ons (client_id);
create index if not exists visit_add_ons_pet_idx on public.visit_add_ons (pet_id);
create index if not exists visit_add_ons_service_idx on public.visit_add_ons (service_id);
create index if not exists visit_add_ons_item_idx on public.visit_add_ons (item_id);
create index if not exists visit_add_ons_answered_by_idx on public.visit_add_ons (answered_by);
create index if not exists visit_add_ons_asked_idx on public.visit_add_ons (status) where status = 'asked';
alter table public.visit_add_ons enable row level security;
revoke all on table public.visit_add_ons from anon, authenticated;
grant select on table public.visit_add_ons to authenticated;
drop policy if exists "staff: read" on public.visit_add_ons;
create policy "staff: read" on public.visit_add_ons for select to authenticated using ((select private.is_staff()));
drop trigger if exists visit_add_ons_redirect_client on public.visit_add_ons;
create trigger visit_add_ons_redirect_client before insert on public.visit_add_ons
  for each row execute function private.redirect_client();

create or replace function private.client_add_ons_on()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select (value)::text::boolean from public.app_settings where key = 'client_add_ons'), false)
$$;
revoke all on function private.client_add_ons_on() from public, anon, authenticated;

create or replace function public.site_add_ons_on()
returns boolean language sql stable security definer set search_path = '' as $$
  select private.client_add_ons_on()
$$;
revoke all on function public.site_add_ons_on() from public;
grant execute on function public.site_add_ons_on() to anon, authenticated;

-- Put one add-on line on a visit and move the agreed estimate with it (the client chose it). Returns the line.
create or replace function private.add_on_put(p_appt uuid, p_pet uuid, p_service uuid)
returns public.appointment_items language plpgsql security definer set search_path = '' as $$
declare s public.services; before numeric := private.visit_subtotal(p_appt); it public.appointment_items;
begin
  select * into s from public.services where id = p_service;
  insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, planned_minutes)
  values (p_appt, p_pet, s.id, s.name, s.base_price, null) returning * into it;
  select * into it from public.appointment_items where id = it.id;   -- price triggers may have set it
  update public.appointments set agreed_total = coalesce(agreed_total, before) + coalesce(it.quoted_price, 0) where id = p_appt;
  return it;
end;
$$;
revoke all on function private.add_on_put(uuid, uuid, uuid) from public, anon, authenticated;

-- Take one client-added line off again, and the agreed estimate with it.
create or replace function private.add_on_take(p_row uuid, p_status text)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.visit_add_ons; before numeric; gone numeric;
begin
  select * into r from public.visit_add_ons where id = p_row for update;
  if r.id is null then return; end if;
  if r.item_id is not null then
    before := private.visit_subtotal(r.appointment_id);
    delete from public.appointment_items where id = r.item_id returning coalesce(final_price, quoted_price, 0) into gone;
    if gone is not null then
      update public.appointments set agreed_total = greatest(coalesce(agreed_total, before) - gone, 0) where id = r.appointment_id;
    end if;
  end if;
  update public.visit_add_ons set status = p_status, item_id = null, answered_at = coalesce(answered_at, now()) where id = r.id;
end;
$$;
revoke all on function private.add_on_take(uuid, text) from public, anon, authenticated;

-- What this client can add to this visit, pet by pet. Never returns the visit's total (some estimates are held back from clients).
create or replace function public.site_add_ons(p_code text, p_ticket uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code); a public.appointments;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_add_ons_on() then return jsonb_build_object('ok', false, 'error', 'off'); end if;
  select * into a from public.appointments where id = p_ticket and client_id = c.id;
  if a.id is null or a.status <> 'booked' or a.starts_at <= now() then return jsonb_build_object('ok', false, 'error', 'visit'); end if;
  return jsonb_build_object('ok', true,
    'when', to_char(a.starts_at at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'can_ask', a.starts_at > now() + interval '48 hours',
    'waiting_ok', exists (select 1 from public.estimate_approvals e where e.appointment_id = a.id and e.status = 'pending'),
    'pets', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name,
        'on', (select coalesce(jsonb_agg(i.description order by i.created_at), '[]'::jsonb) from public.appointment_items i
                where i.appointment_id = a.id and i.pet_id = p.id),
        'items', coalesce((select jsonb_agg(jsonb_build_object('service', s.id, 'name', s.name, 'price', s.base_price, 'mode', s.add_on_mode,
              'row', v.id, 'state', case when v.status in ('added', 'asked', 'declined') then v.status
                                         when exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.pet_id = p.id and i.service_id = s.id) then 'on' end,
              'note', case when v.status = 'declined' then v.staff_note end) order by s.add_on_mode desc, s.sort_order, s.name)
            from public.services s
            left join lateral (select * from public.visit_add_ons v0 where v0.appointment_id = a.id and v0.pet_id = p.id and v0.service_id = s.id
                                and v0.status in ('added', 'asked', 'declined') order by v0.asked_at desc limit 1) v on true
           where s.active and s.add_on_mode is not null and (s.species = 'any' or s.species = p.species)
             and (not s.add_on_needs_bath or exists (select 1 from public.appointment_items i join public.services bs on bs.id = i.service_id
                    where i.appointment_id = a.id and i.pet_id = p.id and bs.category in ('groom', 'bath_tidy')))
             and (not s.add_on_in_spa or not exists (select 1 from public.appointment_items i join public.services sp on sp.id = i.service_id
                    where i.appointment_id = a.id and i.pet_id = p.id and sp.name = 'Spa Upgrade'))), '[]'::jsonb)) order by p.name)
      from public.pets p where p.client_id = c.id
       and exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.pet_id = p.id)), '[]'::jsonb));
end;
$$;
revoke all on function public.site_add_ons(text, uuid) from public;
grant execute on function public.site_add_ons(text, uuid) to anon, authenticated;

-- Add one now, or ask for one. p: { code, ticket, pet, service }.
create or replace function public.site_add_on(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p ->> 'code'); a public.appointments; pet public.pets; s public.services;
        it public.appointment_items; r record; rid uuid;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_add_ons_on() then return jsonb_build_object('ok', false, 'error', 'off'); end if;
  begin
    select * into a from public.appointments where id = (p ->> 'ticket')::uuid and client_id = c.id for update;
    select * into pet from public.pets where id = (p ->> 'pet')::uuid and client_id = c.id;
    select * into s from public.services where id = (p ->> 'service')::uuid and active and add_on_mode is not null;
  exception when others then return jsonb_build_object('ok', false, 'error', 'bad');
  end;
  if a.id is null or a.status <> 'booked' or a.starts_at <= now() then return jsonb_build_object('ok', false, 'error', 'visit'); end if;
  if pet.id is null or s.id is null or (s.species <> 'any' and s.species <> pet.species)
     or not exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.pet_id = pet.id) then
    return jsonb_build_object('ok', false, 'error', 'bad');
  end if;
  if exists (select 1 from public.estimate_approvals e where e.appointment_id = a.id and e.status = 'pending') then
    return jsonb_build_object('ok', false, 'error', 'estimate');   -- answer the estimate we sent first
  end if;
  if exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.pet_id = pet.id and i.service_id = s.id) then
    return jsonb_build_object('ok', false, 'error', 'already');
  end if;
  if s.add_on_needs_bath and not exists (select 1 from public.appointment_items i join public.services bs on bs.id = i.service_id
       where i.appointment_id = a.id and i.pet_id = pet.id and bs.category in ('groom', 'bath_tidy')) then
    return jsonb_build_object('ok', false, 'error', 'needs_bath');
  end if;
  if s.add_on_in_spa and exists (select 1 from public.appointment_items i join public.services sp on sp.id = i.service_id
       where i.appointment_id = a.id and i.pet_id = pet.id and sp.name = 'Spa Upgrade') then
    return jsonb_build_object('ok', false, 'error', 'in_spa');
  end if;

  if s.add_on_mode = 'ask' then
    if a.starts_at <= now() + interval '48 hours' then return jsonb_build_object('ok', false, 'error', 'too_late'); end if;
    if exists (select 1 from public.visit_add_ons v where v.appointment_id = a.id and v.pet_id = pet.id and v.service_id = s.id and v.status = 'asked') then
      return jsonb_build_object('ok', false, 'error', 'already');
    end if;
    insert into public.visit_add_ons (appointment_id, client_id, pet_id, service_id, mode, status, price)
    values (a.id, c.id, pet.id, s.id, 'ask', 'asked', s.base_price) returning id into rid;
    return jsonb_build_object('ok', true, 'state', 'asked', 'row', rid);
  end if;

  -- Add now. Spa Upgrade swallows the pieces it already includes (only ones the client added themselves).
  if s.name = 'Spa Upgrade' then
    for r in select v.id from public.visit_add_ons v join public.services x on x.id = v.service_id
              where v.appointment_id = a.id and v.pet_id = pet.id and v.status = 'added' and x.add_on_in_spa loop
      perform private.add_on_take(r.id, 'removed');
    end loop;
  end if;
  it := private.add_on_put(a.id, pet.id, s.id);
  insert into public.visit_add_ons (appointment_id, client_id, pet_id, service_id, item_id, mode, status, price, answered_at)
  values (a.id, c.id, pet.id, s.id, it.id, 'now', 'added', coalesce(it.quoted_price, s.base_price), now()) returning id into rid;
  return jsonb_build_object('ok', true, 'state', 'added', 'row', rid);
end;
$$;
revoke all on function public.site_add_on(jsonb) from public;
grant execute on function public.site_add_on(jsonb) to anon, authenticated;

-- Take back one they added themselves (until the visit starts), or withdraw an ask not answered yet. p: { code, row }.
create or replace function public.site_add_on_remove(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p ->> 'code'); v public.visit_add_ons; a public.appointments;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  begin select * into v from public.visit_add_ons where id = (p ->> 'row')::uuid and client_id = c.id for update;
  exception when others then return jsonb_build_object('ok', false, 'error', 'bad'); end;
  if v.id is null then return jsonb_build_object('ok', false, 'error', 'bad'); end if;
  select * into a from public.appointments where id = v.appointment_id for update;
  if a.status <> 'booked' or a.starts_at <= now() then return jsonb_build_object('ok', false, 'error', 'visit'); end if;
  if v.status = 'asked' then
    update public.visit_add_ons set status = 'withdrawn', answered_at = now() where id = v.id;
  elsif v.status = 'added' and v.mode = 'now' then
    perform private.add_on_take(v.id, 'removed');
  else
    return jsonb_build_object('ok', false, 'error', 'staff');   -- one staff said yes to: text or call us
  end if;
  return jsonb_build_object('ok', true);
end;
$$;
revoke all on function public.site_add_on_remove(jsonb) from public;
grant execute on function public.site_add_on_remove(jsonb) to anon, authenticated;

-- Staff: asks waiting for an answer (soonest visit first), and whether the client side is switched on.
create or replace function public.staff_add_on_asks()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return jsonb_build_object('on', private.client_add_ons_on(),
    'asks', coalesce((select jsonb_agg(jsonb_build_object('id', v.id, 'appointment', a.id, 'starts_at', a.starts_at, 'ends_at', a.ends_at,
        'client', btrim(coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, '')), 'pet', p.name,
        'service', s.name, 'price', v.price, 'minutes', s.planned_minutes, 'asked_at', v.asked_at,
        'groomers', (select coalesce(jsonb_agg(st.display_name), '[]'::jsonb) from public.appointment_staff x join public.staff st on st.id = x.staff_id where x.appointment_id = a.id))
        order by a.starts_at, v.asked_at)
      from public.visit_add_ons v join public.appointments a on a.id = v.appointment_id join public.clients c on c.id = v.client_id
      join public.services s on s.id = v.service_id left join public.pets p on p.id = v.pet_id
     where v.status = 'asked' and a.status = 'booked'), '[]'::jsonb));
end;
$$;
revoke all on function public.staff_add_on_asks() from public, anon;
grant execute on function public.staff_add_on_asks() to authenticated;

-- Staff: answer an ask. Yes puts it on the visit at the menu price (the client asked for it at that price).
-- The visit's length is not changed here: move or lengthen the visit the usual way if it needs it.
create or replace function public.staff_add_on_answer(p_row uuid, p_yes boolean, p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.visit_add_ons; a public.appointments; it public.appointment_items;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into v from public.visit_add_ons where id = p_row for update;
  if v.id is null then raise exception 'no_such_ask'; end if;
  if v.status <> 'asked' then raise exception 'already_answered' using hint = 'This one was already answered or withdrawn.'; end if;
  select * into a from public.appointments where id = v.appointment_id for update;
  if p_yes then
    if a.status <> 'booked' then raise exception 'visit_gone' using hint = 'That visit is no longer booked.'; end if;
    if exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.pet_id is not distinct from v.pet_id and i.service_id = v.service_id) then
      raise exception 'already_on' using hint = 'That is already on the visit.';
    end if;
    it := private.add_on_put(a.id, v.pet_id, v.service_id);
    update public.visit_add_ons set status = 'added', item_id = it.id, price = coalesce(it.quoted_price, price), answered_at = now(),
           answered_by = (select id from public.staff where id = (select auth.uid())) where id = v.id;
  else
    update public.visit_add_ons set status = 'declined', answered_at = now(), staff_note = nullif(btrim(left(coalesce(p_note, ''), 200)), ''),
           answered_by = (select id from public.staff where id = (select auth.uid())) where id = v.id;
  end if;
  return jsonb_build_object('ok', true, 'state', case when p_yes then 'added' else 'declined' end);
end;
$$;
revoke all on function public.staff_add_on_answer(uuid, boolean, text) from public, anon;
grant execute on function public.staff_add_on_answer(uuid, boolean, text) to authenticated;
