-- Matting removal from $399.99 with the first maintenance visit included (Ellice, Dec 19).
-- Adds two staff-picked cat lines. Neither shows on the public menu or books online
-- (needs_consult): the groomer sets the price hands-on, and every price is a starting price.
--   1. "Feline Matting Removal", starting at $399.99 (the bottom of the range; the
--      two-groomer lines at $640 / $800 / $960 stay for the top of the range).
--   2. "Matting Removal Follow-up Visit (included)" at $0: the maintenance visit about a
--      month later, so its time is on the calendar and in Reports while nothing is charged.
-- Changes no existing service, price or visit. Safe to run twice.
insert into public.services (name, category, species, size_label, base_price, planned_minutes,
                             groomers_needed, needs_consult, online_bookable, active, sort_order, notes)
select v.name, 'specialist', 'cat', 'Any', v.price, v.mins, 1, true, false, true, v.sort, v.notes
  from (values
    ('Feline Matting Removal', 399.99, 120, 900,
     'Starting price. Includes the first maintenance visit about a month later (book it as the follow-up line).'),
    ('Matting Removal Follow-up Visit (included)', 0.00, 60, 901,
     'Included with Feline Matting Removal. No charge.')
  ) as v(name, price, mins, sort, notes)
 where not exists (select 1 from public.services s where s.name = v.name);

-- Cats are Shauntra's.
insert into public.service_staff (service_id, staff_id, pet_species)
select s.id, st.id, 'cat'
  from public.services s join public.staff st on st.display_name = 'Shauntra'
 where s.name in ('Feline Matting Removal', 'Matting Removal Follow-up Visit (included)')
   and not exists (select 1 from public.service_staff x where x.service_id = s.id and x.staff_id = st.id);
