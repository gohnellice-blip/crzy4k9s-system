-- Booking texts go out right away (Ellice, Dec 29: booked online, "got no confirmation text").
-- They were held for one minute, but the sender was only nudged at once and then every 5 minutes,
-- so a confirmation could take about 6 minutes. The hold isn't needed: the sender is nudged only after the whole
-- booking is saved, and texts_take_due fills in the pet and groomer names again just before sending.
-- Quiet hours (8 am to 8 pm) still apply through queue_text.
create or replace function private.appointment_insert_texts()
returns trigger language plpgsql security definer set search_path to '' as $function$
begin
  if new.source = 'client' and new.starts_at > now() then
    perform private.queue_text(case when new.status = 'requested' then 'request_received' else 'approved' end,
                               new.id, new.client_id, now());
  end if;
  return new;
end;
$function$;
