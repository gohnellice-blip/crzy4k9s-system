-- Paste-in 97: warm "answered request" cards on the client Home + one declined wording everywhere.
--
-- 1. site_get: the request cards ("notifications") now also return what the card needs:
--      kind, state (pending / approved / denied), pets (names + ids), the date and time they asked for,
--      and for an answered cancel any fee or VIP pass.
--    Which cards show:
--      - pending requests still waiting for us (a request staff took off the list without answering doesn't show);
--      - answered requests for 72 hours after we answered;
--      - a declined booking drops off sooner once they book or ask for another time for that pet;
--      - an approved booking drops off when it's already shown as their Next visit;
--      - the cancel log rows we write ourselves only show when the client cancelled on their own.
--    A cancel log row ('done') no longer shows as "Pending".
-- 2. The "declined" text uses the same two sentences as the card and the staff Decline preview.
--    Appointment text (no consent change); keeps "Reply STOP to opt out."

create or replace function public.site_get(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  code text := upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'));
  st public.staff;
  cl public.clients;
  today date := (now() at time zone 'America/Toronto')::date;
  next_id uuid;
  result jsonb;
begin
  if length(code) <> 10 then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;

  select * into st from public.staff where link_code = code and active;
  if st.id is not null then
    select * into cl from public.clients where id = st.personal_client_id;
  else
    select * into cl from public.clients where link_code = code and status = 'active' and private.client_link_ok(id);
    if cl.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  end if;

  -- Their next booked visit (an approved request for it is already shown there).
  select a.id into next_id from public.appointments a
   where a.client_id = cl.id and a.status = 'booked' and (a.starts_at at time zone 'America/Toronto')::date >= today
   order by a.starts_at limit 1;

  result := jsonb_build_object(
    'ok', true,
    'pet', coalesce((select string_agg(p.name, ', ' order by p.name) from public.pets p
                      where p.client_id = cl.id and p.status = 'active'), ''),
    'pets', coalesce((select jsonb_agg(jsonb_build_object('name', p.name, 'breed', coalesce(p.breed, ''),
                                                           'type', upper(p.species), 'gender', '') order by p.name)
                       from public.pets p where p.client_id = cl.id and p.status = 'active'), '[]'::jsonb),
    'appointments', coalesce((
      select jsonb_agg(x.j order by x.starts_at) from (
        select a.starts_at, jsonb_build_object(
          'ticket', a.id,
          'date', to_char(a.starts_at at time zone 'America/Toronto', 'YYYY-MM-DD'),
          'time', private.clock(a.starts_at),
          'service', coalesce((select string_agg(i.description, ' + ') from public.appointment_items i where i.appointment_id = a.id), ''),
          'pet', coalesce((select string_agg(distinct p.name, ' & ') from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = a.id), ''),
          'pets', coalesce((select jsonb_agg(distinct p.name) from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = a.id), '[]'::jsonb),
          'pickup', case when a.pickup_phone is not null then jsonb_build_object('name', a.pickup_name, 'phone', a.pickup_phone) end
        ) as j
          from public.appointments a
         where a.client_id = cl.id and a.status = 'booked'
           and (a.starts_at at time zone 'America/Toronto')::date >= today) x), '[]'::jsonb),
    'notifications', coalesce((
      select jsonb_agg(n.j order by n.sort_at desc) from (
        select coalesce(r.handled_at, r.created_at) as sort_at, jsonb_build_object(
          'label', case when r.kind = 'cancel' then 'Cancel request' else 'Appointment request' end,
          'date', to_char(r.created_at at time zone 'America/Toronto', 'YYYY-MM-DD'),
          'status', case r.status when 'approved' then 'Approved' when 'done' then 'Approved' when 'denied' then 'Denied' else 'Pending' end,
          'detail', case when r.kind = 'cancel' then coalesce(r.details ->> 'summary', '')
                         else concat_ws(' · ', nullif(r.details ->> 'pet', ''), nullif(r.details ->> 'service', '')) end,
          'message', coalesce(r.message_to_client, ''),
          -- What the warm card needs
          'kind', r.kind,
          'state', case r.status when 'done' then 'approved' else r.status end,
          'pet_names', coalesce(
             (select jsonb_agg(distinct p.name) from public.appointment_items i join public.pets p on p.id = i.pet_id
               where i.appointment_id = r.appointment_id),
             case when nullif(r.details ->> 'pet', '') is not null then jsonb_build_array(r.details ->> 'pet') end,
             '[]'::jsonb),
          'pet_ids', coalesce(
             (select jsonb_agg(distinct i.pet_id) from public.appointment_items i
               where i.appointment_id = r.appointment_id and i.pet_id is not null), '[]'::jsonb),
          'when_date', case when a.id is not null then to_char(a.starts_at at time zone 'America/Toronto', 'YYYY-MM-DD') end,
          'when_time', case when a.id is not null then private.clock(a.starts_at) end,
          'fee', case when r.kind = 'cancel' then coalesce(fee.fee_amount, 0) else 0 end,
          'vip_pass', case when r.kind = 'cancel' then fee.vip_pass else false end
        ) as j
          from public.requests r
          left join public.appointments a on a.id = r.appointment_id
          left join lateral (
            -- the cancellation we wrote down for that visit (fee or VIP pass)
            select coalesce((d.details ->> 'fee_amount')::numeric, 0) as fee_amount, (d.details ->> 'vip_pass') is not null as vip_pass
              from public.requests d
             where r.kind = 'cancel' and d.kind = 'cancel' and d.status = 'done' and d.appointment_id = r.appointment_id
             order by d.created_at desc limit 1) fee on true
         where cl.id is not null and r.client_id = cl.id and r.kind in ('cancel', 'appointment')
           and (
             (r.status = 'pending' and not coalesce(r.done, false))
             or (r.status in ('approved', 'denied') and coalesce(r.handled_at, r.created_at) > now() - interval '72 hours')
             or (r.status = 'done' and r.kind = 'cancel' and (r.details ->> 'by_staff') = 'false'
                 and r.created_at > now() - interval '72 hours'))
           -- an approved booking already shown as their Next visit
           and not (r.kind = 'appointment' and r.status = 'approved' and a.status = 'booked' and a.id = next_id)
           -- declined: they've since booked or asked for another time for that pet
           and not (r.status = 'denied' and r.kind = 'appointment' and (
                 exists (select 1 from public.requests r2
                          where r2.client_id = cl.id and r2.kind = 'appointment' and r2.id <> r.id
                            and r2.created_at > coalesce(r.handled_at, r.created_at)
                            and (r.appointment_id is null
                                 or exists (select 1 from public.appointment_items i1 join public.appointment_items i2 on i2.pet_id = i1.pet_id
                                             where i1.appointment_id = r.appointment_id and i2.appointment_id = r2.appointment_id)
                                 -- asked by form or text (no booking attached): same pet named, or no pet named
                                 or (r2.appointment_id is null and (nullif(r2.details ->> 'pet', '') is null
                                     or exists (select 1 from public.appointment_items i1 join public.pets p1 on p1.id = i1.pet_id
                                                 where i1.appointment_id = r.appointment_id
                                                   and position(lower(p1.name) in lower(r2.details ->> 'pet')) > 0)))))
              or exists (select 1 from public.appointments b
                          where b.client_id = cl.id and b.status in ('booked', 'requested')
                            and b.created_at > coalesce(r.handled_at, r.created_at)
                            and (r.appointment_id is null
                                 or exists (select 1 from public.appointment_items i1 join public.appointment_items i2 on i2.pet_id = i1.pet_id
                                             where i1.appointment_id = r.appointment_id and i2.appointment_id = b.id)))))
         order by coalesce(r.handled_at, r.created_at) desc limit 10) n), '[]'::jsonb));

  if st.id is not null then
    result := result || jsonb_build_object('staff',
      jsonb_build_object('number', st.site_number, 'name', st.display_name,
                         'work', private.site_work(st.id), 'notes', private.site_notes())
      || case when st.receives_requests then jsonb_build_object('alerts', private.site_alerts()) else '{}'::jsonb end);
  end if;
  return result;
end;
$$;
revoke all on function public.site_get(text) from public;
grant execute on function public.site_get(text) to anon, authenticated;

-- One declined wording: the client card, this text and the staff Decline preview say the same thing.
update public.app_settings
   set value = value || jsonb_build_object('declined',
     'Hi {first}, we''re sorry, we can''t fit {pets} in on {day} at {time}. {message}Please pick another date and time: {link} or reply here and we''ll get back to you as soon as we can. - Crzy4k9s & Cats 2. Reply STOP to opt out.')
 where key = 'text_templates';
