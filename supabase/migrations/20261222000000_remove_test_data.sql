-- Remove leftover test data before go-live (Dec 21, 2026; Ellice OK'd "yes clean up test keep test client").
-- 1. The 3 TEST households made on Dec 18 for the "fill a test day" check: all their visits that are still
--    'booked' (past ones still waiting to be closed, and the ones on Wed Dec 23) are cancelled. The reason starts
--    with "Salon closed" so no fee is counted and no "time opened" request is made for the freed times.
--    Then the 3 households are archived (hidden, not deleted).
-- 2. Automatic notes about test bookings and the test voicemail are marked done.
-- Kept on purpose: the TEST client on the test phone (needed for the port test and the final stress test).
-- Nothing here sends a text. Safe to run twice.

select set_config('app.no_texts', 'on', true);

update public.appointments
   set status = 'cancelled', cancelled_at = now(), cancel_reason = 'Salon closed: test data removed'
 where status in ('booked', 'requested')
   and client_id in (select id from public.clients
                      where first_name in ('TEST Maple', 'TEST Cedar', 'TEST Willow') and last_name = 'Household'
                        and daysmart_client_id is null);

update public.clients
   set status = 'archived', inactive_reason = 'Test data removed', inactive_at = coalesce(inactive_at, now())
 where first_name in ('TEST Maple', 'TEST Cedar', 'TEST Willow') and last_name = 'Household'
   and daysmart_client_id is null and status <> 'archived';

update public.staff_notes
   set done = true, done_at = now()
 where not done and author_id is null
   and (body like '%New client booked online: TEST Gorgeous Tester%'
        or body like 'Voicemail: TEST Gorgeous Tester,%'
        or body like 'Missed call: TEST Gorgeous Tester,%'
        or body ~ 'still not closed: TEST (Maple|Cedar|Willow) Household(, TEST (Maple|Cedar|Willow) Household)*\.');
