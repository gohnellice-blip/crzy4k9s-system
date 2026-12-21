-- Texting go-live (Dec 21, Ellice: "choose one consistent wording, still learning / make mistakes";
-- "don't add STOP unless necessary").
-- 1. One wording for every automated-helper disclosure: "still learning, so it/I may make mistakes".
-- 2. "Reply STOP to opt out." added only to the Care Within Reach offer text (an offer of a service).
-- Settings only: no tables or functions change. Other wordings in these settings are kept as they are.

update public.app_settings
   set value = value || jsonb_build_object(
     'footer', ' (Automated helper, still learning, so it may make mistakes. Text HUMAN and Shauntra or Ellice will reply as soon as they can.)')
 where key = 'helper_templates';

update public.app_settings
   set value = value || jsonb_build_object(
     'busy', 'Hi, I''m an automated helper Ellice designed to help 24/7! We''re with pets right now, but I may still be able to help, so ask away! If I can''t, I''ll pass it along. Or text HUMAN with your question and Shauntra and Ellice will reply as soon as they can. (I''m still learning, so I may make mistakes.)',
     'after_hours', 'Hi, I''m an automated helper Ellice designed to help 24/7! We''re closed right now, but I may still be able to help, so ask away! If I can''t, I''ll pass it along. Or text HUMAN with your question and Shauntra and Ellice will reply as soon as they can. (I''m still learning, so I may make mistakes.)',
     'new_number', 'Hi! I''m the automated helper at Crzy4k9s & Cats 2. New to us? Start here: {site} Or tell us what you need, and Shauntra and Ellice will reply as soon as they can. (I''m still learning, so I may make mistakes.)',
     'care_offer', 'Hi {first}! A Care Within Reach spot has opened for {message}After that it goes to the next pet waiting. Can''t make that day? Reply NO and you keep your place on the list. - Crzy4k9s & Cats 2. Reply STOP to opt out.')
 where key = 'text_templates';
