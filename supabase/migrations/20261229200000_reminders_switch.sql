-- Our own switch for appointment reminders (Dec 29, 2026; Ellice: DaySmart keeps sending the reminders while clients
-- move over to the new system, then we switch). Only the 3-day and 1-hour reminders follow this switch. Booking,
-- moved, cancelled, ready and typed texts don't.
-- MERGING THIS TURNS OUR REMINDERS OFF until staff tap "Turn our reminders on" on the Texts screen.
-- Pretend (TEST) clients still get reminders while it's off, so they can be tested.
-- Safe to run twice (it never turns the switch back off). To undo: put back private.queue_reminders from
-- 20261204002200_texting.sql and drop public.staff_set_reminders.

update public.app_settings set value = value || '{"reminders": false}'::jsonb
 where key = 'texting' and not value ? 'reminders';

create or replace function private.queue_reminders()
returns integer
language plpgsql
security definer
set search_path to ''
as $function$
declare a record; n integer := 0; on_for_all boolean := coalesce((private.texting() ->> 'reminders')::boolean, true);
begin
  if not coalesce((private.texting() ->> 'enabled')::boolean, false) then return 0; end if;
  for a in
    select ap.id, ap.client_id, ap.starts_at, ap.created_at, k.tpl, k.before
      from public.appointments ap
      join public.clients c on c.id = ap.client_id
     cross join (values ('reminder_3day', interval '72 hours'), ('reminder_1hr', interval '1 hour')) k(tpl, before)
     where ap.status = 'booked'
       and (on_for_all or c.is_test)
       and ap.starts_at > now()
       and ap.starts_at - k.before <= now() + interval '10 minutes'      -- due (or nearly)
       and ap.starts_at - k.before >= now() - interval '6 hours'         -- not long past (no late reminders)
       and ap.created_at <= ap.starts_at - k.before - interval '1 hour'  -- booked before the reminder time
       and not exists (select 1 from public.messages m where m.appointment_id = ap.id and m.template = k.tpl)
  loop
    -- One reminder per client per time: two pets in two appointments at once get one text each,
    -- which is fine; each names its own pet.
    perform private.queue_text(a.tpl, a.id, a.client_id, a.starts_at - a.before);
    n := n + 1;
  end loop;
  return n;
end;
$function$;

-- Staff turn our reminders on or off. Turning them off also drops real clients' reminders still waiting to go.
create or replace function public.staff_set_reminders(p_on boolean)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  if p_on is null then raise exception 'Say on or off.'; end if;
  update public.app_settings set value = value || jsonb_build_object('reminders', p_on) where key = 'texting';
  if not p_on then
    update public.messages m set status = 'cancelled', error = 'Our reminders were switched off'
     where m.status = 'queued' and m.template in ('reminder_3day', 'reminder_1hr')
       and not exists (select 1 from public.clients c where c.id = m.client_id and c.is_test);
  end if;
end;
$function$;
revoke all on function public.staff_set_reminders(boolean) from public, anon;
grant execute on function public.staff_set_reminders(boolean) to authenticated;

create or replace function public.staff_texting_state() returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when private.is_staff() then jsonb_build_object(
    'enabled', coalesce((private.texting() ->> 'enabled')::boolean, false),
    'testOnly', coalesce((private.texting() ->> 'test_only')::boolean, false),
    'reminders', coalesce((private.texting() ->> 'reminders')::boolean, true),
    'testNumbers', coalesce(private.texting() -> 'test_numbers', '[]'::jsonb)) end
$$;
