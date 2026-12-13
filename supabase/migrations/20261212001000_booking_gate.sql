-- Paste-in 103: the booking gate (instant booking plan, step 5) + HST on the 2 older no-show fees.
--
-- Booking online now checks, in this order:
-- 1. Blocked by staff → "please text or call us" (from 102).
-- 2. An unpaid NO-SHOW fee → can't book online until it's paid in full. The client sees the amount
--    (with HST), how to pay (e-Transfer or in person) and a Text us button. When you tap "Mark paid"
--    (or the fee goes on a cash-out bill, or you waive it), they can book again right away.
-- 3. Other fees owing (late cancellation, late arrival, anything still owed):
--    * 1 fee → books as usual, but the fee is shown and they must tick "I understand this goes on
--      this visit". It's noted on the visit; it's on the cash-out bill already (ticked).
--    * 2 or more → their booking comes to you as a request ("have a word with them first").
-- Booking by text: any of these → the helper passes it to you.
-- Policies: "A missed-appointment fee must be paid before booking again" → Policies v3.5.
-- The no-show text now asks them to pay before booking again (same wording as the policy).
-- Ellice OK'd (Dec 12): HST added to the 2 no-show fees recorded before paste-in 101.

-- ---------- HST on the older no-show fees (made before 101, still open) ----------
update public.balances
   set amount = private.fee_hst(amount), reason = left(reason || ' · + HST added Dec 12', 500)
 where kind = 'no_show_fee' and status = 'open' and created_at < '2026-12-12 00:00-05' and reason not like '%+ HST%';

-- ---------- Fees owing that don't stop booking (everything open except no-show fees and credits) ----------
create or replace function private.open_fees(p_client uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', b.id, 'kind', b.kind, 'amount', b.amount,
           'what', case b.kind when 'cancellation_fee' then 'Late-cancellation fee' when 'late_fee' then 'Late-arrival fee' else 'Amount owing' end,
           'date', to_char(coalesce(a.starts_at, b.created_at) at time zone 'America/Toronto', 'Mon FMDD'))
         order by b.created_at), '[]'::jsonb)
    from public.balances b left join public.appointments a on a.id = b.appointment_id
   where b.client_id = p_client and b.status = 'open' and b.kind not in ('no_show_fee', 'credit')
$$;
revoke all on function private.open_fees(uuid) from public;

-- ---------- The gate ----------
create or replace function private.booking_gate(p_client uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case
    when exists (select 1 from public.clients where id = p_client and blocked_at is not null)
      then jsonb_build_object('ok', false, 'error', 'blocked')
    when exists (select 1 from public.balances where client_id = p_client and kind = 'no_show_fee' and status = 'open')
      then jsonb_build_object('ok', false, 'error', 'noshow_fee',
             'amount', (select sum(amount) from public.balances where client_id = p_client and kind = 'no_show_fee' and status = 'open'),
             'payEmail', coalesce(private.texting() ->> 'pay_email', 'crzy4k9s@gmail.com'))
  end
$$;
revoke all on function private.booking_gate(uuid) from public;

-- ---------- The no-show text: pay before booking again ----------
update public.app_settings
   set value = jsonb_set(value, '{no_show}', to_jsonb(
     'Hi {first}, we missed {pets} today at {time} and hope all is okay. Per our policy, missed visits are charged 100% ({fee} + HST), and the fee is paid before booking again: e-Transfer to {pay_email}, or in person. - Crzy4k9s & Cats 2'::text))
 where key = 'text_templates';

-- ---------- Policies v3.5 ----------
update public.app_settings set value = to_jsonb('Policies v3.5 - 2026-12-12'::text) where key = 'policy_version';

-- ---------- The booking screen gets the fees owing ----------
create or replace function public.site_booking_options(p_code text)
 RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
declare c public.clients := private.client_by_code(p_code); g jsonb;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  g := private.booking_gate(c.id);
  if g is not null then return g; end if;
  return jsonb_build_object('ok', true,
    'fees', private.open_fees(c.id),
    'mode', coalesce((select value #>> '{}' from public.app_settings where key = 'client_booking'), 'approve'),
    'pets', coalesce((select jsonb_agg(jsonb_build_object(
        'id', p.id, 'name', p.name, 'species', p.species, 'breed', coalesce(p.breed, ''),
        'coat', coalesce(p.coat_type, ''), 'weight', p.weight_lbs,
        'rabies', coalesce((select h.rabies_status from public.pet_health h where h.pet_id = p.id), 'unknown'),
        'months', private.pet_age_months(p.id),
        'groomDays', private.days_since_groom(p.id),
        'seen', exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                         where i.pet_id = p.id and a.status = 'done'),
        'suggested', (select i.service_id from public.appointment_items i join public.appointments a on a.id = i.appointment_id
                       join public.services s on s.id = i.service_id
                      where i.pet_id = p.id and a.status in ('done', 'booked') and s.online_bookable and s.active and not s.needs_consult
                      order by a.starts_at desc limit 1),
        'lastService', (select s.name from public.appointment_items i join public.appointments a on a.id = i.appointment_id
                         join public.services s on s.id = i.service_id
                        where i.pet_id = p.id and a.status in ('done', 'booked') and s.active and s.online_bookable and not s.needs_consult
                          and s.category in ('groom', 'bath_tidy', 'nails')
                        order by a.starts_at desc limit 1),
        'services', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'price', s.base_price,
                                 'minutes', s.planned_minutes, 'category', s.category) order by s.sort_order)
                                from public.services s
                               where s.active and s.online_bookable and not s.needs_consult
                                 and (s.species = 'any' or s.species = p.species)
                                 and (p.weight_lbs is null or s.max_lbs is null or s.max_lbs >= p.weight_lbs)), '[]'::jsonb))
        order by p.name)
      from public.pets p where p.client_id = c.id and p.status = 'active' and p.merged_into is null
                          and p.species in ('dog', 'cat')), '[]'::jsonb));
end;
$function$;

-- ---------- Booking itself ----------
create or replace function public.site_book(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  pet public.pets; svc public.services;
  starts timestamptz; d date; late integer; mode text; instant boolean; first_visit boolean;
  who uuid[]; appt uuid; price numeric; x uuid; alt uuid;
  today date := (now() at time zone 'America/Toronto')::date;
  answers text := left(private.site_clean(p ->> 'answers'), 800);
  client_notes text := nullif(left(btrim(coalesce(p ->> 'notes', '')), 500), '');
  vip boolean := (p ->> 'vip') = 'true';
  fees jsonb; nfees int; fees_total numeric;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  if private.booking_gate(c.id) is not null then return private.booking_gate(c.id); end if;   -- blocked, or an unpaid no-show fee (103)
  begin
    select * into pet from public.pets where id = (p ->> 'pet')::uuid and client_id = c.id and status = 'active';
    select * into svc from public.services where id = (p ->> 'service')::uuid and active and online_bookable and not needs_consult;
    starts := ((p ->> 'start')::timestamp) at time zone 'America/Toronto';
  exception when others then return jsonb_build_object('ok', false, 'error', 'bad');
  end;
  if pet.id is null or svc.id is null or starts is null then return jsonb_build_object('ok', false, 'error', 'bad'); end if;
  if exists (select 1 from public.pet_health h where h.pet_id = pet.id and h.rabies_status = 'not_vaccinated') then
    return jsonb_build_object('ok', false, 'error', 'rabies');
  end if;
  if svc.species <> 'any' and svc.species <> pet.species then return jsonb_build_object('ok', false, 'error', 'service'); end if;
  -- VIP free visit (nails, eyes & ears): only for members, once between grooms.
  if vip and (svc.id is distinct from private.vip_service() or private.vip_visit_status(pet.id) <> 'ok') then
    return jsonb_build_object('ok', false, 'error', 'vip');
  end if;
  if (p ->> 'flagged') = 'true' and (p ->> 'acknowledged') is distinct from 'true' then
    return jsonb_build_object('ok', false, 'error', 'acknowledge');
  end if;
  d := private.local_date(starts);
  if d < today or d > today + 60 then return jsonb_build_object('ok', false, 'error', 'date'); end if;
  perform set_config('crzy.skip_rules', '', true);
  if not exists (select 1 from private.client_starts(pet.id, svc.id, d) t where t = starts) then
    return jsonb_build_object('ok', false, 'error', 'taken');
  end if;
  if svc.groomers_needed = 2 then
    select array_agg(staff_id) into who from private.groomers_for(svc.id, pet.species);
  else
    select array[staff_id] into who from private.groomers_for(svc.id, pet.species) where role = 'lead' limit 1;
  end if;
  -- Shauntra's easy small dogs: a time only she has goes to her (never a time Ellice has free).
  alt := private.easy_dog_groomer(pet.id, svc.id, d);
  if svc.groomers_needed = 1 and alt is not null and not (alt = any (who))
     and not exists (select 1 from private.client_starts_for(pet.id, svc.id, d, who, false) t where t = starts) then
    who := array[alt];
    client_notes := concat_ws(E'\n', client_notes, 'Booked with Shauntra (easy small dog)'
      || case when (p ->> 'flagged') = 'true' then ': ⚠ flagged answers, check it suits Shauntra or move to Ellice' else '' end);
  end if;

  -- Fees owing (late cancels, late arrivals): shown and ticked before booking; 2 or more = a request (103).
  fees := private.open_fees(c.id); nfees := jsonb_array_length(fees);
  fees_total := coalesce((select sum((f ->> 'amount')::numeric) from jsonb_array_elements(fees) f), 0);
  if nfees > 0 and (p ->> 'feesOk') is distinct from 'true' then
    return jsonb_build_object('ok', false, 'error', 'fees', 'fees', fees);
  end if;
  if nfees > 0 then
    client_notes := concat_ws(E'\n', client_notes, 'Agreed online: ' || private.money_text(fees_total) || ' in fees owing goes on this visit');
  end if;

  late := private.days_late_for(pet.id, d);
  price := case when vip then 0 else private.price_for(pet.id, svc.id, late) end;  -- kept price if the pet has one
  first_visit := not exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                              where i.pet_id = pet.id and a.status = 'done');
  mode := coalesce((select value #>> '{}' from public.app_settings where key = 'client_booking'), 'approve');
  instant := nfees < 2 and not first_visit and not pet.needs_both_groomers and (vip or pet.estimate_hold is null) and (p ->> 'flagged') is distinct from 'true' and (mode = 'instant'
          or (mode = 'instant_on_plan' and exists (
                select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                 where i.pet_id = pet.id and a.status = 'done' and a.starts_at > starts - interval '56 days')));

  insert into public.appointments (client_id, starts_at, ends_at, status, source, notes)
  values (c.id, starts, starts + make_interval(mins => svc.planned_minutes),
          case when instant then 'booked' else 'requested' end, 'client',
          nullif(concat_ws(E'\n', client_notes, case when answers is not null then 'Online answers: ' || answers end,
                           case when (p ->> 'earlier') = 'true' then 'Wants an earlier time if one opens up' end), ''))
  returning id into appt;
  insert into public.appointment_items (appointment_id, pet_id, service_id, description, quoted_price, planned_minutes, notes, perk)
  values (appt, pet.id, svc.id, case when vip then '⭐ VIP free visit: nails, eyes & ears' else svc.name end, price, svc.planned_minutes,
          case when vip then null when late between 8 and 28 then 'Catch-up' when late > 28 then 'Reset' end,
          case when vip then 'vip_visit' end);
  foreach x in array who loop
    insert into public.appointment_staff (appointment_id, staff_id) values (appt, x);
  end loop;

  -- "Anything you don't want?" goes on the pet's staff notes too.
  if private.site_clean(p ->> 'dontWant') is not null then
    insert into public.pet_care_notes (pet_id, appointment_id, kind, body)
    values (pet.id, appt, 'owner_does_not_want', left(private.site_clean(p ->> 'dontWant'), 500));
  end if;

  -- A new client's first visit: tell the groomer(s) straight away, on the staff screen.
  if first_visit then
    foreach x in array who loop
      insert into public.staff_notes (author_id, to_id, body)
      values (null, x, left('🆕 New client booked online: ' || btrim(c.first_name || ' ' || coalesce(c.last_name, '')) || ' · '
        || pet.name || ' · ' || svc.name || ' · ' || to_char(starts at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM')
        || case when instant then '' else ' (waiting for approval)' end, 500));
    end loop;
  end if;

  insert into public.requests (kind, client_id, appointment_id, status, details)
  values ('appointment', c.id, appt, case when instant then 'approved' else 'pending' end, jsonb_build_object(
    'pet', pet.name, 'service', case when vip then '⭐ VIP free visit: nails, eyes & ears' else svc.name end,
    'summary', to_char(starts at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM'),
    'estimate', price, 'online', true, 'fees_owing', case when nfees > 0 then fees_total end,
    'notes', client_notes, 'answers', answers,
    'earlier', case when (p ->> 'earlier') = 'true' then 'Yes: tell them if an earlier time opens up' end, 'dontWant', left(private.site_clean(p ->> 'dontWant'), 500),
    'flags', nullif(left(private.site_clean(p ->> 'flagText'), 500), ''),
    'booked', case when instant then 'Booked instantly online'
                   when nfees >= 2 then 'Waiting for approval (' || nfees || ' fees owing, ' || private.money_text(fees_total) || ': have a word with them first)'
                   when pet.needs_both_groomers then 'Waiting for approval (' || pet.name || ' needs both Shauntra and Ellice: book you both)'
                   when pet.estimate_hold is not null then 'Waiting for approval (estimate pending: ' || pet.estimate_hold || ')'
                   when (p ->> 'flagged') = 'true' then 'Waiting for approval (flagged: see their answers)'
                   when first_visit then 'Waiting for approval (first visit)'
                   else 'Waiting for approval' end));

  return jsonb_build_object('ok', true, 'status', case when instant then 'booked' else 'requested' end,
    'when', to_char(starts at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'estimate', case when vip or pet.estimate_hold is null then price end,
    'service', case when vip then 'VIP free visit: nails, eyes & ears' else svc.name end, 'pet', pet.name,
    'fees', case when nfees > 0 then fees_total end);
end;
$function$;

-- ---------- Booking by text ----------
create or replace function private.helper_book(c clients, p_phone text, s text_sessions, p_pick integer)
 RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare start_txt text := s.data -> 'times' ->> (p_pick - 1); r jsonb; appt uuid; petname text;
begin
  select name into petname from public.pets where id = (s.data ->> 'pet')::uuid;
  if start_txt is null then
    perform private.helper_reply('handoff', c, p_phone);
    return;
  end if;
  r := public.site_book(jsonb_build_object('code', c.link_code, 'pet', s.data ->> 'pet', 'service', s.data ->> 'service',
                                           'start', start_txt, 'notes', 'Requested by text'));
  if not coalesce((r ->> 'ok')::boolean, false) then
    if r ->> 'error' = 'taken' then
      perform private.helper_offer(c, p_phone, (s.data ->> 'pet')::uuid, left(start_txt, 10)::date, 'taken');
    elsif r ->> 'error' in ('blocked', 'noshow_fee', 'fees') then   -- blocked, no-show fee to pay, or fees to agree to (103)
      delete from public.text_sessions where phone = p_phone;
      perform private.helper_reply('handoff', c, p_phone);
    else
      perform private.helper_reply('needs_details', c, p_phone, jsonb_build_object('pet', petname));
    end if;
    return;
  end if;
  -- Always a request for staff OK (even where online booking would be instant).
  select a.id into appt from public.appointments a
   where a.client_id = c.id and a.starts_at = (start_txt::timestamp at time zone 'America/Toronto') and a.source = 'client'
   order by a.created_at desc limit 1;
  if r ->> 'status' = 'booked' then
    update public.appointments set status = 'requested' where id = appt;
    update public.requests set status = 'pending', details = details || jsonb_build_object('booked', 'Requested by text (waiting for approval)')
     where appointment_id = appt and kind = 'appointment';
  else
    update public.requests set details = details || jsonb_build_object('booked', 'Requested by text (waiting for approval)')
     where appointment_id = appt and kind = 'appointment';
  end if;
  -- The helper's own "requested" reply replaces the automatic booking texts for this one.
  update public.messages set status = 'cancelled', error = 'Replaced by the text helper reply'
   where appointment_id = appt and status = 'queued' and template in ('approved', 'request_received');
  delete from public.text_sessions where phone = p_phone;
  perform private.helper_reply('requested', c, p_phone, jsonb_build_object('pet', petname,
    'day', trim(to_char(start_txt::timestamp, 'FMDay, FMMonth FMDD')),
    'time', lower(trim(to_char(start_txt::timestamp, 'FMHH12:MI AM')))));
end;
$function$;
