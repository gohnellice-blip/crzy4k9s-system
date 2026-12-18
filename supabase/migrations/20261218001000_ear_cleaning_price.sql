-- Ear Cleaning: starting at $6 (a quick wipe), up to $30 depending on ear condition.
-- Ellice's decision, Dec 18, 2026. One menu item, not two.
-- Visits already booked keep the price stored on them (appointment_items.quoted_price / final_price);
-- only new estimates and bookings use the new starting price. Safe to run twice.
update public.services
   set base_price = 6,
       notes = 'Starting at $6 for a wipe; up to $30 depending on ear condition.'
 where category = 'add_on' and name = 'Ear Cleaning';
