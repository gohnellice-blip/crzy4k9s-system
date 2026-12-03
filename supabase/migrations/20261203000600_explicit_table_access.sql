-- =====================================================================
-- Make sure logged-in people can reach the tables at all
--
-- Plain English: newer Supabase projects don't always open new tables to
-- the website automatically. This opens them to logged-in users only.
-- It does NOT widen who sees what: every table still has its access
-- rules (staff see everything; a client sees only their own household).
-- Visitors who aren't logged in still get nothing.
-- =====================================================================

grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant usage, select on all sequences in schema public to authenticated;
alter default privileges in schema public grant select, insert, update, delete on tables to authenticated;
alter default privileges in schema public grant usage, select on sequences to authenticated;
