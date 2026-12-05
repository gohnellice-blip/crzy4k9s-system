-- =====================================================================
-- VIP: Very Important Pets (Ellice, Dec 5)
--
-- Plain English:
--   * The rewards program is renamed "VIP: Very Important Pets". Same rule:
--     6 visits in a row kept on time. Never a lower price.
--   * New perks (the list lives in app_settings 'rewards', so wording can
--     change without new code). Clients see them on their Home page.
--   * FREE VIP VISIT: nails, eyes & ears, once between grooms, for dogs and
--     cats. Booked from the client's Home page in a few taps (the usual
--     groomer for that pet: Ellice for dogs, Shauntra for cats). Shows as
--     "⭐ VIP free visit" at $0 on the staff screen.
--   * "LIFE HAPPENS" PASS: once every 12 months, a VIP's late-cancellation
--     fee is waived automatically (not no-shows). It's recorded as a waived
--     fee so it shows in their history, the cancel text says the pass
--     covered it, and the rebooked visit gets one extra week before it
--     counts as late (so the streak survives).
--   * YEARLY GIFT (bandana or paw balm application) and YEARLY SKIN & COAT
--     REPORT: staff see "due" on the appointment and tap when given.
--     Bandanas can be switched off when the stock runs out.
--   * BIRTHDAY TEXT for each VIP pet with a birthday on file (10 am).
--   * MILESTONES: staff are reminded at the 10th and 25th visit in a row
--     to write a personal note.
--   * Calendar 6 weeks early, Saturday/evening first pick, December holiday
--     spot, first text for cancellations and the household waitlist skip
--     are listed perks Shauntra and Ellice honour; the 2027 board will
--     build them in.
-- =====================================================================

update public.app_settings set value = value || jsonb_build_object(
  'name', 'VIP: Very Important Pets',
  'needed', 6,
  'bandanas', true,
  'early_weeks', 6,
  'perks', jsonb_build_array(
    'A free nails, eyes & ears visit between grooms (book it right here)',
    'First pick of Saturday and evening spots',
    'Next year''s calendar opens to you 6 weeks before everyone else',
    'A guaranteed spot over the December holidays',
    'First text when a cancellation opens up a spot',
    'New pets in your household skip our new-client waitlist',
    'A "life happens" pass: one late cancellation forgiven each year, and your streak stays safe',
    'A detailed yearly skin and coat report for each pet',
    '{gift}',
    'A birthday text for each pet, and a personal note from your groomer at 10 and 25 visits'))
 where key = 'rewards';

-- Free visits are marked on the visit line.
alter table public.appointment_items add column if not exists perk text check (perk is null or perk in ('vip_visit'));
comment on column public.appointment_items.perk is 'vip_visit = the VIP free nails, eyes & ears visit ($0).';

-- Yearly gift and skin & coat report: what was given, when, by whom.
create table if not exists public.vip_perks_given (
  id             uuid primary key default gen_random_uuid(),
  pet_id         uuid not null references public.pets (id) on delete cascade,
  kind           text not null check (kind in ('gift_bandana', 'gift_balm', 'coat_report')),
  appointment_id uuid references public.appointments (id) on delete set null,
  given_on       date not null default ((now() at time zone 'America/Toronto')::date),
  given_by       uuid references auth.users (id) on delete set null default auth.uid(),
  created_at     timestamptz not null default now()
);
create index if not exists vip_perks_given_pet_idx on public.vip_perks_given (pet_id);
alter table public.vip_perks_given enable row level security;
drop policy if exists "staff: full access" on public.vip_perks_given;
create policy "staff: full access" on public.vip_perks_given for all to authenticated
  using ((select private.is_staff())) with check ((select private.is_staff()));
grant select, insert, update, delete on public.vip_perks_given to authenticated;
revoke all on public.vip_perks_given from anon;

create or replace function private.vip_service() returns uuid
language sql stable security definer set search_path = '' as $$
  select id from public.services where active and online_bookable and name ilike 'Nail Trim and Then Some%'
   order by sort_order limit 1
$$;
revoke all on function private.vip_service() from public;

-- The "life happens" pass: one waived late-cancel per 12 months, VIPs only.
create or replace function private.vip_pass_used_since(p_client uuid) returns timestamptz
language sql stable security definer set search_path = '' as $$
  select max(created_at) from public.balances
   where client_id = p_client and status = 'waived' and reason like 'VIP life happens pass%'
$$;
revoke all on function private.vip_pass_used_since(uuid) from public;

-- The streak (same rule as before), plus: a rebooked visit after a pass gets one extra week.
create or replace function private.client_rewards(p_client uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  s jsonb := coalesce((select value from public.app_settings where key = 'rewards'), '{}'::jsonb);
  needed int := coalesce((s ->> 'needed')::int, 6);
  plan_days int := 7 * coalesce((select nullif(how_often, 'help')::int from public.client_preferences where client_id = p_client), 6);
  r record; prev_day date; kept int := 0; broke text := null; last_kept date; grace int;
  gift text := case when coalesce((s ->> 'bandanas')::boolean, true)
                    then 'A yearly gift of your choice: a reversible bandana or a paw balm application'
                    else 'A yearly paw balm application' end;
  perks jsonb; pass_last timestamptz := private.vip_pass_used_since(p_client);
begin
  for r in
    select private.local_date(a.starts_at) as day, a.status
      from public.appointments a
     where a.client_id = p_client
       and (a.status in ('done', 'no_show') or (a.status = 'booked' and a.ends_at < now()))
       and not exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.perk = 'vip_visit')
     order by a.starts_at desc
  loop
    if r.status = 'no_show' then broke := 'no_show'; exit; end if;
    if prev_day is not null and r.day = prev_day then continue; end if;   -- two pets the same day = one visit
    grace := case when exists (select 1 from public.balances b where b.client_id = p_client and b.status = 'waived'
                                 and b.reason like 'VIP life happens pass%'
                                 and private.local_date(b.created_at) between r.day and prev_day) then 14 else 7 end;
    if prev_day is not null and (prev_day - r.day) > plan_days + grace then
      kept := kept - 1;                     -- the visit after this one came more than a week late: it doesn't count
      broke := 'late'; exit;
    end if;
    kept := kept + 1;
    if last_kept is null then last_kept := r.day; end if;
    prev_day := r.day;
  end loop;
  select coalesce(jsonb_agg(case when x #>> '{}' = '{gift}' then to_jsonb(gift) else x end), '[]'::jsonb)
    into perks from jsonb_array_elements(coalesce(s -> 'perks', '[]'::jsonb)) x;
  return jsonb_build_object('name', coalesce(s ->> 'name', 'Rewards'), 'needed', needed, 'kept', kept,
    'member', kept >= needed, 'to_go', greatest(needed - kept, 0), 'perks', perks,
    'plan_weeks', plan_days / 7, 'reset_by', broke, 'last_visit', last_kept,
    'pass_ready', kept >= needed and (pass_last is null or pass_last < now() - interval '365 days'),
    'bandanas', coalesce((s ->> 'bandanas')::boolean, true),
    'milestone', case when kept in (10, 25) then kept end);
end;
$$;
revoke all on function private.client_rewards(uuid) from public;

-- Free visit status for one pet: ok / not_member / no_groom (no groom yet) / used (already had or booked one since the last groom).
create or replace function private.vip_visit_status(p_pet uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
declare pet public.pets; last_groom timestamptz;
begin
  select * into pet from public.pets where id = p_pet and status = 'active';
  if pet.id is null then return 'not_member'; end if;
  if not (private.client_rewards(pet.client_id) ->> 'member')::boolean then return 'not_member'; end if;
  select max(a.starts_at) into last_groom
    from public.appointment_items i join public.appointments a on a.id = i.appointment_id
    join public.services s on s.id = i.service_id
   where i.pet_id = p_pet and s.category in ('groom', 'bath_tidy')
     and (a.status = 'done' or (a.status = 'booked' and a.ends_at < now()));
  if last_groom is null then return 'no_groom'; end if;
  if exists (select 1 from public.appointment_items i join public.appointments a on a.id = i.appointment_id
              where i.pet_id = p_pet and i.perk = 'vip_visit' and a.status in ('requested', 'booked', 'done')
                and a.starts_at > last_groom) then
    return 'used';
  end if;
  return 'ok';
end;
$$;
revoke all on function private.vip_visit_status(uuid) from public;

-- The client's page: status, perks, and each pet's free visit.
create or replace function public.site_rewards(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code); r jsonb;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  r := private.client_rewards(c.id);
  return jsonb_build_object('ok', true) || r || jsonb_build_object(
    'service', case when (r ->> 'member')::boolean then private.vip_service() end,
    'pets', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'species', p.species,
                        'free_visit', private.vip_visit_status(p.id)) order by p.name)
                        from public.pets p where p.client_id = c.id and p.status = 'active' and p.merged_into is null
                         and (r ->> 'member')::boolean), '[]'::jsonb));
end;
$$;
revoke all on function public.site_rewards(text) from public;
grant execute on function public.site_rewards(text) to anon, authenticated;

-- Staff: status for one client, with what's due for each pet.
create or replace function public.staff_rewards(p_client uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare r jsonb;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  r := private.client_rewards(p_client);
  return r || jsonb_build_object('pets', coalesce((select jsonb_agg(jsonb_build_object(
      'id', p.id, 'name', p.name,
      'gift_due', not exists (select 1 from public.vip_perks_given g where g.pet_id = p.id and g.kind like 'gift_%'
                               and g.given_on > (now() at time zone 'America/Toronto')::date - 365),
      'report_due', not exists (select 1 from public.vip_perks_given g where g.pet_id = p.id and g.kind = 'coat_report'
                               and g.given_on > (now() at time zone 'America/Toronto')::date - 365)) order by p.name)
    from public.pets p where p.client_id = p_client and p.status = 'active' and p.merged_into is null), '[]'::jsonb));
end;
$$;
revoke all on function public.staff_rewards(uuid) from public, anon;
grant execute on function public.staff_rewards(uuid) to authenticated;

-- Staff: record a gift or report given.
create or replace function public.staff_vip_given(p_pet uuid, p_kind text, p_appt uuid default null)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  insert into public.vip_perks_given (pet_id, kind, appointment_id, given_by) values (p_pet, p_kind, p_appt, auth.uid());
end;
$$;
revoke all on function public.staff_vip_given(uuid, text, uuid) from public, anon;
grant execute on function public.staff_vip_given(uuid, text, uuid) to authenticated;

-- Staff: bandanas in stock or not.
create or replace function public.staff_vip_bandanas(p_on boolean)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  update public.app_settings set value = value || jsonb_build_object('bandanas', p_on) where key = 'rewards';
end;
$$;
revoke all on function public.staff_vip_bandanas(boolean) from public, anon;
grant execute on function public.staff_vip_bandanas(boolean) to authenticated;

-- ---------- the "life happens" pass on cancellations ----------
create or replace function private.vip_pass_applies(p_appointment uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((private.client_rewards(a.client_id) ->> 'pass_ready')::boolean, false)
    from public.appointments a where a.id = p_appointment
$$;
revoke all on function private.vip_pass_applies(uuid) from public;

create or replace function public.cancellation_preview(p_appointment uuid)
returns table (hours_notice numeric, fee_percent integer, fee_amount numeric, appointment_total numeric)
language plpgsql stable security definer set search_path = '' as $$
declare a public.appointments; hrs numeric; pct integer; total numeric;
begin
  if not private.can_act_on(p_appointment) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  select * into a from public.appointments where id = p_appointment;
  if a.status <> 'booked' then
    raise exception 'not_cancellable' using hint = 'Only booked appointments can be cancelled.';
  end if;
  hrs := round(extract(epoch from (a.starts_at - now())) / 3600.0, 1);
  pct := case when hrs >= 48 then 0 when hrs >= 24 then 50 else 100 end;
  total := private.appointment_total(p_appointment);
  if pct > 0 and total > 0 and private.vip_pass_applies(p_appointment) then pct := 0; end if;  -- VIP pass
  return query select hrs, pct, round(total * pct / 100.0, 2), total;
end;
$$;

create or replace function public.cancel_appointment(p_appointment uuid, p_confirmed_fee numeric, p_reason text default null)
returns numeric language plpgsql security definer set search_path = '' as $$
declare a public.appointments; p record; hrs numeric; full_fee numeric; pass boolean := false;
begin
  select * into p from public.cancellation_preview(p_appointment);
  if p.fee_amount <> p_confirmed_fee then
    raise exception 'fee_changed' using hint = 'The cancellation fee has changed. Show the new amount and ask again.';
  end if;
  -- Was a late fee due that the VIP pass covers? Record it as waived first, so the cancel text can say so.
  select * into a from public.appointments where id = p_appointment;
  hrs := extract(epoch from (a.starts_at - now())) / 3600.0;
  full_fee := round(p.appointment_total * (case when hrs >= 48 then 0 when hrs >= 24 then 50 else 100 end) / 100.0, 2);
  if p.fee_amount = 0 and full_fee > 0 and private.vip_pass_applies(p_appointment) then
    pass := true;
    insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at)
    values (a.client_id, a.id, 'cancellation_fee', full_fee, 'waived',
            'VIP life happens pass: ' || round(p.hours_notice, 1) || ' hours notice', (select auth.uid()), now());
  end if;

  update public.appointments
     set status = 'cancelled', cancelled_at = now(), cancel_reason = left(p_reason, 500)
   where id = p_appointment
   returning * into a;

  if p.fee_amount > 0 then
    insert into public.balances (client_id, appointment_id, kind, amount, reason, created_by)
    values (a.client_id, a.id, 'cancellation_fee', p.fee_amount,
            p.fee_percent || '% fee: cancelled with ' || p.hours_notice || ' hours notice',
            (select auth.uid()));
  end if;

  insert into public.requests (kind, client_id, appointment_id, status, details, handled_at)
  values ('cancel', a.client_id, a.id, 'done',
          jsonb_build_object('hours_notice', p.hours_notice, 'fee_percent', p.fee_percent,
                             'fee_amount', p.fee_amount, 'by_staff', private.is_staff(),
                             'vip_pass', case when pass then 'VIP life happens pass used: ' || private.money_text(full_fee) || ' fee waived' end),
          now());
  return p.fee_amount;
end;
$$;
revoke all on function public.cancellation_preview(uuid) from public, anon;
revoke all on function public.cancel_appointment(uuid, numeric, text) from public, anon;
grant execute on function public.cancellation_preview(uuid) to authenticated;
grant execute on function public.cancel_appointment(uuid, numeric, text) to authenticated;

-- The cancel text says when the pass covered the fee.
create or replace function private.text_fill(p_template text, p_appt uuid, p_client uuid, p_message text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s jsonb := private.texting(); body text; c public.clients; a public.appointments;
        pets text; groomer text; loc timestamp; hrs numeric; pct int; fee numeric; owing numeric; last_visit timestamptz;
        plan_end timestamptz; plan_count int;
begin
  body := (select value ->> p_template from public.app_settings where key = 'text_templates');
  if body is null then return null; end if;
  select * into c from public.clients where id = p_client;
  if p_appt is not null then
    select * into a from public.appointments where id = p_appt;
    select string_agg(distinct p.name, ' & ') into pets
      from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = p_appt;
    select string_agg(distinct st.display_name, ' & ') into groomer
      from public.appointment_staff x join public.staff st on st.id = x.staff_id where x.appointment_id = p_appt;
    loc := a.starts_at at time zone 'America/Toronto';
    body := replace(body, '{day}', trim(to_char(loc, 'FMDay, FMMonth FMDD')));
    body := replace(body, '{time}', lower(trim(to_char(loc, 'FMHH12:MI AM'))));
    body := replace(body, '{cutoff}', trim(to_char(loc - interval '48 hours', 'FMDay')) || ' at ' ||
                                      lower(trim(to_char(loc - interval '48 hours', 'FMHH12:MI AM'))));
    -- Late-cancellation fee line (follows the policy: 24-48 hrs 50%, under 24 hrs 100%; none when we closed)
    if p_template = 'cancelled' then
      hrs := extract(epoch from (a.starts_at - coalesce(a.cancelled_at, now()))) / 3600.0;
      pct := case when coalesce(a.cancel_reason, '') like 'Salon closed%' or coalesce(a.cancel_reason, '') = 'Online request declined' then 0
                  when hrs >= 48 then 0 when hrs >= 24 then 50 else 100 end;
      fee := round(private.visit_subtotal(p_appt) * pct / 100.0, 2);
      -- VIP "life happens" pass used on this cancellation: no fee, and we say so.
      if exists (select 1 from public.balances b where b.appointment_id = p_appt and b.status = 'waived'
                  and b.reason like 'VIP life happens pass%') then
        fee := 0;
        body := replace(body, '{fee_line}', 'Your VIP "life happens" pass covers the late-cancellation fee this time. ');
      end if;
      body := replace(body, '{fee_line}', case when fee > 0 then
        'As agreed in our cancellation policy, a late-cancellation fee of ' || private.money_text(fee) ||
        ' (' || pct || '%) applies and will be added to your next visit. ' else '' end);
    end if;
    body := replace(body, '{fee}', private.money_text(private.visit_subtotal(p_appt)));
    select coalesce(sum(amount), 0) into owing from public.balances where client_id = p_client and status = 'open'
       and appointment_id is distinct from p_appt;
    body := replace(body, '{total}', private.money_text(round((private.visit_subtotal(p_appt) + owing) * 1.13, 2)));
  end if;
  -- Weeks since the last finished visit
  select max(ap.starts_at) into last_visit from public.appointments ap where ap.client_id = p_client and ap.status = 'done';
  body := replace(body, '{weeks}', coalesce(floor(extract(epoch from now() - last_visit) / 604800)::int::text, 'a few'));
  if pets is null then
    select string_agg(p.name, ' & ' order by p.name) into pets from public.pets p
     where p.client_id = p_client and p.status = 'active' and p.merged_into is null;
  end if;
  -- Year plan: last booked visit and count
  if p_template = 'plan_saved' then
    select max(ap.starts_at), count(*) into plan_end, plan_count from public.appointments ap
     where ap.client_id = p_client and ap.status = 'booked' and ap.starts_at > now();
    body := replace(body, '{plan_end}', coalesce(trim(to_char(plan_end at time zone 'America/Toronto', 'FMMonth FMDD, YYYY')), 'next year'));
    body := replace(body, '{plan_count}', coalesce(plan_count, 0)::text);
  end if;
  body := replace(body, '{first}', coalesce(nullif(regexp_replace(coalesce(c.first_name, ''), '^TEST\s+', ''), ''), 'there'));
  body := replace(body, '{pets}', coalesce(pets, 'your pet'));
  body := replace(body, '{groomer}', coalesce(groomer, 'us'));
  body := replace(body, '{calls}', coalesce(s ->> 'calls', '(905) 960-2142'));
  body := replace(body, '{pay_email}', coalesce(s ->> 'pay_email', 'crzy4k9s@gmail.com'));
  body := replace(body, '{site}', coalesce(s ->> 'site', 'https://crzy4k9s-system.pages.dev/'));
  body := replace(body, '{next_open}', private.next_open_words(now()));
  body := replace(body, '{link}', coalesce(s ->> 'site', '') || case when c.link_code is not null then '?c=' || c.link_code else '' end);
  body := replace(body, '{message}', case when nullif(btrim(coalesce(p_message, '')), '') is null then ''
                                          when p_template in ('earlier', 'closed') then btrim(p_message)
                                          else btrim(p_message) || ' ' end);
  return body;
end;
$function$
;


-- Online booking: VIP free visits are $0 and marked as a perk.
create or replace function public.site_book(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  pet public.pets; svc public.services;
  starts timestamptz; d date; late integer; mode text; instant boolean; first_visit boolean;
  who uuid[]; appt uuid; price numeric; x uuid;
  today date := (now() at time zone 'America/Toronto')::date;
  answers text := left(private.site_clean(p ->> 'answers'), 800);
  client_notes text := nullif(left(btrim(coalesce(p ->> 'notes', '')), 500), '');
  vip boolean := (p ->> 'vip') = 'true';
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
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

  late := private.days_late_for(pet.id, d);
  price := case when vip then 0 else private.price_for(pet.id, svc.id, late) end;  -- kept price if the pet has one
  first_visit := not exists (select 1 from public.appointments a join public.appointment_items i on i.appointment_id = a.id
                              where i.pet_id = pet.id and a.status = 'done');
  mode := coalesce((select value #>> '{}' from public.app_settings where key = 'client_booking'), 'approve');
  instant := not first_visit and (vip or pet.estimate_hold is null) and (p ->> 'flagged') is distinct from 'true' and (mode = 'instant'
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
    'estimate', price, 'online', true,
    'notes', client_notes, 'answers', answers,
    'earlier', case when (p ->> 'earlier') = 'true' then 'Yes: tell them if an earlier time opens up' end, 'dontWant', left(private.site_clean(p ->> 'dontWant'), 500),
    'flags', nullif(left(private.site_clean(p ->> 'flagText'), 500), ''),
    'booked', case when instant then 'Booked instantly online'
                   when pet.estimate_hold is not null then 'Waiting for approval (estimate pending: ' || pet.estimate_hold || ')'
                   when (p ->> 'flagged') = 'true' then 'Waiting for approval (flagged: see their answers)'
                   when first_visit then 'Waiting for approval (first visit)'
                   else 'Waiting for approval' end));

  return jsonb_build_object('ok', true, 'status', case when instant then 'booked' else 'requested' end,
    'when', to_char(starts at time zone 'America/Toronto', 'FMDay, Mon FMDD "at" FMHH12:MI AM'),
    'estimate', case when vip or pet.estimate_hold is null then price end,
    'service', case when vip then 'VIP free visit: nails, eyes & ears' else svc.name end, 'pet', pet.name);
end;
$$;


-- ---------- birthdays ----------
update public.app_settings set value = value || jsonb_build_object(
  'vip_birthday', 'Happy birthday, {message}🎂 From Shauntra and Ellice, thank you for being one of our Very Important Pets! - Crzy4k9s & Cats 2 (calls: {calls}). Reply STOP to opt out.')
 where key = 'text_templates';

create or replace function private.queue_vip_birthdays() returns integer
language plpgsql security definer set search_path = '' as $$
declare p record; n integer := 0; today date := (now() at time zone 'America/Toronto')::date;
begin
  if not coalesce((private.texting() ->> 'enabled')::boolean, false) then return 0; end if;
  for p in
    select pt.id, pt.name, pt.client_id from public.pets pt
     where pt.status = 'active' and pt.merged_into is null and pt.birth_date is not null
       and extract(month from pt.birth_date) = extract(month from today)
       and extract(day from pt.birth_date) = extract(day from today)
  loop
    continue when not (private.client_rewards(p.client_id) ->> 'member')::boolean;
    continue when exists (select 1 from public.messages m where m.client_id = p.client_id and m.template = 'vip_birthday'
                           and m.created_at > now() - interval '300 days' and m.body like '%' || p.name || '%');
    perform private.queue_text('vip_birthday', null, p.client_id, now(), p.name);
    n := n + 1;
  end loop;
  return n;
end;
$$;
revoke all on function private.queue_vip_birthdays() from public;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'vip-birthdays';
    perform cron.schedule('vip-birthdays', '0 15 * * *', 'select private.queue_vip_birthdays();');  -- 10 am Toronto (11 am in summer)
  end if;
end $$;
