-- Paste-in 71 (Dec 6, 2026): VIP pass, birthdays, client sign-in.
-- 1. VIP "life happens" pass: once a year, ONE of: a late cancellation (as before, automatic), OR a no-show
--    where the client gets back to us the same day (staff choose it on the No-show button). No fee, streak kept.
-- 2. Birthdays: no more birthday text. VIPs get a birthday photo + birthday bandana at their visit in the
--    pet's birthday month (announced in the perks; staff see a 🎂 reminder on the appointment).
-- (Paste-in 71 also turns on client sign-in: app_settings client_login_required = true. That's a setting, not
--  saved here, because the test suite runs with sign-in off.)

-- ---------- 1. VIP pass also covers a same-day-reply no-show ----------
create or replace function public.staff_vip_pass_ready(p_appointment uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return private.vip_pass_applies(p_appointment);
end;
$$;
revoke all on function public.staff_vip_pass_ready(uuid) from public, anon;
grant execute on function public.staff_vip_pass_ready(uuid) to authenticated;

-- p_vip_pass = true: they got back to us the same day and their VIP pass is unused this year.
-- The visit is recorded as cancelled (not a no-show), so their streak is kept, and the fee is recorded as waived.
create or replace function public.mark_no_show(p_appointment uuid, p_vip_pass boolean)
returns numeric language plpgsql security definer set search_path = '' as $$
declare a public.appointments; total numeric;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  if not coalesce(p_vip_pass, false) then return public.mark_no_show(p_appointment); end if;
  select * into a from public.appointments where id = p_appointment;
  if a.id is null or a.status <> 'booked' then
    raise exception 'not_booked' using hint = 'Only booked appointments can be marked as a no-show.';
  end if;
  if not private.vip_pass_applies(a.id) then
    raise exception 'The VIP life happens pass isn''t available for this client (not a VIP, or already used this year).';
  end if;
  total := private.appointment_total(a.id);
  insert into public.balances (client_id, appointment_id, kind, amount, status, reason, created_by, resolved_at)
  values (a.client_id, a.id, 'no_show_fee', total, 'waived', 'VIP life happens pass: no-show, they got back to us the same day',
          (select auth.uid()), now());
  perform set_config('app.no_texts', 'on', true);   -- we're already talking with them: no cancel text
  update public.appointments
     set status = 'cancelled', cancelled_at = now(), cancel_reason = 'No-show; got back to us the same day (VIP life happens pass)'
   where id = a.id;
  perform set_config('app.no_texts', '', true);
  return 0;
end;
$$;
revoke all on function public.mark_no_show(uuid, boolean) from public, anon;
grant execute on function public.mark_no_show(uuid, boolean) to authenticated;

-- ---------- 2. Birthdays ----------
alter table public.vip_perks_given drop constraint if exists vip_perks_given_kind_check;
alter table public.vip_perks_given add constraint vip_perks_given_kind_check
  check (kind in ('gift_bandana', 'gift_balm', 'coat_report', 'birthday'));

-- Staff: per pet, also its birthday and whether the birthday photo + bandana was done in the last 300 days.
create or replace function public.staff_rewards(p_client uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare r jsonb;
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  r := private.client_rewards(p_client);
  return r || jsonb_build_object('pets', coalesce((select jsonb_agg(jsonb_build_object(
      'id', p.id, 'name', p.name, 'birth_date', p.birth_date,
      'gift_due', not exists (select 1 from public.vip_perks_given g where g.pet_id = p.id and g.kind like 'gift_%'
                               and g.given_on > (now() at time zone 'America/Toronto')::date - 365),
      'report_due', not exists (select 1 from public.vip_perks_given g where g.pet_id = p.id and g.kind = 'coat_report'
                               and g.given_on > (now() at time zone 'America/Toronto')::date - 365),
      'birthday_done', exists (select 1 from public.vip_perks_given g where g.pet_id = p.id and g.kind = 'birthday'
                               and g.given_on > (now() at time zone 'America/Toronto')::date - 300)) order by p.name)
    from public.pets p where p.client_id = p_client and p.status = 'active' and p.merged_into is null), '[]'::jsonb));
end;
$$;
revoke all on function public.staff_rewards(uuid) from public, anon;
grant execute on function public.staff_rewards(uuid) to authenticated;

-- Stop the daily birthday text (the function stays, unused).
do $$ begin
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'vip-birthdays';
  end if;
end $$;

-- Perk wording: birthday photo + bandana; the pass covers a late cancellation OR a same-day-reply no-show.
update public.app_settings set value = jsonb_set(value, '{perks}', (
  select jsonb_agg(case
      when x #>> '{}' like 'A birthday text%' then to_jsonb('A birthday photo and birthday bandana at their visit in their birthday month'::text)
      when x #>> '{}' like 'A "life happens" pass%' then to_jsonb('A "life happens" pass once a year: one late cancellation, or one missed appointment if you get back to us the same day. No fee, and your streak stays safe'::text)
      else x end)
  from jsonb_array_elements(value -> 'perks') x))
 where key = 'rewards';
