-- 116 (Dec 14, plan 15): one name for the groomer's after-visit notes: "visit summary" (was "visit notes" / "report card").
-- Only the client text changes. The link still opens Visit history (#screen-visits). Safe to run twice.
update public.app_settings
   set value = jsonb_set(value, '{visit_notes}',
     to_jsonb('Hi {first}! {pets}''s visit summary is ready: {link}#screen-visits - Crzy4k9s & Cats 2. Reply STOP to opt out.'::text))
 where key = 'text_templates';

-- Check: should say "visit summary is ready"
select value ->> 'visit_notes' as visit_summary_text from public.app_settings where key = 'text_templates';
