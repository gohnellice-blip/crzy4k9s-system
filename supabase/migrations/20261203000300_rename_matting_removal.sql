-- =====================================================================
-- Rename: "Coat Restoration" becomes "Two-Groomer Matting Removal"
-- (Ellice, Dec 3, 2026: plain and accurate for pet parents).
-- Prices, levels and the two-groomer booking are unchanged.
-- =====================================================================

update public.services set name = replace(name, 'Two-Groomer Coat Restoration', 'Two-Groomer Matting Removal')
 where name like 'Two-Groomer Coat Restoration,%';
