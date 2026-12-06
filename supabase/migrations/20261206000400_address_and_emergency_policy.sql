-- =====================================================================
-- Dec 6 fixes (Ellice)
--  * Address: street number + street + town is enough. The postal code is
--    added automatically when Google knows it, but it's no longer required
--    (Google often only knows the street, which made typing an address slow).
--  * Emergency vet care policy reworded ("We make every effort to ensure the
--    safety and well-being of your pet..."), so the policy version moves to v3.3.
-- =====================================================================

create or replace function private.valid_address(a text)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(btrim(a), '') ~ '(^|[ ,#-])[0-9]+[A-Za-z]?[ ,]+[A-Za-z]{2,}'                 -- street number + street
     and (coalesce(a, '') ~ ',\s*[A-Za-z]{3,}'                                                  -- a town after a comma
          or array_length(array_remove(regexp_split_to_array(btrim(a), '[ ,]+'), ''), 1) >= 5)  -- or enough words for one
     and length(btrim(a)) >= 12
$$;
revoke all on function private.valid_address(text) from public;

update public.app_settings set value = to_jsonb('Policies v3.3 - 2026-12-06'::text) where key = 'policy_version';
