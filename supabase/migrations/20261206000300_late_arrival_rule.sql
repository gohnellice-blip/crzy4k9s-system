-- =====================================================================
-- Late arrival rule, final (Ellice, Dec 6)
--  * 10-20 minutes late: $20, unless they let us know before their time.
--  * More than 20 minutes late: $20 if we can still fit them in (even if
--    they let us know); if we can't, it's a late cancellation at 50%.
--    (A VIP "life happens" pass covers that late cancellation, like any other.)
--  * Policies are now shown grouped with one "I agree" tick, and the late
--    wording changed, so the policy version moves to v3.2.
--  * Staff get one function for both cases (buttons on the appointment).
-- =====================================================================

update public.app_settings set value = to_jsonb('Policies v3.2 - 2026-12-06'::text) where key = 'policy_version';

update public.app_settings
   set value = jsonb_set(value, '{late}', to_jsonb(
     'Thanks for letting us know, {first}! We''ve told your groomer, and because you let us know ahead of time, there''s no late fee if you''re here within 20 minutes. If it''s more than 20 minutes: if we can still fit you in, there''s a $20 late fee; if we can''t, it''s treated as a late cancellation (50% of the visit). Drive safe!'::text))
 where key = 'helper_templates';

-- p_fit = true:  more than 10 minutes late and we went ahead -> $20 late fee on their next visit.
-- p_fit = false: more than 20 minutes late and we couldn't fit them in -> cancelled, 50% late cancellation fee.
create or replace function public.staff_late_arrival(p_appointment uuid, p_fit boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.appointments; total numeric; fee numeric; pass boolean := false;
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  select * into a from public.appointments where id = p_appointment;
  if a.id is null then raise exception 'That appointment no longer exists.'; end if;

  if p_fit then
    if exists (select 1 from public.balances where appointment_id = a.id and kind = 'late_fee') then
      return jsonb_build_object('ok', false, 'error', 'already');
    end if;
    insert into public.balances (client_id, appointment_id, kind, amount, reason, created_by)
    values (a.client_id, a.id, 'late_fee', 20, 'Late arrival: more than 10 minutes late', (select auth.uid()));
    return jsonb_build_object('ok', true, 'fee', 20);
  end if;

  if a.status <> 'booked' then raise exception 'Only booked appointments can be cancelled.'; end if;
  total := private.appointment_total(a.id);
  fee := round(total * 0.5, 2);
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
    values (a.client_id, a.id, 'cancellation_fee', fee, '50% late cancellation: more than 20 minutes late and we couldn''t fit them in', (select auth.uid()));
  end if;
  insert into public.requests (kind, client_id, appointment_id, status, details, handled_at)
  values ('cancel', a.client_id, a.id, 'done',
          jsonb_build_object('fee_percent', 50, 'fee_amount', case when pass then 0 else fee end, 'by_staff', true, 'late_arrival', true,
                             'vip_pass', case when pass then 'VIP life happens pass used: ' || private.money_text(fee) || ' fee waived' end),
          now());
  return jsonb_build_object('ok', true, 'fee', case when pass then 0 else fee end, 'vip_pass', pass);
end;
$$;
revoke all on function public.staff_late_arrival(uuid, boolean) from public, anon;
grant execute on function public.staff_late_arrival(uuid, boolean) to authenticated;
