-- Care Within Reach wording, her OK Dec 20 ("yes"):
--   * form "Keeping your spot": reply C at least 24 hours before, or the spot goes on and it counts as a missed visit
--     (matches the 48 h reminder / 24 h release in 20261220091000);
--   * form "Missed visits": the 10-minute line becomes the running-late rule (never "however late they are");
--   * the miss text's last line offers a way to explain instead of inviting a reply (her words: it "offers a way to
--     explain if there was truly a reason beyond their control"). Proposed line, awaiting her look:
--     "If something truly beyond your control kept you from coming or from letting us know in time, you're welcome
--      to tell us."
-- Safe to run twice.
update public.app_settings
   set value = jsonb_set(value, '{points}', (
         select jsonb_agg(case
                  when p ->> 0 = 'Keeping your spot'
                    then jsonb_build_array(p ->> 0, replace(p ->> 1, 'Please reply C to confirm at least 48 hours before.',
                         'Please reply C to confirm at least 24 hours before. If we don''t hear back by then, the spot goes to the next pet waiting and it counts as a missed visit.'))
                  when p ->> 0 = 'Missed visits'
                    then jsonb_build_array(p ->> 0, replace(p ->> 1, 'Arriving more than 10 minutes late without telling us counts as a missed visit.',
                         'Running late? Text us before your visit time. We''ll still do the visit if the day allows, and if we can''t, we''ll find you a new time. If you arrive late without telling us and we can''t fit the visit in, it counts as a missed visit.'))
                  else p end order by o)
           from jsonb_array_elements(value -> 'points') with ordinality t(p, o)))
 where key = 'care_form';

update public.app_settings
   set value = jsonb_set(value, '{care_missed}', to_jsonb(replace(value ->> 'care_missed',
         'If an emergency or something outside your control got in the way, reply and tell us what happened and we''ll take a look.',
         'If something truly beyond your control kept you from coming or from letting us know in time, you''re welcome to tell us.')))
 where key = 'text_templates' and value ? 'care_missed';

update public.app_settings set value = jsonb_set(value, '{version}', to_jsonb('Care Within Reach form v5 - 2026-12-20'::text))
 where key = 'care_form' and value ->> 'version' = 'Care Within Reach form v4 - 2026-12-19';
