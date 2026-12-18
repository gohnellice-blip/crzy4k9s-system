-- With "client sign-in required" on, two things that are not the client's own browser were treated as
-- "not signed in": the text helper (it runs for the texting service) and the staff screens.
-- Result: every client who texted to book was told "we need a few more details first", and every client
-- showed "Sign-up not finished" to staff, even with everything complete.
--
-- Nothing about what we collect changes. The same details are still required (contact details, each pet's
-- info, policies). Only the question "may this caller look this client up by their link?" changes:
-- yes for the client signed in as themselves (as before), for staff, and for the texting service.
-- A visitor with only a link, or a different signed-in client, is still refused.

create or replace function private.client_link_ok(p_client uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select not coalesce((select (value #>> '{}')::boolean from public.app_settings where key = 'client_login_required'), false)
      or exists (select 1 from public.clients c where c.id = p_client and c.auth_user_id = (select auth.uid()))
      or coalesce(private.is_staff(), false)
      or current_setting('role', true) = 'service_role'
$$;
