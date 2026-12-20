-- =====================================================================
-- Pay it forward: a starting estimate for "care given this year" (Dec 20). Ellice OK'd a labelled estimate
-- on Dec 20 ("Yes, shown as an estimate").
--
-- Plain English:
--   * Care given before the system recorded it does not show, so the public page said $0 for 2026.
--   * New setting "care_given_estimate" = {"year": 2026, "amount": ...}. While its year is the current year,
--     the amount is ADDED to the recorded care given. On January 1 it stops counting by itself.
--   * The numbers now also say how much of "given" is an estimate ("given_estimate"), so the page can say so.
--   * No visit, payment or goodwill record is created or changed. Reports are untouched.
--   * To change the amount later: update public.app_settings set value = '{"year":2026,"amount":<new>}' where key = 'care_given_estimate';
--   * No text or email is sent by this change.
-- Safe to run twice. Undo (by hand, only if needed): delete from public.app_settings where key = 'care_given_estimate';
-- =====================================================================

insert into public.app_settings (key, value) values ('care_given_estimate', '{"year": 2026, "amount": 1020}')
on conflict (key) do nothing;

create or replace function private.care_given_estimate()
returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce((select case when (value ->> 'year')::int = extract(year from now() at time zone 'America/Toronto')::int
                               then greatest(0, coalesce((value ->> 'amount')::numeric, 0)) else 0 end
                     from public.app_settings where key = 'care_given_estimate'), 0)
$$;
revoke all on function private.care_given_estimate() from public, anon, authenticated;

-- Same as 20261219070000, plus the estimate.
create or replace function private.care_fund_numbers()
returns jsonb language sql stable security definer set search_path = '' as $$
  with y as (select date_trunc('year', now() at time zone 'America/Toronto') at time zone 'America/Toronto' as starts)
  select jsonb_build_object(
    'year', extract(year from now() at time zone 'America/Toronto')::int,
    'given', private.care_given_estimate()
             + coalesce((select sum(g.full_value - g.charged) from public.goodwill g join public.appointments a on a.id = g.appointment_id, y
                         where g.reason = 'program' and a.status = 'done' and a.starts_at >= y.starts), 0),
    'given_estimate', private.care_given_estimate(),
    'covered', coalesce((select sum(coalesce(i.final_price, i.quoted_price, 0)) from public.appointment_items i join public.appointments a on a.id = i.appointment_id, y
                          where i.service_id = private.pay_it_forward_service() and a.status = 'done' and a.starts_at >= y.starts), 0),
    'waiting', (select count(*) from public.care_members m where m.status = 'waiting'))
$$;
revoke all on function private.care_fund_numbers() from public, anon, authenticated;
