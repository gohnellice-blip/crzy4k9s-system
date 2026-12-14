-- 115 (Ellice, Dec 14): one name per thing, round 2.
-- 1. The free 15-minute visit is the "FREE Meet & Greet" everywhere (menu name was "Free Consultation").
--    Already-booked visits keep the description they were booked with.
-- 2. VIP perks: only what we really offer (approved Dec 14). Removed: first pick of Saturday/evening spots,
--    first text on cancellations (everyone gets earlier-spot offers), skip the waitlist (there isn't one),
--    the yearly skin and coat report (not built), the birthday photo + bandana (a quiet surprise, so not listed).
update public.services set name = 'FREE Meet & Greet' where name = 'Free Consultation';

update public.app_settings set value = value || jsonb_build_object(
  'price_unknown', 'Hi {first}! We''d love to meet {pet} at a FREE meet & greet to give an estimate. Book one here: {link}')
 where key = 'helper_templates';

update public.app_settings set value = jsonb_set(value, '{perks}', jsonb_build_array(
  'A free nails, eyes & ears visit between grooms (book it right here)',
  'A "life happens" pass once a year: one late cancellation, or one missed appointment if you get back to us the same day. No fee, and your streak stays safe',
  'Next year''s annual schedule opens to you 6 weeks before everyone else',
  'First priority for December holiday spots',
  '{gift}'))
 where key = 'rewards';
