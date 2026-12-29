-- Plain "no fee" wording in the cancel-by-text reply (Ellice, Dec 29: "i dont like FREE i just dont want
-- there to be any confusion for clients who arent being charged a fee"). Wording only.
update public.app_settings
   set value = value || jsonb_build_object('cancel_free',
     'Hi {first}! {pet} is booked {when}. There''s no fee to cancel. Reply YES to cancel or NO to keep it. Rather move it? {link}')
 where key = 'helper_templates';
