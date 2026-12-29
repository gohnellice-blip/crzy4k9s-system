-- The texting helper's name is Pawdrey (Ellice's pick, Dec 29).
-- Settings only: no table, function, price or rule changes. Safe to run twice.
-- 1. The one name setting: every automatic reply now ends " - Pawdrey, automated helper (still learning, ...".
-- 2. The three hello texts introduce Pawdrey by name, with a paw. They still say it is automated.

update public.app_settings
   set value = value || jsonb_build_object('name', 'Pawdrey')
 where key = 'helper_templates';

update public.app_settings
   set value = value || jsonb_build_object(
     'busy', replace(value ->> 'busy', 'Hi, I''m an automated helper', 'Hi, I''m Pawdrey 🐾, an automated helper'),
     'after_hours', replace(value ->> 'after_hours', 'Hi, I''m an automated helper', 'Hi, I''m Pawdrey 🐾, an automated helper'),
     'new_number', replace(value ->> 'new_number', 'Hi! I''m the automated helper', 'Hi! I''m Pawdrey 🐾, the automated helper'))
 where key = 'text_templates' and value ?& array['busy', 'after_hours', 'new_number'];
