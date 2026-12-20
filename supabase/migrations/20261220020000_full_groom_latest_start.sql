-- Full grooms start by 3 PM (Ellice, Dec 19: picked "Yes, 3 PM for both groomers").
--
-- Plain English:
--   * Online booking, online moves, the text helper and the annual schedule builder no longer offer a full
--     groom (full service, bath and tidy, specialist) starting after 3 PM, for Shauntra or Ellice.
--   * Staff can still book later for a good, reliable client (up to 4 PM, her words) with "Book anyway" /
--     "Show times outside the rules"; the visit note records it, as with every override.
--   * Visits already booked stay as they are (2 upcoming full grooms with Ellice start after 3 PM, checked
--     Dec 19). Nail trims and short visits are unchanged (evenings stay open for them).
--
-- Changes: staff.full_service_latest_start = 15:00 for active groomers. Nothing else.
-- To undo: update public.staff set full_service_latest_start = null;

update public.staff set full_service_latest_start = time '15:00'
 where active and display_name in ('Shauntra', 'Ellice');
