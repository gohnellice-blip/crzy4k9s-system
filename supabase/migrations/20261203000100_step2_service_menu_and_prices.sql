-- =====================================================================
-- STEP 2 · Part 1: the service menu and the price rules
--
-- Plain English: this fills in the service menu with the prices decided
-- on Dec 2 and 3, 2026 (Pricing and Policy Framework), and adds one
-- calculator, quote_price, that works out a groom's price the same way
-- every time:
--
--   base price (by size and coat type)
--   + the pet's handling level ($25 / $50 / $75)
--   + the timing step, if the visit is late (Catch-up 22% or Reset 55%
--     of the base price), each worked out on the base and added,
--     never multiplied
--   rounded to the nearest .99
--
-- Every dog price here is a DRAFT. Minutes are "book time" at the
-- $100/hour target. Prices are checked against real groom times before
-- the March 1 launch; changing one later is a one-line update.
--
-- Not included yet (still being assessed): the ozone bath and sedated
-- grooms with the vet. Who-does-what (dogs = Ellice, full cat grooms =
-- Shauntra, cat nails = both) is added once the staff logins exist.
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. What kind of service each one is
-- ---------------------------------------------------------------------

alter table public.services
  add column category text not null default 'groom' check (category in (
    'groom',        -- full service grooms: handling levels and timing steps apply
    'bath_tidy',    -- full service minus the body haircut: levels and timing apply
    'specialist',   -- Complex Coat Care, Pelt Care: fixed price set at consultation
    'nails',        -- nail trims and nail packages
    'add_on',       -- extras added to a visit
    'program',      -- puppy and kitten programs
    'consult',      -- consultations
    'retail')),     -- take-home items
  add column coat_type text check (coat_type in (
    'full', 'short', 'shedding', 'curly_dense', 'short_hair', 'long_hair', 'hairless')),
  add column max_lbs integer check (max_lbs is null or max_lbs > 0),
  add column notes text;

comment on column public.services.category is 'Decides which price rules apply. Handling levels and timing steps apply only to groom and bath_tidy.';
comment on column public.services.max_lbs is 'Top of the weight band (null = no top, e.g. over 50 lb).';


-- ---------------------------------------------------------------------
-- 2. New kinds of price rule
-- ---------------------------------------------------------------------

alter table public.price_rules drop constraint price_rules_kind_check;
alter table public.price_rules add constraint price_rules_kind_check check (kind in (
  'weight_band', 'coat_condition', 'over_interval', 'dematting_per_15_min',
  'breed_adjustment', 'other',
  'needs_level',      -- handling level: flat dollars added to the base price
  'timing_tier',      -- Catch-up and Reset: a percent of the base price
  'cancellation',     -- notice windows and percents, regular and specialist
  'late_arrival',     -- grace minutes, fee, and when it counts as a no-show
  'repeat_rule'));    -- rules that count visits (tidies in a row, misses in 12 months)


-- ---------------------------------------------------------------------
-- 3. The service menu
-- ---------------------------------------------------------------------

insert into public.services
  (name, species, size_label, max_lbs, coat_type, category, base_price, planned_minutes,
   groomers_needed, needs_consult, online_bookable, is_nail_service, sort_order, notes)
values
  -- Dogs: full service (haircut or full coat)
  ('Full Service, up to 20 lb', 'dog', 'Up to 20 lb', 20, 'full', 'groom', 109.99, 66, 1, false, false, false, 100, 'Includes dogs up to 10 lb. Draft: check against real times.'),
  ('Full Service, up to 30 lb', 'dog', 'Up to 30 lb', 30, 'full', 'groom', 129.99, 78, 1, false, false, false, 101, 'Draft: check against real times.'),
  ('Full Service, up to 40 lb', 'dog', 'Up to 40 lb', 40, 'full', 'groom', 159.99, 96, 1, false, false, false, 102, 'Draft: check against real times.'),
  ('Full Service, up to 50 lb', 'dog', 'Up to 50 lb', 50, 'full', 'groom', 209.99, 126, 1, false, false, false, 103, 'Draft: check against real times.'),
  ('Full Service, over 50 lb', 'dog', 'Over 50 lb', null, 'full', 'groom', 299.99, 180, 1, true, false, false, 104, 'Consultation first. Draft: check against real times.'),
  -- Dogs: short coat
  ('Short Coat, up to 20 lb', 'dog', 'Up to 20 lb', 20, 'short', 'groom', 65.99, 40, 1, false, false, false, 110, 'Draft: check against real times.'),
  ('Short Coat, up to 30 lb', 'dog', 'Up to 30 lb', 30, 'short', 'groom', 75.99, 46, 1, false, false, false, 111, 'Draft: check against real times.'),
  ('Short Coat, up to 40 lb', 'dog', 'Up to 40 lb', 40, 'short', 'groom', 95.99, 58, 1, false, false, false, 112, 'Draft: check against real times.'),
  ('Short Coat, up to 50 lb', 'dog', 'Up to 50 lb', 50, 'short', 'groom', 118.99, 71, 1, false, false, false, 113, 'Draft: check against real times.'),
  ('Short Coat, over 50 lb', 'dog', 'Over 50 lb', null, 'short', 'groom', 169.99, 102, 1, true, false, false, 114, 'Consultation first. Draft: check against real times.'),
  -- Dogs: shedding coat
  ('Shedding Coat, up to 20 lb', 'dog', 'Up to 20 lb', 20, 'shedding', 'groom', 85.99, 52, 1, false, false, false, 120, 'Draft: check against real times.'),
  ('Shedding Coat, up to 30 lb', 'dog', 'Up to 30 lb', 30, 'shedding', 'groom', 108.99, 65, 1, false, false, false, 121, 'Draft: check against real times.'),
  ('Shedding Coat, up to 40 lb', 'dog', 'Up to 40 lb', 40, 'shedding', 'groom', 149.99, 90, 1, false, false, false, 122, 'Draft: check against real times.'),
  ('Shedding Coat, up to 50 lb', 'dog', 'Up to 50 lb', 50, 'shedding', 'groom', 188.99, 113, 1, false, false, false, 123, 'Draft: check against real times.'),
  ('Shedding Coat, over 50 lb', 'dog', 'Over 50 lb', null, 'shedding', 'groom', 269.99, 162, 1, true, false, false, 124, 'Consultation first. Draft: check against real times.'),
  -- Dogs: curly or dense coat (poodles, doodles, oodles)
  ('Curly or Dense Coat, up to 20 lb', 'dog', 'Up to 20 lb', 20, 'curly_dense', 'groom', 184.99, 111, 1, false, false, false, 130, 'Includes toe build-up, extra eye care, undercoat, detailed face. Draft.'),
  ('Curly or Dense Coat, up to 30 lb', 'dog', 'Up to 30 lb', 30, 'curly_dense', 'groom', 229.99, 138, 1, false, false, false, 131, 'Draft: check against real times.'),
  ('Curly or Dense Coat, up to 40 lb', 'dog', 'Up to 40 lb', 40, 'curly_dense', 'groom', 259.99, 156, 1, false, false, false, 132, 'Draft: check against real times.'),
  ('Curly or Dense Coat, up to 50 lb', 'dog', 'Up to 50 lb', 50, 'curly_dense', 'groom', 334.99, 201, 1, false, false, false, 133, 'Draft: check against real times.'),
  ('Curly or Dense Coat, over 50 lb', 'dog', 'Over 50 lb', null, 'curly_dense', 'groom', 449.99, 270, 1, true, false, false, 134, 'Consultation first. Draft: check against real times.'),
  -- Dogs: bath and tidy (not for curly or dense coats)
  ('Bath and Tidy, up to 20 lb', 'dog', 'Up to 20 lb', 20, 'full', 'bath_tidy', 84.99, 51, 1, false, false, false, 140, 'Full service minus the body haircut. Repeated tidies change the price.'),
  ('Bath and Tidy, up to 30 lb', 'dog', 'Up to 30 lb', 30, 'full', 'bath_tidy', 104.99, 63, 1, false, false, false, 141, null),
  ('Bath and Tidy, up to 40 lb', 'dog', 'Up to 40 lb', 40, 'full', 'bath_tidy', 134.99, 81, 1, false, false, false, 142, null),
  ('Bath and Tidy, up to 50 lb', 'dog', 'Up to 50 lb', 50, 'full', 'bath_tidy', 159.99, 96, 1, false, false, false, 143, null),
  ('Bath and Tidy, over 50 lb', 'dog', 'Over 50 lb', null, 'full', 'bath_tidy', 249.99, 150, 1, true, false, false, 144, null),
  -- Dogs: hand stripping (for skin health it stays part of the regular groom)
  ('Full Hand Stripping', 'dog', 'Any', null, 'full', 'groom', 128.99, 120, 1, false, false, false, 150, 'To confirm: price and time (currently about $65 per hour).'),
  ('Partial Hand Stripping', 'dog', 'Any', null, 'full', 'groom', 0.00, 60, 1, false, false, false, 151, 'To confirm: price. Inactive until priced.'),
  -- Dogs: specialist
  ('Complex Coat Care, Level 1', 'dog', 'Any', null, null, 'specialist', 500.00, 150, 1, true, false, false, 160, 'About 2.5 hrs incl. client communication. Fixed price set at consultation.'),
  ('Complex Coat Care, Level 2', 'dog', 'Any', null, null, 'specialist', 700.00, 210, 1, true, false, false, 161, 'About 3.5 hrs.'),
  ('Complex Coat Care, Level 3', 'dog', 'Any', null, null, 'specialist', 900.00, 270, 1, true, false, false, 162, 'About 4.5 hrs.'),
  -- Cats
  ('Short Haired Feline Full Service', 'cat', 'Short hair', null, 'short_hair', 'groom', 109.99, 60, 1, false, false, false, 200, null),
  ('Long Haired Feline Full Service', 'cat', 'Long hair', null, 'long_hair', 'groom', 159.99, 60, 1, false, false, false, 201, null),
  ('Hairless Feline Full Service', 'cat', 'Hairless', null, 'hairless', 'groom', 109.99, 60, 1, false, false, false, 202, null),
  ('Two-Groomer Pelt Care, Partial', 'cat', 'Any', null, null, 'specialist', 640.00, 120, 2, true, false, false, 210, 'Mats in a few areas. Replaces Lion Cut / Matting Removal. Fixed price set at consultation.'),
  ('Two-Groomer Pelt Care, Moderate', 'cat', 'Any', null, null, 'specialist', 800.00, 150, 2, true, false, false, 211, 'Mats over much of the body.'),
  ('Two-Groomer Pelt Care, Full', 'cat', 'Any', null, null, 'specialist', 960.00, 180, 2, true, false, false, 212, 'Pelted over most of the body.'),
  -- Nails and nail packages (dogs and cats priced the same)
  ('Nail Trim, 4-week plan', 'any', 'Any', null, null, 'nails', 25.00, 10, 1, false, true, true, 300, null),
  ('Nail Trim, up to 8-week plan', 'any', 'Any', null, null, 'nails', 30.00, 10, 1, false, true, true, 301, null),
  ('Nail Trim, single', 'any', 'Any', null, null, 'nails', 44.00, 10, 1, false, true, true, 302, 'Not on a plan, or first visit.'),
  ('Nail Trim and Then Some (nails, eyes, ears)', 'any', 'Any', null, null, 'nails', 32.00, 30, 1, false, true, false, 303, 'Starting at $32.'),
  ('Nail Trim Extraordinaire, dog up to 40 lb', 'dog', 'Up to 40 lb', 40, null, 'nails', 55.00, 30, 1, false, true, false, 304, 'Everything but the bath.'),
  ('Nail Trim Extraordinaire, dog over 40 lb', 'dog', 'Over 40 lb', null, null, 'nails', 77.00, 45, 1, false, true, false, 305, 'Everything but the bath.'),
  ('Feline Nail Trim Extraordinaire', 'cat', 'Any', null, null, 'nails', 77.00, 30, 1, false, true, false, 306, 'Monthly: nails, eyes, ears, thorough combing and deshedding, sanitary trim if needed.'),
  ('Feline Nail Trim Extraordinaire, large cat', 'cat', 'Maine Coon or large', null, null, 'nails', 99.00, 45, 1, false, true, false, 307, 'Maine Coons and bigger cats. Minutes to confirm.'),
  -- Add-ons
  ('Brushing, per 10 minutes', 'dog', 'Any', null, null, 'add_on', 15.00, 10, 1, false, false, false, 400, null),
  ('Feline Combing, per 10 minutes', 'cat', 'Any', null, null, 'add_on', 20.00, 10, 1, false, false, false, 401, null),
  ('Extra Dematting Time, per 15 minutes', 'any', 'Any', null, null, 'add_on', 25.00, 15, 1, false, false, false, 402, 'Replaces Small Area / Spot Matting Removal ($39).'),
  ('Nail Buffing', 'dog', 'Any', null, null, 'add_on', 12.00, 5, 1, false, false, false, 403, 'Not offered for cats.'),
  ('Triple Oil Application', 'any', 'Any', null, null, 'add_on', 10.00, 5, 1, false, false, false, 404, null),
  ('Nose and Paw Balm', 'any', 'Any', null, null, 'add_on', 5.00, 5, 1, false, false, false, 405, null),
  ('Ear Cleaning', 'any', 'Any', null, null, 'add_on', 25.00, 10, 1, false, false, false, 406, 'Up to $25.'),
  -- Programs and consultations
  ('Puppy or Kitten Program, up to 5 months', 'any', 'Up to 5 months', null, null, 'program', 0.00, 60, 1, false, false, false, 500, 'Free.'),
  ('Puppy or Kitten Program, up to 8 months', 'any', 'Up to 8 months', null, null, 'program', 44.00, 60, 1, false, false, false, 501, null),
  ('Consultation', 'any', 'Any', null, null, 'consult', 0.00, 20, 1, false, true, false, 510, 'Free.'),
  ('Specialist Consultation', 'any', 'Any', null, null, 'consult', 50.00, 20, 1, false, false, false, 511, 'Paid at the consultation, credited to the job if booked.'),
  -- Retail
  ('Themed Photo Package (take home)', 'any', 'Any', null, null, 'retail', 24.99, 5, 1, false, false, false, 600, null);

update public.services set active = false where name = 'Partial Hand Stripping';


-- ---------------------------------------------------------------------
-- 4. The price rules
-- ---------------------------------------------------------------------

insert into public.price_rules (name, kind, species, amount, details) values
  ('Handling Level 1', 'needs_level', 'any', 25.00, '{"level": 1, "minutes_equivalent": 15, "applies_to": ["groom", "bath_tidy"]}'),
  ('Handling Level 2', 'needs_level', 'any', 50.00, '{"level": 2, "minutes_equivalent": 30, "applies_to": ["groom", "bath_tidy"]}'),
  ('Handling Level 3', 'needs_level', 'any', 75.00, '{"level": 3, "minutes_equivalent": 45, "applies_to": ["groom", "bath_tidy"]}'),
  ('Catch-up', 'timing_tier', 'any', null, '{"min_days_late": 8, "max_days_late": 28, "percent_of_base": 22, "applies_to": ["groom", "bath_tidy"]}'),
  ('Reset', 'timing_tier', 'any', null, '{"min_days_late": 29, "max_days_late": null, "percent_of_base": 55, "applies_to": ["groom", "bath_tidy"]}'),
  ('Cancellation, regular', 'cancellation', 'any', null, '{"free_hours": 48, "partial_hours": 24, "partial_percent": 50, "late_percent": 100, "no_show_percent": 100, "paid": "added to the next visit"}'),
  ('Cancellation, specialist', 'cancellation', 'any', null, '{"free_hours": 48, "partial_hours": 24, "partial_percent": 25, "late_percent": 50, "no_show_percent": 50, "paid": "before booking again"}'),
  ('Late arrival', 'late_arrival', 'any', 15.00, '{"grace_minutes": 10, "fee_from_nth_in_12_months": 3, "no_show_after_minutes": 20}'),
  ('Bath and tidy in a row', 'repeat_rule', 'dog', null, '{"first_tidy": "tidy price", "second_in_a_row": "full service price", "third_or_more": "re-assess coat type"}'),
  ('Two misses in 12 months', 'repeat_rule', 'any', null, '{"misses": 2, "months": 12, "then": "outstanding fees paid before the next booking is confirmed"}'),
  ('Silent miss follow-up', 'repeat_rule', 'any', null, '{"text_days_before_next_visit": 7, "reply_within_days": 3, "then": "cancel and release all dates, tell the client the fee owed"}');


-- ---------------------------------------------------------------------
-- 5. The calculator
-- ---------------------------------------------------------------------

-- Rounds to the nearest .99 (134.19 -> 133.99, 247.98 -> 247.99).
create or replace function public.round_to_99(amount numeric)
returns numeric
language sql
immutable
set search_path = ''
as $$
  select (round(amount + 0.01) - 0.01)::numeric(8, 2);
$$;

-- The price of one service for one pet: base + handling level + timing step.
-- p_needs_level: 0 (none) to 3. p_days_late: days past the planned date (0 if on time).
-- Specialist, nails, add-ons and the rest are fixed prices: levels and timing don't apply.
create or replace function public.quote_price(
  p_service uuid,
  p_needs_level integer default 0,
  p_days_late integer default 0)
returns numeric
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  s        public.services%rowtype;
  level_amt numeric := 0;
  pct      numeric := 0;
begin
  select * into s from public.services where id = p_service;
  if not found then
    raise exception 'Unknown service';
  end if;
  if coalesce(p_needs_level, 0) not between 0 and 3 then
    raise exception 'Handling level must be 0 to 3';
  end if;

  if s.category not in ('groom', 'bath_tidy') or s.base_price = 0 then
    return s.base_price;
  end if;

  if coalesce(p_needs_level, 0) > 0 then
    select r.amount into level_amt
      from public.price_rules r
     where r.kind = 'needs_level' and r.active
       and (r.details ->> 'level')::integer = p_needs_level;
  end if;

  select coalesce(max((r.details ->> 'percent_of_base')::numeric), 0) into pct
    from public.price_rules r
   where r.kind = 'timing_tier' and r.active
     and coalesce(p_days_late, 0) >= (r.details ->> 'min_days_late')::integer
     and (r.details ->> 'max_days_late' is null
          or coalesce(p_days_late, 0) <= (r.details ->> 'max_days_late')::integer);

  return public.round_to_99(s.base_price + coalesce(level_amt, 0) + s.base_price * pct / 100);
end;
$$;

revoke all on function public.quote_price(uuid, integer, integer) from public, anon;
grant execute on function public.quote_price(uuid, integer, integer) to authenticated;
grant execute on function public.round_to_99(numeric) to authenticated;
