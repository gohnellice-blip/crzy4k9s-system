-- Care Within Reach: no fees, ever; a no-show ends the place (Ellice, Dec 20: "confirming no penalizing or fees for
-- care program clients they just lose access to program. Late cancels get bumped back maybe? No shows get booted.").
--   * fee_decision: a program visit never has a cancellation, move or no-show fee (the staff screens, the client's
--     cancel screen and the "cancelled" text all read it). text_fill's fee line is 0 for program visits too.
--     Late arrivals already had no fee (20261220091000).
--   * A late cancel or move (under 48 hours), an unconfirmed visit released, or a late arrival we couldn't fit:
--     bottom of the waiting list (monthly pets: one more would end the place); a second one ends the place.
--   * A no-show ends the place right away, with its own text. The visits booked ahead are held 2 days (Forgive can
--     still save them), as for any place that ends on misses.
--   * Form v6 says so (her OK needed on the lines before merging).
-- Safe to run twice.

CREATE OR REPLACE FUNCTION private.fee_decision(p_appointment uuid, p_kind text, p_told_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.appointments; told timestamptz; hrs numeric; pct integer; total numeric; before_tax numeric; full_fee numeric;
        pass boolean; band text; why text; earlier numeric; policy_fee numeric; clean boolean; courtesy boolean;
begin
  select * into a from public.appointments where id = p_appointment;
  if a.id is null then return null; end if;
  -- Care Within Reach visit: never a fee (Ellice, Dec 20). A short-notice change or a no-show costs the family
  -- their place on the list or in the program instead (care_on_change), never money.
  if exists (select 1 from public.care_visits v where v.appointment_id = p_appointment) then
    told := case when p_kind = 'no_show' then now() else private.cancel_told_at(p_appointment, p_told_at) end;
    hrs := case when p_kind = 'no_show' then 0 else round(private.notice_hours(a.starts_at, told), 1) end;
    return jsonb_build_object('hours_notice', hrs, 'policy_percent', 0, 'total', private.appointment_total(p_appointment), 'full_fee', 0,
      'fee_before_hst', 0, 'pass_available', false, 'told_at', told,
      'reason', 'Care Within Reach visit: no fees. ' || case when p_kind = 'no_show' then 'A no-show ends the pet''s place in the program.'
                     when hrs >= 48 then hrs || ' h notice: nothing counts against them.'
                     else hrs || ' h notice: it counts as a missed visit (bottom of the list; a second one ends the place).' end,
      'earlier_fees', 0, 'policy_fee', 0, 'courtesy', false, 'clean_history', false, 'care', true);
  end if;
  total := private.appointment_total(p_appointment);
  if p_kind = 'no_show' then
    told := now(); hrs := 0; pct := 100; band := 'no-show';
  else
    told := private.cancel_told_at(p_appointment, p_told_at);
    hrs := round(private.notice_hours(a.starts_at, told), 1);   -- clock-change weekends: counted the kinder way
    pct := case when hrs >= 48 then 0 when hrs >= 24 then 50 else 100 end;
    band := case when hrs >= 48 then '48 h or more' when hrs >= 24 then '24 to 48 h' else 'under 24 h' end;
  end if;
  before_tax := round(total * pct / 100.0, 2);
  policy_fee := private.fee_hst(before_tax);
  -- Fees on one visit never total more than the visit's price (Ellice, Dec 18). A fee already charged on
  -- this visit (a short-notice move, a late arrival) counts toward this one, not on top of it.
  select coalesce(sum(b.amount), 0) into earlier from public.balances b
   where b.appointment_id = p_appointment and b.status <> 'waived'
     and b.kind in ('cancellation_fee', 'late_fee', 'no_show_fee');
  full_fee := greatest(0, least(policy_fee, private.fee_hst(total)) - earlier);
  if earlier > 0 and policy_fee > 0 then before_tax := round(full_fee / 1.13, 2); end if;
  -- One-time courtesy (Ellice, Dec 18): the first short-notice move or cancel in 12 months is waived for a
  -- client with a clean history. Clean = at least one finished visit with us, and in the last 12 months no
  -- no-show and no move or cancel under 48 hours (the salon's own cancels and old DaySmart records don't count).
  clean := private.clean_history(a.client_id);
  courtesy := p_kind = 'cancel' and full_fee > 0 and clean;
  pass := full_fee > 0 and not courtesy and private.vip_pass_applies(p_appointment);
  why := case when p_kind = 'no_show' then 'No-show: 100% of ' || private.money_text(total) || ' + HST = ' || private.money_text(full_fee) || '.'
              when pct = 0 then hrs || ' h notice: ' || band || ' = no fee.'
              else hrs || ' h notice: ' || band || ' = ' || pct || '% of ' || private.money_text(total) || ' = '
                   || private.money_text(round(total * pct / 100.0, 2)) || ' + HST = ' || private.money_text(policy_fee) || '.' end
      || case when earlier > 0 and policy_fee > 0 and full_fee > 0
                then ' ' || private.money_text(earlier) || ' in fees is already on this visit, so ' || private.money_text(full_fee) || ' more applies.'
              when earlier > 0 and policy_fee > 0
                then ' ' || private.money_text(earlier) || ' in fees is already on this visit and covers it: nothing more.'
              else '' end
      || case when courtesy then ' First short-notice change in 12 months: one-time courtesy, $0.'
              when p_kind = 'no_show' and clean and full_fee > 0 then ' Clean history: the one-time courtesy can cover this if they got back to us today.'
              else '' end
      || case when pass and p_kind = 'no_show' then ' VIP life happens pass is unused this year: it can cover this if they got back to us today.'
              when pass then ' VIP life happens pass (unused this year) covers it: $0.'
              when full_fee > 0 and (private.client_rewards(a.client_id) ->> 'member')::boolean then ' VIP pass already used this year.'
              else '' end;
  return jsonb_build_object('hours_notice', hrs, 'policy_percent', pct, 'total', total, 'full_fee', full_fee,
    'fee_before_hst', before_tax, 'pass_available', pass, 'told_at', told, 'reason', why,
    'earlier_fees', earlier, 'policy_fee', policy_fee,
    'courtesy', courtesy, 'clean_history', clean and full_fee > 0);
end;
$function$;

CREATE OR REPLACE FUNCTION private.text_fill(p_template text, p_appt uuid, p_client uuid, p_message text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare earlier numeric := 0; s jsonb := private.texting(); body text; c public.clients; a public.appointments;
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
    -- Late pickup (Dec 19): the time the pet is due to be picked up. Before the ready text has gone out, the same
    -- rule worked out from now: one grace period after the later of now and the booked end.
    body := replace(body, '{pickup_by}', lower(trim(to_char(coalesce(a.pickup_due_at,
              greatest(now(), a.ends_at) + make_interval(mins => private.late_pickup_setting('grace_minutes')::int))
              at time zone 'America/Toronto', 'FMHH12:MI AM'))));
    body := replace(body, '{cutoff}', trim(to_char(loc - interval '48 hours', 'FMDay')) || ' at ' ||
                                      lower(trim(to_char(loc - interval '48 hours', 'FMHH12:MI AM'))));
    -- Late-cancellation fee line (follows the policy: 24-48 hrs 50%, under 24 hrs 100%; none when we closed)
    if p_template = 'cancelled' then
      hrs := private.notice_hours(a.starts_at, coalesce(nullif(current_setting('app.cancel_told_at', true), '')::timestamptz, private.cancel_told_at(p_appt)));
      pct := case when coalesce(a.cancel_reason, '') like 'Salon closed%' or coalesce(a.cancel_reason, '') = 'Online request declined' then 0
                  when exists (select 1 from public.care_visits cv where cv.appointment_id = p_appt) then 0   -- program: no fees (Dec 20)
                  when hrs >= 48 then 0 when hrs >= 24 then 50 else 100 end;
      fee := private.fee_hst(round(private.visit_subtotal(p_appt) * pct / 100.0, 2));   -- + HST (101)
      -- VIP "life happens" pass used on this cancellation: no fee, and we say so.
      if exists (select 1 from public.balances b where b.appointment_id = p_appt and b.status = 'waived'
                  and b.reason like 'VIP life happens pass%') then
        fee := 0;
        body := replace(body, '{fee_line}', 'Your Life Happens Pass covers the late-cancellation fee this time. ');
      end if;
      -- Fees on one visit never total more than the visit: an earlier fee on it counts toward this one.
      select coalesce(sum(b.amount), 0) into earlier from public.balances b
       where b.appointment_id = p_appt and b.status <> 'waived' and b.kind in ('cancellation_fee', 'late_fee', 'no_show_fee');
      fee := greatest(0, fee - earlier);
      -- One-time courtesy on this cancellation: no fee, and we say so.
      if exists (select 1 from public.balances b where b.appointment_id = p_appt and b.status = 'waived'
                  and b.reason like 'One-time courtesy%') then
        fee := 0;
        body := replace(body, '{fee_line}', 'As a one-time courtesy, the late-cancellation fee is waived this time. ');
      end if;
      -- Staff chose "No fee this time" (Ellice, Dec 18): no fee, so no fee line.
      if exists (select 1 from public.balances b where b.appointment_id = p_appt and b.status = 'waived'
                  and b.reason like 'No fee this time%') then
        fee := 0;
      end if;
      body := replace(body, '{fee_line}', case when fee > 0 then
        'As agreed in our cancellation policy, a late-cancellation fee of ' || private.money_text(fee) ||
        case when earlier > 0 then '' else ' (' || pct || '% + HST)' end || ' applies and will be added to your next visit. ' else '' end);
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

-- Counting a miss. p_ends: a no-show, which ends the place right away.
drop function if exists private.care_apply_miss(uuid, text, uuid);
create or replace function private.care_apply_miss(p_member uuid, p_opening text, p_appt uuid, p_ends boolean default false)
returns void language plpgsql security definer set search_path = '' as $$
declare m public.care_members; lim int := coalesce((private.care_settings() ->> 'miss_limit')::int, 2); pet_name text; dates text; said text;
begin
  select * into m from public.care_members where id = p_member for update;
  if m.id is null or m.status in ('ended', 'declined') then return; end if;
  select name into pet_name from public.pets where id = m.pet_id;
  if p_ends or m.misses + 1 >= lim then
    update public.care_members set misses = misses + 1, status = 'ended',
           ended_reason = case when p_ends then 'Missed visit (no-show)' else 'Missed ' || (m.misses + 1) || ' visits' end,
           ended_at = now(), updated_at = now() where id = m.id;
    select string_agg(trim(to_char(a.starts_at at time zone 'America/Toronto', 'Mon FMDD')), ', ' order by a.starts_at) into dates
      from public.care_visits v join public.appointments a on a.id = v.appointment_id
     where v.member_id = m.id and v.kind = 'maintenance' and a.status = 'booked' and a.starts_at > now();
    said := p_opening || case when p_ends then ' Because there was no notice, ' || pet_name || '''s place in the Care Within Reach program has ended'
                              else ' This counts as a second missed visit, so ' || pet_name || '''s place in the program has ended' end
            || case when dates is not null then ', and these visits are cancelled: ' || dates || '.' else '.' end;
  else
    update public.care_members set misses = misses + 1, listed_before_miss = coalesce(listed_before_miss, listed_at),
           listed_at = case when status = 'ongoing' then listed_at else now() end, updated_at = now() where id = m.id;
    said := p_opening || ' This counts as a missed visit, so '
            || case when m.status = 'ongoing' then 'one more missed visit would end ' || pet_name || '''s place in the program.'
                    else pet_name || ' moves to the bottom of the Care Within Reach list.' end;
  end if;
  perform private.queue_text('care_missed', p_appt, m.client_id, now(), said);
end;
$$;
revoke all on function private.care_apply_miss(uuid, text, uuid, boolean) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION private.care_on_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v public.care_visits; m public.care_members; said text;
begin
  select * into v from public.care_visits where appointment_id = new.appointment_id;
  if v.appointment_id is null then return new; end if;
  select * into m from public.care_members where id = v.member_id for update;
  if new.kind = 'restored' then
    if v.miss_counted and v.released_at is null then
      update public.care_visits set miss_counted = false where appointment_id = v.appointment_id;
      update public.care_members set misses = greatest(misses - 1, 0), updated_at = now(),
             status = case when status = 'ended' and ended_reason like 'Missed %' then 'waiting' else status end,
             ended_reason = case when status = 'ended' and ended_reason like 'Missed %' then null else ended_reason end,
             ended_at = case when status = 'ended' and ended_reason like 'Missed %' then null else ended_at end
       where id = m.id;
    end if;
    return new;
  end if;
  if new.salon_asked or new.source = 'daysmart' then return new; end if;
  if coalesce(current_setting('care.no_miss', true), '') = 'on' then return new; end if;
  if (new.kind = 'no_show' or (new.kind in ('cancelled', 'moved') and coalesce(new.notice_hours, 999) < 48)) and not v.miss_counted then
    update public.care_visits set miss_counted = true where appointment_id = v.appointment_id;
    select p.name into said from public.pets p where p.id = m.pet_id;
    perform private.care_apply_miss(m.id,
      case when new.kind = 'no_show' then 'We missed ' || said || ' today.'
           else said || '''s Care Within Reach visit on ' || trim(to_char(coalesce(new.old_starts_at, (select a.starts_at from public.appointments a where a.id = new.appointment_id)) at time zone 'America/Toronto', 'FMDay, Mon FMDD'))
                || ' was ' || case when new.kind = 'moved' then 'moved' else 'cancelled' end || ' with less than 48 hours'' notice.' end,
      v.appointment_id, new.kind = 'no_show');
  end if;
  if new.kind = 'cancelled' and coalesce(new.notice_hours, 999) < 48 then
    begin
      perform private.care_offer_next(new.appointment_id);
    exception when others then null;   -- an offer hiccup must never stop a cancellation
    end;
  end if;
  return new;
end;
$function$;

revoke all on function private.care_on_change() from public, anon, authenticated;

-- Form v6 (wording awaiting her OK).
update public.app_settings
   set value = jsonb_set(value, '{points}', (
         select jsonb_agg(case when p ->> 0 = 'Missed visits'
                    then jsonb_build_array(p ->> 0, replace(p ->> 1,
                         'A missed visit, or a cancellation with less than 48 hours'' notice, moves you to the bottom of the waiting list and your spot is offered to the next pet. If it happens a second time, your pet''s place in the program ends.',
                         'A cancellation or change with less than 48 hours'' notice moves you to the bottom of the waiting list, and your spot is offered to the next pet. If it happens a second time, your pet''s place in the program ends. Not coming to a visit without telling us ends your pet''s place in the program. There are no cancellation or late fees in this program.'))
                  else p end order by o)
           from jsonb_array_elements(value -> 'points') with ordinality t(p, o)))
 where key = 'care_form';
update public.app_settings set value = jsonb_set(value, '{version}', to_jsonb('Care Within Reach form v6 - 2026-12-20'::text))
 where key = 'care_form' and value ->> 'version' = 'Care Within Reach form v5 - 2026-12-20';
