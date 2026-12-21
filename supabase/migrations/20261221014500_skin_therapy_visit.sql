-- Skin Therapy Visit (no haircut) (Ellice, Dec 21: "option A"). For dogs on a regular schedule whose
-- visit that week is only the therapy: skin check, skin therapy bath, hydro ozone soak, mineral mist and
-- gel where needed, dry, gentle comb and ears. No haircut, so no groom price underneath it.
--   * The three switched-off "Between-Groom Therapy Visit" rows come back under the clearer name,
--     on the menu, with Recovery Finish built in: $240.99 / $335.99 / $471.99 (was $208.99 / $284.99 / $395.99).
--   * quote_price: the handling level ($25 / $50 / $75) now applies to this visit, the same as a groom.
--     Timing steps (catch-up / reset) still don't.
-- This adds live prices. No text or email is sent. Safe to run twice.

update public.services s set name = v.new_name, base_price = v.price, planned_minutes = v.mins,
       active = true, menu_section = 'therapy',
       notes = 'No haircut. Dogs already groomed here on a schedule only. Therapy bath, ozone soak, mist and gel, dry, comb, ears.'
  from (values
    ('Between-Groom Therapy Visit, up to 30 lb', 'Skin Therapy Visit (no haircut), up to 30 lb', 240.99,  85),
    ('Between-Groom Therapy Visit, up to 50 lb', 'Skin Therapy Visit (no haircut), up to 50 lb', 335.99, 115),
    ('Between-Groom Therapy Visit, over 50 lb',  'Skin Therapy Visit (no haircut), over 50 lb',  471.99, 155)
  ) as v(old_name, new_name, price, mins)
 where s.name = v.old_name;

create or replace function public.quote_price(
  p_service uuid,
  p_needs_level integer default 0,
  p_days_late integer default 0)
returns numeric
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  s        public.services%rowtype;
  level_amt numeric := 0;
  pct      numeric := 0;
  visit    boolean;
begin
  select * into s from public.services where id = p_service;
  if not found then
    raise exception 'Unknown service';
  end if;
  if coalesce(p_needs_level, 0) not between 0 and 3 then
    raise exception 'Handling level must be 0 to 3';
  end if;
  -- Dec 21: the Skin Therapy Visit takes a handling level like a groom (no timing step).
  visit := s.name like 'Skin Therapy Visit (no haircut),%';

  if (s.category not in ('groom', 'bath_tidy') and not visit) or s.base_price = 0 then
    return s.base_price;
  end if;

  if coalesce(p_needs_level, 0) > 0 then
    select r.amount into level_amt
      from public.price_rules r
     where r.kind = 'needs_level' and r.active
       and (r.details ->> 'level')::integer = p_needs_level;
  end if;

  if not visit then
    select coalesce(max((r.details ->> 'percent_of_base')::numeric), 0) into pct
      from public.price_rules r
     where r.kind = 'timing_tier' and r.active
       and coalesce(p_days_late, 0) >= (r.details ->> 'min_days_late')::integer
       and (r.details ->> 'max_days_late' is null
            or coalesce(p_days_late, 0) <= (r.details ->> 'max_days_late')::integer);
  end if;

  return public.round_to_99(s.base_price + coalesce(level_amt, 0) + s.base_price * pct / 100);
end;
$$;

revoke all on function public.quote_price(uuid, integer, integer) from public, anon;
grant execute on function public.quote_price(uuid, integer, integer) to authenticated;
