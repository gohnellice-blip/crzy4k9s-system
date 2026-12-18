-- Staff-only information stays staff-only (Ellice, Dec 18: "FIX STAFF NOTES FORSURE and blocked status").
-- A signed-in client could read their own rows of clients, appointments and pets straight from the tables,
-- which included staff-only columns: the private client note, the blocked date, the inactive reason,
-- visit notes and internal pet flags. The client site never reads these tables directly: everything it shows
-- comes from the site_* functions, which pick the client-safe fields. So the direct read is removed.
-- Staff and the look-only TEST reviewer are untouched. Safe to run twice.

drop policy if exists "client: own details" on public.clients;
drop policy if exists "client: own appointments" on public.appointments;
drop policy if exists "client: own pets" on public.pets;
-- These two looked up the client's own visits and pets through the tables above, so they go with them.
drop policy if exists "client: lines on own appointments" on public.appointment_items;
drop policy if exists "client: own pets' health" on public.pet_health;
drop policy if exists "client: sent reports on own pets" on public.client_reports;
