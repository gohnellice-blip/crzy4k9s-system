-- =====================================================================
-- Texts: our cancellation notice is 48 hours (not 24).
-- The 3-day reminder now says "please let us know by <48 hours before>".
-- =====================================================================
update public.app_settings
   set value = jsonb_set(value, '{reminder_3day}', to_jsonb(
     'Hi {first}! Reminder: {pets} is booked {day} at {time} with {groomer}. Need to change it? Please let us know by {cutoff} (we need 48 hours'' notice). {link} - Crzy4k9s & Cats 2 (calls: {calls}). Reply STOP to opt out.'::text))
 where key = 'text_templates';

create or replace function private.text_fill(p_template text, p_appt uuid, p_client uuid, p_message text default null)
returns text language plpgsql stable security definer set search_path = '' as $$
declare s jsonb := private.texting(); body text; c public.clients; a public.appointments;
        pets text; groomer text; loc timestamp;
begin
  body := (select value ->> p_template from public.app_settings where key = 'text_templates');
  if body is null then return null; end if;
  select * into c from public.clients where id = p_client;
  if p_appt is not null then
    select * into a from public.appointments where id = p_appt;
    select string_agg(distinct p.name, ' & ') into pets
      from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = p_appt;
    select string_agg(distinct st.display_name, ' & ') into groomer
      from public.appointment_staff x join public.staff st on st.id = x.staff_id where x.appointment_id = p_appt;
    loc := a.starts_at at time zone 'America/Toronto';
    body := replace(body, '{day}', trim(to_char(loc, 'FMDay, FMMonth FMDD')));
    body := replace(body, '{time}', lower(trim(to_char(loc, 'FMHH12:MI AM'))));
    -- 48 hours before the visit (our cancellation notice)
    body := replace(body, '{cutoff}', trim(to_char(loc - interval '48 hours', 'FMDay')) || ' at ' ||
                                      lower(trim(to_char(loc - interval '48 hours', 'FMHH12:MI AM'))));
  end if;
  body := replace(body, '{first}', coalesce(nullif(regexp_replace(c.first_name, '^TEST\s+', ''), ''), 'there'));
  body := replace(body, '{pets}', coalesce(pets, 'your pet'));
  body := replace(body, '{groomer}', coalesce(groomer, 'us'));
  body := replace(body, '{calls}', coalesce(s ->> 'calls', '(905) 960-2142'));
  body := replace(body, '{link}', coalesce(s ->> 'site', '') || case when c.link_code is not null then '?c=' || c.link_code else '' end);
  body := replace(body, '{message}', case when nullif(btrim(coalesce(p_message, '')), '') is null then ''
                                          else btrim(p_message) || ' ' end);
  return body;
end;
$$;
revoke all on function private.text_fill(text, uuid, uuid, text) from public;

-- Addresses: a unit before the street number is fine ("5-11 Anchor Crt", "Unit 5, 11 Anchor Crt").
create or replace function private.valid_address(a text)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(btrim(a), '') ~ '(^|[ ,#-])[0-9]+[A-Za-z]?[ ,]+[A-Za-z]{2,}'            -- street number + street
     and coalesce(a, '') ~* '[A-Z][0-9][A-Z][ -]?[0-9][A-Z][0-9]'                       -- Canadian postal code
     and length(btrim(a)) >= 15
$$;
revoke all on function private.valid_address(text) from public;
