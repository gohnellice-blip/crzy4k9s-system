-- Paste-in 100: fees can be cleared (instant booking plan, step 3).
--
-- Found Dec 12: nothing ever cleared a fee. Staff were told "add to today's bill", but after cash-out
-- the fee stayed "owing" forever (it would be asked for again next visit). Now:
-- 1. Cash out: open fees are listed on the bill, ticked by default. Ticked fees become 'applied'
--    (added to that visit) when you record the payment.
-- 2. Paid on its own (e.g. a no-show fee paid before booking again): staff "Mark paid": e-Transfer,
--    debit, credit or cash (no cheques or anything else). Status 'paid', with how and when.
-- 3. Waive: staff can waive a fee with a short reason (it shows in the visit history).
-- Fees are added as-is, with no HST on top (the cash-out and the "ready" text now agree).
--    CHECK WITH YOUR ACCOUNTANT: if HST should be charged on these fees, it's a one-line change.

alter table public.balances drop constraint if exists balances_status_check;
alter table public.balances add constraint balances_status_check check (status in ('open', 'applied', 'paid', 'waived'));
alter table public.balances add column if not exists paid_method text
  check (paid_method is null or paid_method in ('etransfer', 'debit', 'credit', 'cash'));
alter table public.balances add column if not exists applied_to uuid references public.appointments (id) on delete set null;
alter table public.balances add column if not exists resolved_by uuid references auth.users (id) on delete set null;

-- Staff: a fee was paid on its own.
create or replace function public.staff_fee_paid(p_balance uuid, p_method text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if p_method not in ('etransfer', 'debit', 'credit', 'cash') then
    raise exception 'bad_method' using hint = 'e-Transfer, debit, credit or cash only.';
  end if;
  update public.balances set status = 'paid', paid_method = p_method, resolved_at = now(), resolved_by = (select auth.uid())
   where id = p_balance and status = 'open';
  if not found then raise exception 'not_open' using hint = 'That fee is already cleared.'; end if;
end;
$$;

-- Staff: waive a fee (reason required).
create or replace function public.staff_fee_waive(p_balance uuid, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if nullif(btrim(coalesce(p_reason, '')), '') is null then raise exception 'reason_needed' using hint = 'Add a short reason.'; end if;
  update public.balances set status = 'waived', resolved_at = now(), resolved_by = (select auth.uid()),
         reason = left(concat_ws(' · ', reason, 'Waived: ' || btrim(p_reason)), 500)
   where id = p_balance and status = 'open';
  if not found then raise exception 'not_open' using hint = 'That fee is already cleared.'; end if;
end;
$$;
revoke all on function public.staff_fee_paid(uuid, text), public.staff_fee_waive(uuid, text) from public, anon;
grant execute on function public.staff_fee_paid(uuid, text), public.staff_fee_waive(uuid, text) to authenticated;

-- Cash out: the fees ticked on the bill are added to this visit.
drop function if exists public.close_with_payment(uuid, jsonb);
create or replace function public.close_with_payment(p_appointment uuid, p_payments jsonb, p_fees uuid[] default '{}')
returns numeric language plpgsql security definer set search_path = '' as $$
declare paid numeric; cid uuid;
begin
  perform private.editable(p_appointment);
  perform set_config('crzy.price_reason', 'Closed (final price locked in)', true);
  update public.appointment_items set final_price = quoted_price
   where appointment_id = p_appointment and final_price is null and quoted_price is not null;
  perform set_config('crzy.price_reason', '', true);
  paid := public.close_appointment(p_appointment, p_payments);
  select client_id into cid from public.appointments where id = p_appointment;
  update public.balances set status = 'applied', applied_to = p_appointment, resolved_at = now(), resolved_by = (select auth.uid())
   where id = any (coalesce(p_fees, '{}')) and client_id = cid and status = 'open';
  return paid;
end;
$$;
revoke all on function public.close_with_payment(uuid, jsonb, uuid[]) from public, anon;
grant execute on function public.close_with_payment(uuid, jsonb, uuid[]) to authenticated;

-- The "ready" text total: the visit with HST, plus any fee as-is (matches the cash-out bill).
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
      hrs := extract(epoch from (a.starts_at - coalesce(nullif(current_setting('app.cancel_told_at', true), '')::timestamptz, private.cancel_told_at(p_appt)))) / 3600.0;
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
    body := replace(body, '{total}', private.money_text(round(private.visit_subtotal(p_appt) * 1.13, 2) + owing));  -- fees as-is, no HST on top (100)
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
$function$;
