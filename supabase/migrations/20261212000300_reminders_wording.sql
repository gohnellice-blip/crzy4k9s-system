-- =====================================================================
-- Paste-in 96: CLEARER TEXT WORDING (Dec 12, 2026, Ellice)
-- Appointment texts (confirmations, reminders, cancellations, changes) stay ON for everyone who books:
-- under CASL they don't need consent (they complete a booking the client asked for), but they keep
-- our name + "Reply STOP". The wording now says plainly: turn them off or reply STOP and you're
-- still responsible for your appointments and any cancellation or missed-appointment fees.
-- Only the words change (version v2; nobody has answered v1 yet). Safe to run twice.
-- =====================================================================

create or replace function private.offers_wording() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare d text := right(regexp_replace(coalesce(private.texting() ->> 'from', ''), '\D', '', 'g'), 10); num text;
begin
  num := case when length(d) = 10 then '(' || substr(d, 1, 3) || ') ' || substr(d, 4, 3) || '-' || substr(d, 7) else 'our salon number' end;
  return jsonb_build_object(
    'version', 'Offers v2 - 2026-12-12',
    'label', 'Yes, also text me when my pet is due for a visit, and the occasional offer.',
    'explain', 'Appointment texts (booking confirmations, reminders, cancellations and changes to your visits) go to everyone who books. '
            || 'If you turn them off or reply STOP, you''re still responsible for your appointments and any cancellation or missed-appointment fees. '
            || 'This box is only for the extras, and you don''t need it to book. We text from ' || num
            || ' using Quo, a messaging service. Message and data rates may apply. Reply STOP any time to stop all texts.');
end;
$$;
