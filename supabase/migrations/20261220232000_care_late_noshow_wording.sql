-- Care Within Reach: wording with no blame, and late without notice (Ellice, Dec 20, 12:32 pm):
--   "on the second occurrence" instead of "if it happens a second time"; "a visit missed without notice or truly
--   extenuating circumstances will end your place in the program"; "if they show late, past 20 mins, without
--   notice, that's a no show."
--   * Late arrival on a program visit, no notice, more than 20 minutes: a no-show (the place ends; Forgive within
--     2 days for truly extenuating circumstances), even if the day could fit them. Up to 20 minutes with no notice:
--     groom if the day allows (noted for history); if not, it counts like a short-notice change (bottom of the list).
--     Told us before the start: unchanged (groom if we can, else rebook, no miss).
--   * Miss texts and form v7 reworded (her OK needed before merging).
-- Safe to run twice.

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
    said := p_opening || case when p_ends then ' A visit missed without notice ends ' || pet_name || '''s place in the Care Within Reach program'
                              else ' As this is the second occurrence, ' || pet_name || '''s place in the program has ended' end
            || case when dates is not null then ', and these visits are cancelled: ' || dates || '.' else '.' end;
  else
    update public.care_members set misses = misses + 1, listed_before_miss = coalesce(listed_before_miss, listed_at),
           listed_at = case when status = 'ongoing' then listed_at else now() end, updated_at = now() where id = m.id;
    said := p_opening || ' This counts as a missed visit, so '
            || case when m.status = 'ongoing' then 'a second occurrence would end ' || pet_name || '''s place in the program.'
                    else pet_name || ' moves to the bottom of the Care Within Reach list.' end;
  end if;
  perform private.queue_text('care_missed', p_appt, m.client_id, now(), said);
end;
$$;
revoke all on function private.care_apply_miss(uuid, text, uuid, boolean) from public, anon, authenticated;

-- The staff Late button. p_told: they told us before the start time (null = use what the system knows).
-- p_over20: more than 20 minutes late. On a program visit with no notice, that is a no-show (place ends).
drop function if exists public.staff_late_arrival(uuid, boolean);
drop function if exists public.staff_late_arrival(uuid, boolean, boolean);
create or replace function public.staff_late_arrival(p_appointment uuid, p_fit boolean, p_told boolean default null, p_over20 boolean default false)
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
    select p.name into pet_name from public.care_members m join public.pets p on p.id = m.pet_id where m.id = v.member_id;
    if not told and coalesce(p_over20, false) then
      if a.status <> 'booked' then raise exception 'Only booked appointments can be marked as a no-show.'; end if;
      perform set_config('app.no_texts', 'on', true);
      perform set_config('care.no_miss', 'on', true);
      update public.appointments set status = 'no_show',
             cancel_reason = 'More than 20 minutes late without notice (counts as a no-show)' where id = a.id;
      perform set_config('care.no_miss', '', true);
      perform set_config('app.no_texts', '', true);
      if not v.miss_counted then
        update public.care_visits set miss_counted = true where appointment_id = a.id;
        perform private.care_apply_miss(v.member_id,
          pet_name || ' arrived more than 20 minutes after the visit time without notice, which counts as a missed visit.', a.id, true);
      end if;
      return jsonb_build_object('ok', true, 'fee', 0, 'program', true, 'no_show', true);
    end if;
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
revoke all on function public.staff_late_arrival(uuid, boolean, boolean, boolean) from public, anon;
grant execute on function public.staff_late_arrival(uuid, boolean, boolean, boolean) to authenticated;

-- Form v7 (her OK needed on the wording).
update public.app_settings
   set value = jsonb_set(value, '{points}', (
         select jsonb_agg(case when p ->> 0 = 'Missed visits'
                    then jsonb_build_array(p ->> 0,
                         'Spots are few and another pet is always waiting. A cancellation or change with less than 48 hours'' notice moves you to the bottom of the waiting list, and your spot is offered to the next pet. On a second occurrence, your pet''s place in the program ends. A visit missed without notice, unless there were truly extenuating circumstances, ends your pet''s place in the program. There are no cancellation or late fees in this program. Running late? Text us before your visit time. We''ll still do the visit if the day allows, and if we can''t, we''ll find you a new time. Arriving late without notice: up to 20 minutes, we''ll do the visit if the day allows, and if we can''t, it counts as a short-notice change. More than 20 minutes late without notice counts as a visit missed without notice.')
                  else p end order by o)
           from jsonb_array_elements(value -> 'points') with ordinality t(p, o)))
 where key = 'care_form';
update public.app_settings set value = jsonb_set(value, '{version}', to_jsonb('Care Within Reach form v7 - 2026-12-20'::text))
 where key = 'care_form' and value ->> 'version' = 'Care Within Reach form v6 - 2026-12-20';
