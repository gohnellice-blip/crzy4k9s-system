-- A double tap on "Send text" (or the same tap on two phones) queued the same text twice.
-- staff_send_text is unchanged except: the same words to the same client within 10 seconds
-- return the text already queued. Covers typed texts and one-tap texts such as "ready for pickup".

CREATE OR REPLACE FUNCTION public.staff_send_text(p_client uuid, p_body text DEFAULT NULL::text, p_template text DEFAULT NULL::text, p_appt uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_variable
declare c public.clients; phone text; body text; new_id uuid;
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  select * into c from public.clients where id = p_client;
  if c.id is null then raise exception 'Client not found.'; end if;
  phone := private.e164(c.phone);
  if phone is null then raise exception 'This client has no usable mobile number.'; end if;
  if c.text_stopped_at is not null then raise exception 'This client replied STOP, so texts can''t be sent until they reply START.'; end if;
  if not private.text_allowed(phone) then raise exception 'Test mode is on: only test numbers can be texted. Go live in Texts first.'; end if;
  body := case when p_template is not null then private.text_fill(p_template, p_appt, p_client)
               else nullif(btrim(coalesce(p_body, '')), '') end;
  if body is null then raise exception 'Type a message first.'; end if;
  if not coalesce((private.texting() ->> 'enabled')::boolean, false) then
    raise exception 'Texting is paused. Switch it on in Texts first.';
  end if;
  -- The same words to the same client twice within 10 seconds is a double tap (or two phones): send once.
  perform pg_advisory_xact_lock(hashtext('staff_send_text:' || p_client::text));
  select m.id into new_id from public.messages m
   where m.client_id = p_client and m.direction = 'outgoing' and m.body = body
     and m.created_at > now() - interval '10 seconds' and m.status not in ('failed', 'cancelled')
   order by m.created_at desc limit 1;
  if new_id is not null then return new_id; end if;
  insert into public.messages (client_id, appointment_id, direction, phone, body, template, status, send_after, created_by)
  values (p_client, p_appt, 'outgoing', phone, body,
          coalesce(p_template, 'typed'),
          'queued', now(), (select auth.uid()))
  returning id into new_id;
  perform private.kick_sender();
  return new_id;
end;
$function$;
