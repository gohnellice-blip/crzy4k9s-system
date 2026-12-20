-- Spa Upgrade (Ellice, Dec 20): $30 for every pet, plus its own $40 line for large dogs and heavy coats.
-- Heavy coat (her words): a dog with a dense curly coat, or a haircut dog that has had a number of tidies.
--   * Spa Upgrade price 25 -> 30 (any species, unchanged otherwise).
--   * NEW menu line "Spa Upgrade (Large or Heavy Coat)" $40, dogs, 15 min, add-on, needs a bath or groom.
--   * The add-on screen treats both lines as the spa: balm and breath spray are not offered with either,
--     and a pet can have only one of the two.
-- This changes a live price. No text or email is sent. Safe to run twice.

update public.services set base_price = 30 where category = 'add_on' and name = 'Spa Upgrade' and base_price <> 30;

insert into public.services (name, category, species, base_price, size_label, sort_order, online_bookable, planned_minutes, can_add_on, notes)
select 'Spa Upgrade (Large or Heavy Coat)', 'add_on', 'dog', 40, 'Any', 413, true, 15, true,
       'Add-on only. For large dogs, dense curly coats, or haircut coats that have had several tidies.'
 where not exists (select 1 from public.services where name = 'Spa Upgrade (Large or Heavy Coat)');
update public.services set add_on_mode = 'now', add_on_needs_bath = true
 where name = 'Spa Upgrade (Large or Heavy Coat)' and add_on_mode is null;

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
             and (s.name not like 'Spa Upgrade%' or not exists (select 1 from public.appointment_items i join public.services sp on sp.id = i.service_id
                    where i.appointment_id = a.id and i.pet_id = p.id and sp.name like 'Spa Upgrade%' and sp.id <> s.id))
             and (not s.add_on_in_spa or not exists (select 1 from public.appointment_items i join public.services sp on sp.id = i.service_id
                    where i.appointment_id = a.id and i.pet_id = p.id and sp.name like 'Spa Upgrade%'))), '[]'::jsonb)) order by p.name)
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
  if s.name like 'Spa Upgrade%' and exists (select 1 from public.appointment_items i join public.services sp on sp.id = i.service_id
       where i.appointment_id = a.id and i.pet_id = pet.id and sp.name like 'Spa Upgrade%') then
    return jsonb_build_object('ok', false, 'error', 'already');   -- one spa per pet
  end if;
  if s.add_on_in_spa and exists (select 1 from public.appointment_items i join public.services sp on sp.id = i.service_id
       where i.appointment_id = a.id and i.pet_id = pet.id and sp.name like 'Spa Upgrade%') then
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
  if s.name like 'Spa Upgrade%' then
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

