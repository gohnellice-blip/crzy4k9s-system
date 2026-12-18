-- STOP covers the phone number (Ellice's OK, Dec 18, option 3A).
-- A STOP comes from a phone. When the same mobile number is on more than one client record (a duplicate,
-- or family members sharing a phone), a STOP used to stop only one of the records, so the phone could
-- still get reminders for the other. Now a STOP on one record stops every record with that number, START
-- turns them all back on, and a record that takes on a stopped number is stopped too.
-- Different phone numbers still opt out separately. Sends nothing. Safe to run twice.

create or replace function private.stop_follows_phone() returns trigger
language plpgsql security definer set search_path = '' as $$
declare ph text := private.e164(new.phone);
begin
  if ph is null or new.text_stopped_at is not distinct from old.text_stopped_at then return null; end if;
  if new.text_stopped_at is not null then
    update public.clients c set text_consent = false, text_stopped_at = new.text_stopped_at
     where c.id <> new.id and c.text_stopped_at is null and private.e164(c.phone) = ph;
    update public.messages m set status = 'cancelled', error = 'This number replied STOP'
     where m.phone = ph and m.direction = 'outgoing' and m.status = 'queued';
  else
    update public.clients c set text_consent = true, text_stopped_at = null
     where c.id <> new.id and c.text_stopped_at is not null and private.e164(c.phone) = ph;
  end if;
  return null;
end;
$$;
revoke all on function private.stop_follows_phone() from public, anon, authenticated;
drop trigger if exists clients_stop_follows_phone on public.clients;
create trigger clients_stop_follows_phone after update of text_stopped_at on public.clients
  for each row execute function private.stop_follows_phone();

-- A new record, or a record whose number changes, takes on a STOP already given from that number.
create or replace function private.stop_on_shared_phone() returns trigger
language plpgsql security definer set search_path = '' as $$
declare ph text := private.e164(new.phone); at_ timestamptz;
begin
  if ph is null or new.text_stopped_at is not null then return new; end if;
  if tg_op = 'UPDATE' and private.e164(old.phone) is not distinct from ph then return new; end if;
  select min(c.text_stopped_at) into at_ from public.clients c
   where c.id <> new.id and c.text_stopped_at is not null and private.e164(c.phone) = ph;
  if at_ is not null then new.text_stopped_at := at_; new.text_consent := false; end if;
  return new;
end;
$$;
revoke all on function private.stop_on_shared_phone() from public, anon, authenticated;
drop trigger if exists clients_stop_on_shared_phone on public.clients;
create trigger clients_stop_on_shared_phone before insert or update of phone on public.clients
  for each row execute function private.stop_on_shared_phone();

-- Records that already share a number with a stopped record.
update public.clients c set text_consent = false, text_stopped_at = s.at_
  from (select private.e164(phone) as ph, min(text_stopped_at) as at_ from public.clients
         where text_stopped_at is not null and private.e164(phone) is not null group by 1) s
 where c.text_stopped_at is null and private.e164(c.phone) = s.ph;
