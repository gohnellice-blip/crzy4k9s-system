-- Recovery Finish built into the skin therapy lines (Ellice, Dec 20: "should be built into the therapy.. my vote").
-- Its Mineral Mist + Derma Gel S.O.S. (with the 25% buffer) and its minutes are added to both therapy lines:
--   Skin Therapy Bath                $74.99 / $110.99 / $157.99  -> $106.99 / $161.99 / $233.99
--   Skin Therapy Bath + Hydro Ozone  $143.99 / $193.99 / $267.99 -> $175.99 / $244.99 / $343.99
-- Recovery Finish (3 bands) is switched off (kept for history). Hydro Ozone Soak and the kit are unchanged.
-- This changes live prices. No text or email is sent. Safe to run twice.

update public.services set active = false, menu_section = null
 where name like 'Recovery Finish,%' and active;

update public.services s set base_price = v.price, planned_minutes = v.mins
  from (values
    ('Skin Therapy Bath, up to 30 lb', 106.99, 35), ('Skin Therapy Bath, up to 50 lb', 161.99, 50), ('Skin Therapy Bath, over 50 lb', 233.99, 65),
    ('Skin Therapy Bath + Hydro Ozone, up to 30 lb', 175.99, 60), ('Skin Therapy Bath + Hydro Ozone, up to 50 lb', 244.99, 80),
    ('Skin Therapy Bath + Hydro Ozone, over 50 lb', 343.99, 105)
  ) as v(name, price, mins)
 where s.name = v.name and s.base_price <> v.price;
