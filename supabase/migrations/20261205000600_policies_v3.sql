-- =====================================================================
-- Policies v3 (Ellice approved, Dec 5)
-- Plain English: a new Pricing policy (estimates set by care, skill and
-- products; Catch-up after a week, Reset after four weeks; dollars shown
-- before booking; price changes always checked with you first) and an
-- updated Cancellation policy (notice counts from when you tell us; fees
-- go on the next visit, never on a card). Every client is asked to agree
-- to the new version the next time they open their link.
-- =====================================================================
create or replace function private.required_policies()
returns text[] language sql immutable as
$$ select array['Pricing', 'Cancellation', 'Late arrival', 'Grooming and handling', 'Disclosure of concerns', 'Emergency veterinary care', 'Veterinary contact'] $$;
revoke all on function private.required_policies() from public;
update public.app_settings set value = to_jsonb('Policies v3 - 2026-12-05'::text) where key = 'policy_version';
