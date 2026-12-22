-- One-time heads-up text to clients when texting goes live (Dec 21, 2026; wording approved by Ellice Dec 21).
-- Staff send it from the Texts screen with "Send heads-up text". It goes once per phone number to active clients
-- who said yes to texts and haven't replied STOP. In test mode it only goes to the test numbers, so it can be tried
-- first; real clients get it only after "Go live". Pressing it again never sends a second copy.
-- Safe to run twice. To undo: drop function public.staff_heads_up; remove the 'heads_up' template.

update public.app_settings set value = value || jsonb_build_object('heads_up',
  'Hi {first}! It''s Shauntra and Ellice at Crzy4k9s & Cats 2. From now on, your booking confirmations and reminders will come by text from this number. You can text us here too: an automated helper answers simple questions (it''s still learning, so it may make mistakes) and we''ll reply to the rest. You can book, move or see your visits anytime at app.crzy4k9s.ca')
 where key = 'text_templates';

-- p_send false = just count who would get it; true = queue it now.
create or replace function public.staff_heads_up(p_send boolean default false)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare test_only boolean := coalesce((private.texting() ->> 'test_only')::boolean, false);
        enabled boolean := coalesce((private.texting() ->> 'enabled')::boolean, false);
        r record; n int := 0; sent_before int;
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  select count(distinct phone) into sent_before from public.messages
   where template = 'heads_up' and direction = 'outgoing' and status in ('queued', 'sending', 'sent', 'delivered');
  for r in
    select distinct on (private.e164(c.phone)) c.id, private.e164(c.phone) phone
      from public.clients c
     where c.status = 'active' and c.text_consent and c.text_stopped_at is null
       and private.e164(c.phone) is not null
       and private.text_allowed(private.e164(c.phone))
       and not exists (select 1 from public.messages m where m.template = 'heads_up' and m.direction = 'outgoing'
                        and m.phone = private.e164(c.phone) and m.status in ('queued', 'sending', 'sent', 'delivered'))
     order by private.e164(c.phone), c.updated_at desc
  loop
    n := n + 1;
    if p_send and enabled then perform private.queue_text('heads_up', null, r.id, now()); end if;
  end loop;
  return jsonb_build_object('count', n, 'sent', p_send and enabled and n > 0, 'test_only', test_only,
                            'enabled', enabled, 'sent_before', sent_before);
end;
$function$;
revoke all on function public.staff_heads_up(boolean) from public, anon;
grant execute on function public.staff_heads_up(boolean) to authenticated;
