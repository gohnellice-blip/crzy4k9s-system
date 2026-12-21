-- =====================================================================
-- Policies v3.8 (Ellice approved the wording, Dec 20, in the hidden must-haves thread)
-- Her ask: no separate forms. The matting, senior and emergency vet wording all live in the
-- policies every client already agrees to. Changes:
--  * Emergency veterinary care: new wording (vet costs are the family's, except in cases of
--    obvious negligence on our part).
--  * Two new policies: Matted pets, Senior pets (dogs 8 and up, cats 11 and up).
-- New wording = new version, so every client agrees again the next time they book or sign in.
-- The web side (index.html policy wording + POLICY_VERSION in app.js) changes with it. Safe to run twice.
-- =====================================================================
create or replace function private.required_policies()
returns text[] language sql immutable set search_path = '' as
$$ select array['Pricing', 'Cancellation', 'Late arrival', 'Grooming and handling', 'Disclosure of concerns',
                'Emergency veterinary care', 'Matted pets', 'Senior pets', 'Veterinary contact'] $$;
revoke all on function private.required_policies() from public;

update public.app_settings set value = to_jsonb('Policies v3.8 - 2026-12-21'::text) where key = 'policy_version';
