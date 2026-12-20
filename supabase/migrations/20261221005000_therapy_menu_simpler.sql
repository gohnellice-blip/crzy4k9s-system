-- Simpler skin therapy menu (Ellice, Dec 20: "make any menu items immediately clear", remove the
-- in-between ozone visit, and extra care shouldn't be a line we have to apply).
--   * Between-Groom Therapy Visit (3 bands): switched off (kept for history, not deleted).
--   * Extra Care (3 bands): switched off. The existing handling level on each visit covers
--     senior, sore, anxious or nervous pets.
--   * Recovery Finish (3 bands): stays as a staff-only line for checkout, no longer on the menu.
--   * Clearer names: "Hydro Ozone Therapy Bath" -> "Skin Therapy Bath + Hydro Ozone",
--     "Hydro Ozone Spa" -> "Hydro Ozone Soak". Prices unchanged.
-- No text or email is sent. Safe to run twice.

update public.services set active = false, menu_section = null
 where menu_section = 'therapy' and (name like 'Between-Groom Therapy Visit,%' or name like 'Extra Care,%');
update public.services set menu_section = null
 where menu_section = 'therapy' and name like 'Recovery Finish,%';
update public.services set name = replace(name, 'Hydro Ozone Therapy Bath,', 'Skin Therapy Bath + Hydro Ozone,')
 where name like 'Hydro Ozone Therapy Bath,%';
update public.services set name = replace(name, 'Hydro Ozone Spa,', 'Hydro Ozone Soak,')
 where name like 'Hydro Ozone Spa,%';
