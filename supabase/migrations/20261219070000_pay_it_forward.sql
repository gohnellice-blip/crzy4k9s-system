-- =====================================================================
-- Pay it forward: the Community Care Fund (SH-27, Dec 19). Ellice, Dec 19: "i think build it and lets run it".
--
-- Plain English (the rules themselves live in the private project docs):
--   * New setting "pay_it_forward", OFF when this is merged. While it is off, clients see nothing new.
--   * A client can add a "Pay It Forward" amount to a visit they have booked. It helps cover grooms
--     given through Care Within Reach. It is a normal line on the visit: it is paid at Cash out with the
--     rest, HST is added like any other line, and it shows in Reports with the add-ons.
--   * Staff can add the same line to any visit at any amount (it is in the service picker).
--   * A public page shows three numbers, all worked out here and never typed by hand:
--       care given this year  = full value minus what the family paid, on finished program visits
--       covered by the community = Pay It Forward lines on finished visits this year
--       pets waiting for a place = Care Within Reach members still waiting
--     Totals only. No family, pet or visit is ever named.
--   * One new menu line, "Pay It Forward" ($10 default, any amount). It is NOT shown on the public
--     price list. No existing price changes. No text or email is sent by this change.
-- Adds only; nothing existing is rewritten. Safe to run twice.
-- Undo (by hand, only if needed): update public.app_settings set value = 'false' where key = 'pay_it_forward';
-- =====================================================================

insert into public.app_settings (key, value) values ('pay_it_forward', 'false') on conflict (key) do nothing;

insert into public.services (name, category, species, base_price, size_label, sort_order, online_bookable, planned_minutes, can_add_on, notes)
select 'Pay It Forward', 'add_on', 'any', 10, 'Any', 499, false, 1, true,
       'Community Care Fund: helps cover Care Within Reach grooms. Any amount. Not a charitable donation; no tax receipt.'
 where not exists (select 1 from public.services s where s.name = 'Pay It Forward');

create or replace function private.pay_it_forward_on()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select (value)::text::boolean from public.app_settings where key = 'pay_it_forward'), false)
$$;
revoke all on function private.pay_it_forward_on() from public, anon, authenticated;

create or replace function private.pay_it_forward_service()
returns uuid language sql stable security definer set search_path = '' as $$
  select id from public.services where name = 'Pay It Forward' limit 1
$$;
revoke all on function private.pay_it_forward_service() from public, anon, authenticated;

-- The three public numbers, for the current calendar year (salon time).
create or replace function private.care_fund_numbers()
returns jsonb language sql stable security definer set search_path = '' as $$
  with y as (select date_trunc('year', now() at time zone 'America/Toronto') at time zone 'America/Toronto' as starts)
  select jsonb_build_object(
    'year', extract(year from now() at time zone 'America/Toronto')::int,
    'given', coalesce((select sum(g.full_value - g.charged) from public.goodwill g join public.appointments a on a.id = g.appointment_id, y
                        where g.reason = 'program' and a.status = 'done' and a.starts_at >= y.starts), 0),
    'covered', coalesce((select sum(coalesce(i.final_price, i.quoted_price, 0)) from public.appointment_items i join public.appointments a on a.id = i.appointment_id, y
                          where i.service_id = private.pay_it_forward_service() and a.status = 'done' and a.starts_at >= y.starts), 0),
    'waiting', (select count(*) from public.care_members m where m.status = 'waiting'))
$$;
revoke all on function private.care_fund_numbers() from public, anon, authenticated;

-- Anyone: is it on, and the numbers for the progress bar. Nothing but totals.
create or replace function public.site_care_fund()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.pay_it_forward_on() then return jsonb_build_object('on', false); end if;
  return jsonb_build_object('on', true) || private.care_fund_numbers();
end;
$$;
revoke all on function public.site_care_fund() from public;
grant execute on function public.site_care_fund() to anon, authenticated;

-- Client: what is on this visit already (their own Pay It Forward line, if any).
create or replace function public.site_pay_forward_state(p_code text, p_ticket uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code); a public.appointments; v public.visit_add_ons;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.pay_it_forward_on() then return jsonb_build_object('ok', false, 'error', 'off'); end if;
  select * into a from public.appointments where id = p_ticket and client_id = c.id;
  if a.id is null or a.status <> 'booked' or a.starts_at <= now() then return jsonb_build_object('ok', false, 'error', 'visit'); end if;
  select * into v from public.visit_add_ons where appointment_id = a.id and service_id = private.pay_it_forward_service() and status = 'added'
   order by asked_at desc limit 1;
  return jsonb_build_object('ok', true, 'row', v.id, 'amount', v.price,
    'by_staff', v.id is null and exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.service_id = private.pay_it_forward_service()));
end;
$$;
revoke all on function public.site_pay_forward_state(text, uuid) from public;
grant execute on function public.site_pay_forward_state(text, uuid) to anon, authenticated;

-- Client: add a Pay It Forward amount to their own booked visit. p = {code, ticket, amount}
-- One per visit. They take it off again with site_add_on_remove (the same step as any add-on they added).
create or replace function public.site_pay_forward(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p ->> 'code'); a public.appointments; amt numeric; svc uuid := private.pay_it_forward_service();
        before numeric; it public.appointment_items; rid uuid; v_pet uuid;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.pay_it_forward_on() or svc is null then return jsonb_build_object('ok', false, 'error', 'off'); end if;
  begin
    amt := round((p ->> 'amount')::numeric, 2);
    select * into a from public.appointments where id = (p ->> 'ticket')::uuid and client_id = c.id for update;
  exception when others then return jsonb_build_object('ok', false, 'error', 'bad'); end;
  if amt is null or amt < 1 or amt > 500 then return jsonb_build_object('ok', false, 'error', 'amount'); end if;
  if a.id is null or a.status <> 'booked' or a.starts_at <= now() then return jsonb_build_object('ok', false, 'error', 'visit'); end if;
  if exists (select 1 from public.estimate_approvals e where e.appointment_id = a.id and e.status = 'pending') then
    return jsonb_build_object('ok', false, 'error', 'estimate');
  end if;
  if exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.service_id = svc) then
    return jsonb_build_object('ok', false, 'error', 'already');
  end if;
  -- The line sits with the first pet on the visit, so every staff screen shows it like any other line.
  select i.pet_id into v_pet from public.appointment_items i where i.appointment_id = a.id and i.pet_id is not null order by i.created_at limit 1;
  before := private.visit_subtotal(a.id);
  insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, planned_minutes)
  values (a.id, v_pet, svc, 'Pay It Forward', amt, null) returning * into it;
  update public.appointments set agreed_total = coalesce(agreed_total, before) + amt where id = a.id;
  insert into public.visit_add_ons (appointment_id, client_id, pet_id, service_id, item_id, mode, status, price, answered_at)
  values (a.id, c.id, v_pet, svc, it.id, 'now', 'added', amt, now()) returning id into rid;
  return jsonb_build_object('ok', true, 'row', rid, 'amount', amt);
end;
$$;
revoke all on function public.site_pay_forward(jsonb) from public;
grant execute on function public.site_pay_forward(jsonb) to anon, authenticated;

-- Staff: the same numbers whether it is on or off, plus what is promised on visits still to come.
create or replace function public.staff_care_fund()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return jsonb_build_object('on', private.pay_it_forward_on()) || private.care_fund_numbers()
    || jsonb_build_object(
      'coming', coalesce((select sum(coalesce(i.quoted_price, 0)) from public.appointment_items i join public.appointments a on a.id = i.appointment_id
                           where i.service_id = private.pay_it_forward_service() and a.status = 'booked'), 0),
      'gifts', (select count(*) from public.appointment_items i join public.appointments a on a.id = i.appointment_id
                 where i.service_id = private.pay_it_forward_service() and a.status = 'done'
                   and a.starts_at >= date_trunc('year', now() at time zone 'America/Toronto') at time zone 'America/Toronto'));
end;
$$;
revoke all on function public.staff_care_fund() from public, anon;
grant execute on function public.staff_care_fund() to authenticated;
