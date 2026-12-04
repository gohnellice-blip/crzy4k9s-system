-- =====================================================================
-- Which services clients can book themselves (Ellice, Dec 3)
-- ON:  full grooms, short/shedding/curly coats and bath & tidy up to 50 lb,
--      cat full services, puppy/kitten programs, add-ons, nails, consults.
-- OFF (call us / consult first): anything over 50 lb, Complex Coat Care,
--      Two-Groomer Matting Removal, spot matting removal.
-- Change any single one later in the services table (online_bookable).
-- =====================================================================
update public.services set online_bookable = true
 where active and not needs_consult
   and category in ('groom', 'bath_tidy', 'program', 'add_on', 'nails', 'consult')
   and (max_lbs is null or max_lbs <= 50)
   and name not ilike '%over 50%'
   and name not ilike '%matting%';
update public.services set online_bookable = false
 where needs_consult or name ilike '%over 50%' or name ilike '%matting%' or name ilike 'Complex Coat%';
update public.services set online_bookable = false where name in ('Nose and Paw Balm', 'Themed Photo Package (take home)');  -- products, not appointments
