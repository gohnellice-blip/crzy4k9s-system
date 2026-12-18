-- SH-16 (Ellice, Dec 18): a sent skin and coat assessment gets its own text,
-- "{pets}'s skin and coat assessment is ready to view!", instead of the "visit notes are ready" text.
-- An assessment is a visit summary whose checks hold form = ['assessment'] (web/assessment.js).
-- Safe to run twice.

update public.app_settings set value = value || jsonb_build_object(
  'assessment_ready', 'Hi {first}! {pets}''s skin and coat assessment is ready to view! {link}#screen-visits - Crzy4k9s & Cats 2. Reply STOP to opt out.')
 where key = 'text_templates';

create or replace function private.visit_notes_texts() returns trigger
language plpgsql security definer set search_path = '' as $$
declare tpl text := case when coalesce(new.checks -> 'form', '[]'::jsonb) ? 'assessment' then 'assessment_ready' else 'visit_notes' end;
begin
  if new.status = 'sent' and (tg_op = 'INSERT' or old.status is distinct from 'sent') and new.appointment_id is not null
     and not exists (select 1 from public.messages m where m.appointment_id = new.appointment_id and m.template = tpl) then
    perform private.queue_text(tpl, new.appointment_id,
      (select client_id from public.appointments where id = new.appointment_id));
  end if;
  return new;
end;
$$;
