-- =====================================================================
-- STEP 2 · Part 1b: menu changes from Ellice (Dec 3, 2026)
--
-- Plain English:
-- - "Pelt Care" is renamed "Coat Restoration": kinder words for pet parents.
-- - Spot matting stays a FLAT $39 (dog or cat). It takes little time but real
--   skill, so it's priced by skill, not by the minute. The per-15-minute
--   dematting add-on is removed.
-- - Hand stripping is no longer a separate service. For skin health it's
--   priced as the dog's regular groom; for style goals it's Complex Coat Care,
--   discussed at a consultation.
-- =====================================================================

update public.services set name = 'Two-Groomer Coat Restoration, Partial'
 where name = 'Two-Groomer Pelt Care, Partial';
update public.services set name = 'Two-Groomer Coat Restoration, Moderate'
 where name = 'Two-Groomer Pelt Care, Moderate';
update public.services set name = 'Two-Groomer Coat Restoration, Full',
       notes = 'Matted over most of the body.'
 where name = 'Two-Groomer Pelt Care, Full';

update public.services
   set name = 'Small Area / Spot Matting Removal',
       base_price = 39.00,
       planned_minutes = 15,
       notes = 'Flat rate: priced for skill, not minutes.'
 where name = 'Extra Dematting Time, per 15 minutes';

delete from public.services
 where name in ('Full Hand Stripping', 'Partial Hand Stripping');
