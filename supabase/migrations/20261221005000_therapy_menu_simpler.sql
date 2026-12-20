-- Simpler skin therapy menu (Ellice, Dec 20: "make any menu items immediately clear", remove the
-- in-between ozone visit, and extra care shouldn't be a line we have to apply).
--   * Between-Groom Therapy Visit (3 bands): switched off (kept for history, not deleted).
--   * Extra Care (3 bands): switched off. The existing handling level on each visit covers
--     senior, sore, anxious or nervous pets.
--   * Recovery Finish (3 bands): switched off and built into the two therapy lines (her vote, Dec 20):
--     its Mineral Mist + Derma Gel (with the 25% buffer) and its minutes are added to their prices.
--     Skin Therapy Bath $74.99/$110.99/$157.99 -> $106.99/$161.99/$233.99;
--     Skin Therapy Bath + Hydro Ozone $143.99/$193.99/$267.99 -> $175.99/$244.99/$343.99.
--   * Clearer names: "Hydro Ozone Therapy Bath" -> "Skin Therapy Bath + Hydro Ozone",
--     "Hydro Ozone Spa" -> "Hydro Ozone Soak". Prices unchanged.
-- No text or email is sent. Safe to run twice.

update public.services set active = false, menu_section = null
 where menu_section = 'therapy' and (name like 'Between-Groom Therapy Visit,%' or name like 'Extra Care,%');
update public.services set active = false, menu_section = null
 where menu_section = 'therapy' and name like 'Recovery Finish,%';
update public.services s set base_price = v.price, planned_minutes = v.mins
  from (values
    ('Skin Therapy Bath, up to 30 lb', 106.99, 35), ('Skin Therapy Bath, up to 50 lb', 161.99, 50), ('Skin Therapy Bath, over 50 lb', 233.99, 65),
    ('Hydro Ozone Therapy Bath, up to 30 lb', 175.99, 60), ('Hydro Ozone Therapy Bath, up to 50 lb', 244.99, 80), ('Hydro Ozone Therapy Bath, over 50 lb', 343.99, 105)
  ) as v(name, price, mins)
 where s.name = v.name and s.base_price <> v.price;
update public.services set name = replace(name, 'Hydro Ozone Therapy Bath,', 'Skin Therapy Bath + Hydro Ozone,')
 where name like 'Hydro Ozone Therapy Bath,%';
update public.services set name = replace(name, 'Hydro Ozone Spa,', 'Hydro Ozone Soak,')
 where name like 'Hydro Ozone Spa,%';
