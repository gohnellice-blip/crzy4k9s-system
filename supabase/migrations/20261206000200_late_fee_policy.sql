-- =====================================================================
-- Late arrival fee set (Ellice, Dec 5): $20 when more than 10 minutes late
-- without letting us know before the appointment time. More than 20 minutes
-- may still be treated as a missed appointment.
--  * Policy wording changed on the site, so the policy version moves to v3.1
--    (everyone agrees to the current version; only test clients have so far).
--  * The text helper's "running late" reply matches the policy.
-- =====================================================================

update public.app_settings set value = to_jsonb('Policies v3.1 - 2026-12-06'::text) where key = 'policy_version';

update public.app_settings
   set value = jsonb_set(value, '{late}', to_jsonb(
     'Thanks for letting us know, {first}! We''ve told your groomer, and because you let us know ahead of time, there''s no late fee. If it''s going to be more than 20 minutes, we may not be able to fit your appointment in today, and that''s treated as a missed appointment. Drive safe!'::text))
 where key = 'helper_templates';
