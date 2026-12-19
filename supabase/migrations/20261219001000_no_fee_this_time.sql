-- "No fee this time" and "We are cancelling" (Ellice, Dec 18: "yes").
--
-- 1. staff_cancel_no_fee: staff cancel a visit and choose no fee, with a reason (a pet's surgery, illness,
--    an emergency). The fee that would have applied is saved as a waived fee with the reason, so the
--    client's history shows it. The VIP pass is not spent. The cancel text carries no fee line.
-- 2. staff_no_show_no_fee: the same for a missed visit. No text is sent.
-- 3. staff_cancel_by_us: the salon cancels one visit. Never a fee. It is recorded the same way as a closed
--    day ("Salon closed: ..."), so it never counts against the client and no automatic text is sent.
-- 4. Rebooking after we cancelled: a groom booked within 21 days of the visit we cancelled is priced as if
--    it happened on the cancelled day (on-schedule stays on-schedule), and the VIP streak gets 21 more days.
--
-- No fee amount, percentage or price changes. Staff only.

create or replace function public.staff_cancel_no_fee(p_appointment uuid, p_why text, p_told_at timestamptz default null)
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments; d jsonb; why text := nullif(btrim(coalesce(p_why, '')), ''); told timestamptz;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if why is null then raise exception 'reason_needed' using hint = 'Add a short reason.'; end if;
  select * into a from public.appointments where id = p_appointment for update;
  if a.id is null or a.status <> 'booked' then
    raise exception 'not_cancellable' using hint = 'Only booked appointments can be cancelled.';
  end if;
  d := private.fee_decision(p_appointment, 'cancel', p_told_at);
  told := (d ->> 'told_at')::timestamptz;
  if (d ->> 'full_fee')::numeric > 0 then
    insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at, resolved_by)
    values (a.client_id, a.id, 'cancellation_fee', (d ->> 'full_fee')::numeric, 'waived',
            left('No fee this time: ' || why || ' · ' || (d ->> 'policy_percent') || '% would have applied ('
                 || (d ->> 'hours_notice') || ' hours notice)', 500),
            (select auth.uid()), now(), (select auth.uid()));
  end if;
  perform set_config('app.cancel_told_at', told::text, true);
  update public.appointments
     set status = 'cancelled', cancelled_at = now(), cancel_reason = left(why, 500)
   where id = p_appointment;
  perform set_config('app.cancel_told_at', '', true);
  insert into public.requests (kind, client_id, appointment_id, status, details, handled_at)
  values ('cancel', a.client_id, a.id, 'done',
          jsonb_build_object('hours_notice', (d ->> 'hours_notice')::numeric, 'fee_percent', 0, 'fee_amount', 0,
                             'by_staff', true, 'told_at', told, 'reason', d ->> 'reason', 'no_fee_this_time', why),
          now());
  update public.requests set status = 'approved', done = true, handled_at = now()
   where appointment_id = a.id and kind = 'cancel' and status = 'pending';
end;
$$;

create or replace function public.staff_no_show_no_fee(p_appointment uuid, p_why text)
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments; fee numeric; why text := nullif(btrim(coalesce(p_why, '')), '');
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if why is null then raise exception 'reason_needed' using hint = 'Add a short reason.'; end if;
  update public.appointments set status = 'no_show'
   where id = p_appointment and status = 'booked'
   returning * into a;
  if a.id is null then
    raise exception 'not_booked' using hint = 'Only booked appointments can be marked as a no-show.';
  end if;
  fee := private.fee_hst(private.appointment_total(p_appointment));
  if fee > 0 then
    insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at, resolved_by)
    values (a.client_id, a.id, 'no_show_fee', fee, 'waived',
            left('No fee this time: ' || why || ' · 100% would have applied (no-show)', 500),
            (select auth.uid()), now(), (select auth.uid()));
  end if;
end;
$$;

create or replace function public.staff_cancel_by_us(p_appointment uuid, p_why text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments; why text := coalesce(nullif(btrim(coalesce(p_why, '')), ''), 'we cancelled this visit');
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  select * into a from public.appointments where id = p_appointment for update;
  if a.id is null or a.status <> 'booked' then
    raise exception 'not_cancellable' using hint = 'Only booked appointments can be cancelled.';
  end if;
  update public.appointments
     set status = 'cancelled', cancelled_at = now(), cancel_reason = left('Salon closed: ' || why, 500)
   where id = p_appointment;
  insert into public.requests (kind, client_id, appointment_id, status, details, handled_at)
  values ('cancel', a.client_id, a.id, 'done',
          jsonb_build_object('fee_percent', 0, 'fee_amount', 0, 'by_staff', true, 'by_us', true, 'reason', why),
          now());
  update public.requests set status = 'approved', done = true, handled_at = now()
   where appointment_id = a.id and kind = 'cancel' and status = 'pending';
end;
$$;

revoke all on function public.staff_cancel_no_fee(uuid, text, timestamptz) from public, anon;
revoke all on function public.staff_no_show_no_fee(uuid, text) from public, anon;
revoke all on function public.staff_cancel_by_us(uuid, text) from public, anon;
grant execute on function public.staff_cancel_no_fee(uuid, text, timestamptz) to authenticated;
grant execute on function public.staff_no_show_no_fee(uuid, text) to authenticated;
grant execute on function public.staff_cancel_by_us(uuid, text) to authenticated;

-- Lateness for Catch-up pricing: a groom booked within 21 days of a visit WE cancelled counts as if it
-- happened on the cancelled day.
create or replace function private.days_late_for(p_pet uuid, p_day date)
returns integer language sql stable security definer set search_path = '' as $$
  with lg as (
    select max(private.local_date(a.starts_at)) as d
      from public.appointments a join public.appointment_items i on i.appointment_id = a.id
     where i.pet_id = p_pet and (a.status = 'done' or (a.status = 'booked' and a.ends_at < now()))
       and private.local_date(a.starts_at) <= p_day
       and private.is_groom_line(i.service_id, i.description)),
  ours as (
    select max(private.local_date(c.old_starts_at)) as d
      from public.visit_changes c join public.appointment_items i on i.appointment_id = c.appointment_id
     where i.pet_id = p_pet and c.kind = 'cancelled' and c.salon_asked and c.reason like 'Salon closed%'
       and private.is_groom_line(i.service_id, i.description)
       and private.local_date(c.old_starts_at) <= p_day
       and p_day - private.local_date(c.old_starts_at) <= 21)
  select greatest(0, coalesce(coalesce(case when ours.d > lg.d then ours.d end, p_day) - (lg.d + 42), 0))::integer
    from lg, ours
$$;

-- The cancel text: no fee line when staff chose "No fee this time".
CREATE OR REPLACE FUNCTION private.text_fill(p_template text, p_appt uuid, p_client uuid, p_message text DEFAULT NULL::text)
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
      hrs := extract(epoch from (a.starts_at - coalesce(nullif(current_setting('app.cancel_told_at', true), '')::timestamptz, private.cancel_told_at(p_appt)))) / 3600.0;
      pct := case when coalesce(a.cancel_reason, '') like 'Salon closed%' or coalesce(a.cancel_reason, '') = 'Online request declined' then 0
                  when hrs >= 48 then 0 when hrs >= 24 then 50 else 100 end;
      fee := private.fee_hst(round(private.visit_subtotal(p_appt) * pct / 100.0, 2));   -- + HST (101)
      -- VIP "life happens" pass used on this cancellation: no fee, and we say so.
      if exists (select 1 from public.balances b where b.appointment_id = p_appt and b.status = 'waived'
                  and b.reason like 'VIP life happens pass%') then
        fee := 0;
        body := replace(body, '{fee_line}', 'Your VIP "life happens" pass covers the late-cancellation fee this time. ');
      end if;
      -- Staff chose "No fee this time" (Ellice, Dec 18): no fee, so no fee line.
      if exists (select 1 from public.balances b where b.appointment_id = p_appt and b.status = 'waived'
                  and b.reason like 'No fee this time%') then
        fee := 0;
      end if;
      body := replace(body, '{fee_line}', case when fee > 0 then
        'As agreed in our cancellation policy, a late-cancellation fee of ' || private.money_text(fee) ||
        ' (' || pct || '% + HST) applies and will be added to your next visit. ' else '' end);
    end if;
    body := replace(body, '{fee}', private.money_text(private.visit_subtotal(p_appt)));
    select coalesce(sum(amount), 0) into owing from public.balances where client_id = p_client and status = 'open'
       and appointment_id is distinct from p_appt;
    body := replace(body, '{total}', private.money_text(round(private.visit_subtotal(p_appt) * 1.13, 2) + owing));  -- fees already include their HST (101)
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
  body := replace(body, '{site}', coalesce(s ->> 'site', 'https://app.crzy4k9s.ca/'));
  body := replace(body, '{next_open}', private.next_open_words(now()));
  body := replace(body, '{link}', coalesce(s ->> 'site', '') || case when c.link_code is not null then '?c=' || c.link_code else '' end);
  body := replace(body, '{message}', case when nullif(btrim(coalesce(p_message, '')), '') is null then ''
                                          when p_template in ('earlier', 'closed') then btrim(p_message)
                                          else btrim(p_message) || ' ' end);
  return body;
end;
$function$;

-- VIP streak: three more weeks to rebook after a visit we cancelled.
CREATE OR REPLACE FUNCTION private.client_rewards(p_client uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  s jsonb := coalesce((select value from public.app_settings where key = 'rewards'), '{}'::jsonb);
  needed int := coalesce((s ->> 'needed')::int, 6);
  plan_days int := 7 * coalesce((select nullif(how_often, 'help')::int from public.client_preferences where client_id = p_client), 6);
  r record; prev_day date; kept int := 0; broke text := null; last_kept date; grace int;
  gift text := case when coalesce((s ->> 'bandanas')::boolean, true)
                    then 'A yearly gift of your choice: a reversible bandana or a paw balm application'
                    else 'A yearly paw balm application' end;
  perks jsonb; pass_last timestamptz := private.vip_pass_used_since(p_client);
  late_at timestamptz := private.last_late_change(p_client);
begin
  for r in
    select private.local_date(a.starts_at) as day, a.status, a.starts_at
      from public.appointments a
     where a.client_id = p_client
       and (a.status in ('done', 'no_show') or (a.status = 'booked' and a.ends_at < now()))
       and not exists (select 1 from public.appointment_items i where i.appointment_id = a.id and i.perk = 'vip_visit')
     order by a.starts_at desc
  loop
    -- A late cancel or late move (under 48 h) starts the streak over, like a no-show (Ellice, Dec 11).
    if late_at is not null and r.starts_at < late_at then broke := 'late_change'; exit; end if;
    if r.status = 'no_show' then broke := 'no_show'; exit; end if;
    if prev_day is not null and r.day = prev_day then continue; end if;   -- two pets the same day = one visit
    grace := case when exists (select 1 from public.balances b where b.client_id = p_client and b.status = 'waived'
                                 and b.reason like 'VIP life happens pass%'
                                 and private.local_date(b.created_at) between r.day and prev_day) then 14 else 7 end;
    -- We cancelled a visit in this gap (Ellice, Dec 18): three more weeks to rebook without losing the streak.
    if exists (select 1 from public.visit_changes c where c.client_id = p_client and c.kind = 'cancelled' and c.salon_asked and c.reason like 'Salon closed%'
                and private.local_date(c.old_starts_at) between r.day and prev_day) then
      grace := grace + 21;
    end if;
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
$function$;
