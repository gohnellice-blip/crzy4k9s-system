-- Care Within Reach: late arrivals and the confirm timing (Ellice, Dec 20, break-it doc answers: "1 yes. 2 ... yes").
--
-- 1. Confirm timing: the "please reply C" nudge goes 48 hours before, and an unconfirmed visit is released 24 hours
--    before (counts as a missed visit, miss text, spot offered on). The switch itself (confirm_release) is not
--    touched here: it stays off until the system goes live (her standing rule, Dec 19).
-- 2. Late arrivals on program visits (no late fees in the program, BUILD_STATE decision 15):
--      * told us before the start time: groom if the day allows; if not, rebook, no miss, no fee.
--      * no notice and we fit them in: groom, note it for history only, no fee, no miss.
--      * no notice and no room: a missed visit (miss text), no fee.
--    Regular (paid) visits keep the existing late rules unchanged.
--    A "running late" text from a program family before the start time counts as telling us, and their helper
--    reply leaves out the regular fees (new helper text, awaiting her OK).
-- Safe to run twice.

update public.app_settings set value = value || '{"nudge_hours": 48, "confirm_hours": 24}'::jsonb where key = 'care_program';

alter table public.care_visits add column if not exists late_at timestamptz;      -- arrived late (history only)
alter table public.care_visits add column if not exists late_told_at timestamptz; -- told us before the start time

update public.app_settings set value = value
  || case when value ? 'late_care' then '{}'::jsonb else jsonb_build_object('late_care',
       'Thanks for letting us know, {first}! We''ve told your groomer. We''ll still do the visit if the day allows, and if we can''t fit it in, we''ll find you a new time. Drive safe!') end
 where key = 'helper_templates';

-- Program families: the "running late" reply without the regular fees, and the note that they told us.
create or replace function private.helper_reply(p_key text, c public.clients, p_phone text, p_vars jsonb default '{}'::jsonb, p_footer boolean default true)
returns uuid language plpgsql security definer set search_path = '' as $function$
declare body text; k text; s jsonb := private.texting(); new_id uuid; cv uuid;
begin
  if p_key = 'late' and c.id is not null then
    select v.appointment_id into cv from public.care_visits v join public.appointments a on a.id = v.appointment_id
     where a.client_id = c.id and a.status = 'booked' and a.starts_at between now() - interval '2 hours' and now() + interval '3 hours'
     order by abs(extract(epoch from a.starts_at - now())) limit 1;
    if cv is not null then
      update public.care_visits v set late_told_at = coalesce(v.late_told_at, now())
        from public.appointments a where a.id = v.appointment_id and v.appointment_id = cv and a.starts_at > now();
      if private.helper_text('late_care') is not null then p_key := 'late_care'; end if;
    end if;
  end if;
  body := private.helper_text(p_key);
  if body is null then return null; end if;
  if not coalesce((s ->> 'enabled')::boolean, false) or p_phone is null or not private.text_allowed(p_phone) then return null; end if;
  for k in select jsonb_object_keys(p_vars) loop
    body := replace(body, '{' || k || '}', coalesce(p_vars ->> k, ''));
  end loop;
  body := replace(body, '{first}', coalesce(nullif(regexp_replace(coalesce(c.first_name, ''), '^TEST\s+', ''), ''), 'there'));
  body := replace(body, '{link}', coalesce(s ->> 'site', '') || case when c.link_code is not null then '?c=' || c.link_code else '' end);
  body := replace(body, '{booklink}', case when c.id is not null then 'Book anytime: ' || coalesce(s ->> 'site', '') || '?c=' || coalesce(c.link_code, '')
                                           else 'To get started: ' || coalesce(s ->> 'site', '') end);
  body := replace(body, '{when}', case when private.is_open_at(now()) then '' else ', ' || private.next_open_words(now()) end);
  if p_footer then body := body || coalesce(private.helper_text('footer'), ''); end if;
  insert into public.messages (client_id, direction, phone, body, template, status, send_after)
  values (c.id, 'outgoing', p_phone, body, 'helper_' || p_key, 'queued', now())
  returning id into new_id;
  perform private.kick_sender();
  return new_id;
end;
$function$;

-- Missed-visit counting skips a cancel when this is set (a late family who told us, rebooked with no miss).
create or replace function private.care_on_change()
returns trigger language plpgsql security definer set search_path = '' as $$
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
      v.appointment_id);
  end if;
  if new.kind = 'cancelled' and coalesce(new.notice_hours, 999) < 48 then
    begin
      perform private.care_offer_next(new.appointment_id);
    exception when others then null;   -- an offer hiccup must never stop a cancellation
    end;
  end if;
  return new;
end;
$$;
revoke all on function private.care_on_change() from public, anon, authenticated;

-- The staff Late button. p_told: they told us before the start time (null = use what the system knows).
drop function if exists public.staff_late_arrival(uuid, boolean);
create or replace function public.staff_late_arrival(p_appointment uuid, p_fit boolean, p_told boolean default null)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare a public.appointments; total numeric; fee numeric; late numeric := private.fee_hst(20); pass boolean := false;
        v public.care_visits; told boolean; pet_name text;
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  select * into a from public.appointments where id = p_appointment;
  if a.id is null then raise exception 'That appointment no longer exists.'; end if;

  -- Care Within Reach visit: never a fee.
  select * into v from public.care_visits where appointment_id = a.id;
  if v.appointment_id is not null then
    told := coalesce(p_told, v.late_told_at is not null);
    update public.care_visits set late_at = coalesce(late_at, now()),
           late_told_at = case when told then coalesce(late_told_at, now()) else late_told_at end
     where appointment_id = a.id;
    if p_fit then
      return jsonb_build_object('ok', true, 'fee', 0, 'program', true, 'noted', true);
    end if;
    if a.status <> 'booked' then raise exception 'Only booked appointments can be cancelled.'; end if;
    perform set_config('app.no_texts', 'on', true);   -- they're at the door or on the phone with us
    perform set_config('care.no_miss', 'on', true);   -- counted (or not) here, not by the trigger
    update public.appointments
       set status = 'cancelled', cancelled_at = now(),
           cancel_reason = case when told then 'Late (told us first); couldn''t fit them in: rebook, no miss'
                                else 'Late without telling us; couldn''t fit them in' end
     where id = a.id;
    perform set_config('care.no_miss', '', true);
    perform set_config('app.no_texts', '', true);
    if not told and not v.miss_counted then
      update public.care_visits set miss_counted = true where appointment_id = a.id;
      select p.name into pet_name from public.care_members m join public.pets p on p.id = m.pet_id where m.id = v.member_id;
      perform private.care_apply_miss(v.member_id, 'We weren''t able to fit ' || pet_name || ' in today because of the late arrival.', a.id);
    end if;
    return jsonb_build_object('ok', true, 'fee', 0, 'program', true, 'miss', not told, 'rebook', told);
  end if;

  if p_fit then
    if exists (select 1 from public.balances where appointment_id = a.id and kind = 'late_fee') then
      return jsonb_build_object('ok', false, 'error', 'already');
    end if;
    insert into public.balances (client_id, appointment_id, kind, amount, reason, created_by)
    values (a.client_id, a.id, 'late_fee', late, 'Late arrival: more than 10 minutes late ($20 + HST)', (select auth.uid()));
    return jsonb_build_object('ok', true, 'fee', late);
  end if;

  if a.status <> 'booked' then raise exception 'Only booked appointments can be cancelled.'; end if;
  total := private.appointment_total(a.id);
  fee := private.fee_hst(round(total * 0.5, 2));
  if fee > 0 and private.vip_pass_applies(a.id) then
    pass := true;
    insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at)
    values (a.client_id, a.id, 'cancellation_fee', fee, 'waived', 'VIP life happens pass: too late to fit in', (select auth.uid()), now());
  end if;
  perform set_config('app.no_texts', 'on', true);   -- they're at the door: no cancel text
  update public.appointments
     set status = 'cancelled', cancelled_at = now(), cancel_reason = 'More than 20 minutes late; we couldn''t fit them in'
   where id = a.id;
  perform set_config('app.no_texts', '', true);
  if fee > 0 and not pass then
    insert into public.balances (client_id, appointment_id, kind, amount, reason, created_by)
    values (a.client_id, a.id, 'cancellation_fee', fee, '50% late cancellation + HST: more than 20 minutes late and we couldn''t fit them in', (select auth.uid()));
  end if;
  insert into public.requests (kind, client_id, appointment_id, status, details, handled_at)
  values ('cancel', a.client_id, a.id, 'done',
          jsonb_build_object('fee_percent', 50, 'fee_amount', case when pass then 0 else fee end, 'by_staff', true, 'late_arrival', true,
                             'vip_pass', case when pass then 'VIP life happens pass used: ' || private.money_text(fee) || ' fee waived' end),
          now());
  return jsonb_build_object('ok', true, 'fee', case when pass then 0 else fee end, 'vip_pass', pass);
end;
$function$;
revoke all on function public.staff_late_arrival(uuid, boolean, boolean) from public, anon;
grant execute on function public.staff_late_arrival(uuid, boolean, boolean) to authenticated;
