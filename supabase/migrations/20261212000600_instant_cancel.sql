-- Paste-in 99: instant cancel for clients (instant booking plan, step 2) + last-groom choices 8 / 12 weeks.
--
-- 1. Clients cancel on their own, at once. No request, no waiting for us.
--    48 h or more: no fee. Under 48 h: they see the exact fee first (same math as the staff Cancel:
--    notice counts from when they told us, 50% / 100%, VIP "life happens" pass automatic) and accept it.
--    The fee goes on their account (added to the next visit). The cancel text goes out as always,
--    the slot opens, and the groomer gets a note on the staff Home.
-- 2. One cancel engine: private.cancel_core. Staff Cancel (public.cancel_appointment) and the client
--    cancel both use it, so the fee math and the records are always the same.
-- 3. Last-groom answer "More than 12 weeks" counts as a long time since the last groom
--    (choices now: 8 weeks or less · 12 weeks or less · more than 12 weeks · never).

create or replace function private.cancel_core(p_appointment uuid, p_confirmed_fee numeric, p_reason text default null,
                                               p_told_at timestamptz default null, p_use_pass boolean default true)
returns numeric language plpgsql security definer set search_path = '' as $$
declare a public.appointments; d jsonb; pass boolean; fee numeric; full_fee numeric; pct integer; hrs numeric; told timestamptz;
begin
  select * into a from public.appointments where id = p_appointment for update;
  if a.id is null or a.status <> 'booked' then
    raise exception 'not_cancellable' using hint = 'Only booked appointments can be cancelled.';
  end if;
  if not coalesce(p_use_pass, true) and not private.is_staff() then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  d := private.fee_decision(p_appointment, 'cancel', p_told_at);
  full_fee := (d ->> 'full_fee')::numeric; pct := (d ->> 'policy_percent')::integer;
  hrs := (d ->> 'hours_notice')::numeric; told := (d ->> 'told_at')::timestamptz;
  pass := (d ->> 'pass_available')::boolean and coalesce(p_use_pass, true);
  fee := case when pass then 0 else full_fee end;
  if fee <> p_confirmed_fee then
    raise exception 'fee_changed' using hint = 'The cancellation fee has changed. Show the new amount and ask again.';
  end if;
  if pass then
    insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at)
    values (a.client_id, a.id, 'cancellation_fee', full_fee, 'waived',
            'VIP life happens pass: ' || hrs || ' hours notice', (select auth.uid()), now());
  end if;

  perform set_config('app.cancel_told_at', told::text, true);   -- the cancel text and the history use the same time
  update public.appointments
     set status = 'cancelled', cancelled_at = now(), cancel_reason = left(p_reason, 500)
   where id = p_appointment
   returning * into a;
  perform set_config('app.cancel_told_at', '', true);

  if fee > 0 then
    insert into public.balances (client_id, appointment_id, kind, amount, reason, created_by)
    values (a.client_id, a.id, 'cancellation_fee', fee,
            pct || '% fee: cancelled with ' || hrs || ' hours notice (told us '
              || to_char(told at time zone 'America/Toronto', 'Dy Mon FMDD at FMHH12:MI AM') || ')'
              || case when (d ->> 'pass_available')::boolean then ' · VIP pass not used (staff chose to charge the fee)' else '' end,
            (select auth.uid()));
  end if;

  insert into public.requests (kind, client_id, appointment_id, status, details, handled_at)
  values ('cancel', a.client_id, a.id, 'done',
          jsonb_build_object('hours_notice', hrs, 'fee_percent', case when pass then 0 else pct end,
                             'fee_amount', fee, 'by_staff', private.is_staff(), 'told_at', told, 'reason', d ->> 'reason',
                             'vip_pass', case when pass then 'VIP life happens pass used: ' || private.money_text(full_fee) || ' fee waived' end),
          now());
  -- Any cancel request they sent earlier for this visit is answered by this.
  update public.requests set status = 'approved', done = true, handled_at = now()
   where appointment_id = a.id and kind = 'cancel' and status = 'pending';
  return fee;
end;
$$;
revoke all on function private.cancel_core(uuid, numeric, text, timestamptz, boolean) from public, anon, authenticated;

-- Staff Cancel: same as before (permission + preview check), now through the one engine.
create or replace function public.cancel_appointment(p_appointment uuid, p_confirmed_fee numeric, p_reason text default null,
                                                     p_told_at timestamptz default null, p_use_pass boolean default true)
returns numeric language plpgsql security definer set search_path = '' as $$
begin
  perform public.cancellation_preview(p_appointment, p_told_at);   -- who may cancel, and only booked visits
  return private.cancel_core(p_appointment, p_confirmed_fee, p_reason, p_told_at, p_use_pass);
end;
$$;

-- What the client sees before cancelling: the exact fee (or none), worked out right now.
create or replace function public.site_cancel_preview(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p ->> 'code'); a public.appointments; d jsonb;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  begin
    select * into a from public.appointments where id = (p ->> 'ticket')::uuid and client_id = c.id;
  exception when others then return jsonb_build_object('ok', false, 'error', 'noappointment');
  end;
  if a.id is null or a.status <> 'booked' or a.starts_at < now() then
    return jsonb_build_object('ok', false, 'error', 'noappointment');
  end if;
  d := private.fee_decision(a.id, 'cancel', null);
  return jsonb_build_object('ok', true,
    'hours', (d ->> 'hours_notice')::numeric,
    'percent', (d ->> 'policy_percent')::integer,
    'full_fee', (d ->> 'full_fee')::numeric,
    'pass', (d ->> 'pass_available')::boolean,
    'fee', case when (d ->> 'pass_available')::boolean then 0 else (d ->> 'full_fee')::numeric end);
end;
$$;

-- The client cancels. They must have seen and accepted the same fee (else 'fee_changed': show it again).
create or replace function public.site_cancel(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p ->> 'code'); a public.appointments; fee numeric;
        pets text; pet_ids jsonb; x uuid; who text;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if (p ->> 'acknowledged') is distinct from 'true' then return jsonb_build_object('ok', false, 'error', 'acknowledge'); end if;
  begin
    select * into a from public.appointments where id = (p ->> 'ticket')::uuid and client_id = c.id;
  exception when others then return jsonb_build_object('ok', false, 'error', 'noappointment');
  end;
  if a.id is null or a.status <> 'booked' or a.starts_at < now() then
    return jsonb_build_object('ok', false, 'error', 'noappointment');
  end if;
  begin
    fee := private.cancel_core(a.id, coalesce((p ->> 'fee')::numeric, -1), 'Cancelled online by client', null, true);
  exception
    when others then
      if sqlerrm = 'fee_changed' then return jsonb_build_object('ok', false, 'error', 'fee_changed'); end if;
      if sqlerrm = 'not_cancellable' then return jsonb_build_object('ok', false, 'error', 'noappointment'); end if;
      raise;
  end;
  select string_agg(distinct pp.name, ' & '), coalesce(jsonb_agg(distinct pp.id), '[]'::jsonb) into pets, pet_ids
    from public.appointment_items i join public.pets pp on pp.id = i.pet_id where i.appointment_id = a.id;
  who := btrim(coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, ''));
  -- The groomer(s) see it on the staff Home: a time just opened.
  for x in select staff_id from public.appointment_staff where appointment_id = a.id loop
    insert into public.staff_notes (author_id, to_id, body)
    values (null, x, left('Cancelled online: ' || who || ' · ' || coalesce(pets, 'pet') || ' · '
      || to_char(a.starts_at at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM')
      || case when fee > 0 then ' · fee ' || private.money_text(fee) || ' added to their account' else ' · no fee' end, 500));
  end loop;
  return jsonb_build_object('ok', true, 'fee', fee, 'pets', coalesce(pets, ''), 'pet_ids', pet_ids,
    'when', to_char(a.starts_at at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'));
end;
$$;
revoke all on function public.site_cancel_preview(jsonb), public.site_cancel(jsonb) from public;
grant execute on function public.site_cancel_preview(jsonb), public.site_cancel(jsonb) to anon, authenticated;

create or replace function public.site_recommend(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  pet public.pets;
  want text := coalesce(p ->> 'want', '');
  coat text := nullif(p ->> 'coat', '');
  concerns text[];
  reasons text[] := '{}';
  months numeric; gdays integer; last_nails integer;
  svc public.services; consult public.services;
  grooming boolean;
  last_svc public.services;
  flags text[] := '{}';
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  begin
    select * into pet from public.pets where id = (p ->> 'pet')::uuid and client_id = c.id and status = 'active' and species in ('dog', 'cat');
  exception when others then return jsonb_build_object('ok', false, 'error', 'pet');
  end;
  if pet.id is null then return jsonb_build_object('ok', false, 'error', 'pet'); end if;
  if exists (select 1 from public.pet_health h where h.pet_id = pet.id and h.rabies_status = 'not_vaccinated') then
    return jsonb_build_object('ok', false, 'error', 'rabies');
  end if;
  select coalesce(array_agg(x), '{}') into concerns
    from jsonb_array_elements_text(case when jsonb_typeof(p -> 'concerns') = 'array' then p -> 'concerns' else '[]'::jsonb end) x;

  -- "Same as last time": the last online service, re-picked for today's weight and coat.
  if want = 'same' then
    select s.* into last_svc from public.appointment_items i
      join public.appointments a on a.id = i.appointment_id
      join public.services s on s.id = i.service_id
     where i.pet_id = pet.id and a.status in ('done', 'booked') and s.active and s.online_bookable and not s.needs_consult
       and s.category in ('groom', 'bath_tidy', 'nails', 'program')
     order by a.starts_at desc limit 1;
    if last_svc.id is null then return jsonb_build_object('ok', false, 'error', 'nosame'); end if;
    want := case
      when last_svc.category = 'bath_tidy' then 'bath'
      when last_svc.category in ('groom', 'program') then 'full'
      when last_svc.name ilike 'Nail Trim and Then Some%' then 'nails_plus'
      when last_svc.name ilike '%Extraordinaire%' then 'ebb'
      else 'nails' end;
    coat := coalesce(coat, last_svc.coat_type, nullif(pet.coat_type, ''));
  end if;

  -- "Not sure" becomes one of the others.
  if want = 'unsure' then
    want := case p ->> 'help' when 'coat' then 'full' when 'fresh' then 'bath' when 'nails' then 'nails_plus' else 'talk' end;
  end if;
  if want = 'bath' and pet.species = 'cat' then want := 'full'; end if;  -- cats: full service
  if want not in ('full', 'bath', 'nails', 'nails_plus', 'ebb', 'talk') then
    return jsonb_build_object('ok', false, 'error', 'want');
  end if;

  -- Remember the coat answer (staff can always correct it).
  if coat is not null then
    if (pet.species = 'dog' and coat in ('full', 'short', 'shedding', 'curly_dense'))
       or (pet.species = 'cat' and coat in ('short_hair', 'long_hair', 'hairless')) then
      update public.pets set coat_type = coat where id = pet.id;
    else
      coat := null;
    end if;
  end if;

  months := private.pet_age_months(pet.id);
  gdays := private.days_since_groom(pet.id);
  grooming := want in ('full', 'bath');

  -- Puppies and kittens up to 8 months start with the program (nails-only stays nails).
  if months is not null and months <= 8 and want in ('full', 'bath', 'ebb') then
    want := 'program';
    grooming := false;
  end if;

  -- Any doubt → a look first.
  if want = 'talk' then reasons := reasons || 'talk'::text; end if;
  if 'skin' = any (concerns) then reasons := reasons || 'skin'::text; end if;
  if 'health' = any (concerns) then reasons := reasons || 'health'::text; end if;
  if 'nervous' = any (concerns) and want <> 'program' then reasons := reasons || 'nervous'::text; end if;
  -- Clearer questions (paste-in 98): the old ticks are split up; each part is its own flag (same rules as before).
  if 'lump' = any (concerns) then reasons := reasons || 'lump'::text; end if;
  if 'bite' = any (concerns) then reasons := reasons || 'bite'::text; end if;
  if 'meds' = any (concerns) then reasons := reasons || 'meds'::text; end if;
  if 'different' = any (concerns) then reasons := reasons || 'different'::text; end if;
  if 'matting' = any (concerns) and want in ('full', 'bath', 'ebb') then reasons := reasons || 'matting'::text; end if;
  if grooming and months is not null and months > 156 then reasons := reasons || 'senior'::text; end if;
  if grooming and pet.species = 'dog' and pet.weight_lbs > 60 then reasons := reasons || 'big'::text; end if;  -- over 60 lb: consult first
  if grooming and (gdays > 120 or (gdays is null and p ->> 'lastGroom' in ('over4', 'over10', 'over12', 'never'))) then
    reasons := reasons || 'long_time'::text;
  end if;
  if grooming and coat is null then reasons := reasons || 'coat'::text; end if;

  -- Ellice, Dec 3: let them book; the concerns go to us as flags instead of forcing a consult.
  flags := array(select r from unnest(reasons) r where r not in ('talk', 'big'));
  reasons := array(select r from unnest(reasons) r where r in ('talk', 'big'));
  if cardinality(reasons) = 0 and 'coat' = any (flags) then
    -- No coat answer: we can't pick the service, so a look first after all.
    reasons := array['coat'];
  end if;
  if cardinality(reasons) = 0 then
    if want = 'program' then
      select * into svc from public.services where active and online_bookable and category = 'program'
         and name ilike case when months <= 5 then '%up to 5 months%' else '%up to 8 months%' end limit 1;
    elsif want = 'full' then
      select * into svc from public.services where active and online_bookable and not needs_consult and category = 'groom'
         and species = pet.species and coat_type = coat
         and (max_lbs is null or pet.weight_lbs is null or max_lbs >= pet.weight_lbs)
       order by max_lbs nulls last limit 1;
    elsif want = 'bath' then
      select * into svc from public.services where active and online_bookable and not needs_consult and category = 'bath_tidy'
         and species = 'dog' and (max_lbs is null or pet.weight_lbs is null or max_lbs >= pet.weight_lbs)
       order by max_lbs nulls last limit 1;
    elsif want = 'nails' then
      -- Plan price when nails were done recently; single otherwise.
      select (current_date - max(private.local_date(a.starts_at)))::integer into last_nails
        from public.appointments a join public.appointment_items i on i.appointment_id = a.id
        join public.services s on s.id = i.service_id
       where i.pet_id = pet.id and a.status = 'done' and (s.category = 'nails' or s.is_nail_service);
      select * into svc from public.services where active and online_bookable and category = 'nails'
         and name = case when last_nails <= 35 then 'Nail Trim, 4-week plan'
                          when last_nails <= 63 then 'Nail Trim, up to 8-week plan'
                          else 'Nail Trim, single' end;
    elsif want = 'nails_plus' then
      select * into svc from public.services where active and online_bookable and name ilike 'Nail Trim and Then Some%' limit 1;
    elsif want = 'ebb' then
      select * into svc from public.services where active and online_bookable and category = 'nails'
         and name = case
           when pet.species = 'cat' and coalesce(pet.weight_lbs, 0) > 15 then 'Feline Nail Trim Extraordinaire, large cat'
           when pet.species = 'cat' then 'Feline Nail Trim Extraordinaire'
           when coalesce(pet.weight_lbs, 0) > 40 then 'Nail Trim Extraordinaire, dog over 40 lb'
           else 'Nail Trim Extraordinaire, dog up to 40 lb' end;
    end if;
    if svc.id is null then reasons := reasons || 'talk'::text; end if;
  end if;

  if cardinality(reasons) > 0 then
    select * into consult from public.services where active and online_bookable and category = 'consult' and base_price = 0
     order by sort_order limit 1;
    return jsonb_build_object('ok', true, 'outcome', 'look', 'reasons', to_jsonb(reasons), 'flags', to_jsonb(flags),
      'consult', case when consult.id is null then null
                      else jsonb_build_object('id', consult.id, 'name', consult.name, 'price', consult.base_price) end,
      -- The in-depth Specialist Consultation (paid, its own service): offered alongside the free meet & greet.
      'paidConsultPrice', (select base_price from public.services where active and category = 'consult' and base_price > 0
                            order by sort_order limit 1),
      'specialist', (select jsonb_build_object('id', s.id, 'name', s.name, 'price', s.base_price, 'minutes', s.planned_minutes)
                       from public.services s where s.active and s.online_bookable and s.category = 'consult' and s.base_price > 0
                      order by s.sort_order limit 1));
  end if;
  select * into consult from public.services where active and online_bookable and category = 'consult' and base_price = 0
   order by sort_order limit 1;
  return jsonb_build_object('ok', true, 'outcome', 'book', 'flags', to_jsonb(flags),
    'consult', case when consult.id is null or cardinality(flags) = 0 then null
                    else jsonb_build_object('id', consult.id, 'name', consult.name, 'price', consult.base_price) end,
    'service', jsonb_build_object('id', svc.id, 'name', svc.name, 'price', svc.base_price, 'minutes', svc.planned_minutes));
end;
$function$;
revoke all on function public.site_recommend(jsonb) from public;
grant execute on function public.site_recommend(jsonb) to anon, authenticated;
