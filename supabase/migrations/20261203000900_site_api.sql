-- =====================================================================
-- The client site, running on the new system
--
-- Plain English: Ellice's client site (landing page, new-client intake,
-- call back, feedback, lost link, personal links, cancel and "+"
-- requests, and the Staff 1 / Staff 2 WORK, PERSONAL, NOTES and
-- NOTIFICATIONS pages) used to talk to the Google Sheet. These two
-- functions answer it in exactly the same way, so the site looks and
-- works the same, but everything is stored in the new system:
--
--   site_post: everything the site SENDS (same "type" names as before)
--   site_get:  what a personal link LOADS (same answer as before)
--
-- Visitors can only use these two doors. They can't read or change
-- anything else. While test mode is on, every new client from the
-- intake is marked as a TEST client.
-- =====================================================================

-- ---------- settings ----------
create table if not exists public.app_settings (
  key   text primary key,
  value jsonb not null
);
alter table public.app_settings enable row level security;
create policy "staff: full access" on public.app_settings for all to authenticated
  using ((select private.is_staff())) with check ((select private.is_staff()));
revoke all on table public.app_settings from anon;
insert into public.app_settings (key, value) values ('test_mode', 'true') on conflict do nothing;

create or replace function private.test_mode()
returns boolean language sql stable security definer set search_path = '' as
$$ select coalesce((select (value)::text::boolean from public.app_settings where key = 'test_mode'), true) $$;

-- ---------- personal link codes (10 letters/numbers, no look-alikes) ----------
create or replace function private.new_link_code()
returns text language plpgsql volatile security definer set search_path = '' as $$
declare
  letters constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  code text;
begin
  loop
    code := '';
    for i in 1..10 loop
      code := code || substr(letters, 1 + floor(random() * length(letters))::integer, 1);
    end loop;
    exit when not exists (select 1 from public.clients where link_code = code)
          and not exists (select 1 from public.staff where link_code = code);
  end loop;
  return code;
end;
$$;

alter table public.clients add column link_code text unique;
alter table public.staff
  add column link_code text unique,
  add column site_number integer,
  add column personal_client_id uuid references public.clients (id) on delete set null;

create or replace function private.set_link_code()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.link_code is null then new.link_code := private.new_link_code(); end if;
  return new;
end;
$$;
create trigger clients_link_code before insert on public.clients
  for each row execute function private.set_link_code();

-- Staff added later get a link code too (Shauntra = Staff 1, Ellice = Staff 2).
create or replace function private.set_staff_site_fields()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.link_code is null then new.link_code := private.new_link_code(); end if;
  if new.site_number is null then
    new.site_number := case new.display_name when 'Shauntra' then 1 when 'Ellice' then 2 end;
  end if;
  return new;
end;
$$;
create trigger staff_site_fields before insert on public.staff
  for each row execute function private.set_staff_site_fields();

update public.clients set link_code = private.new_link_code() where link_code is null;
update public.staff set link_code = private.new_link_code() where link_code is null;
update public.staff set site_number = 1 where display_name = 'Shauntra';
update public.staff set site_number = 2 where display_name = 'Ellice';

-- ---------- requests: the sheet's Done box and the intake number ----------
alter table public.requests
  add column done boolean not null default false,
  add column intake_no text;

-- ---------- maintenance tasks for the NOTIFICATIONS page ----------
insert into public.tasks (title, every_days, priority)
select t.title, t.every_days, t.priority from (values
  ('Text personal links to new clients', 7, 'medium'),
  ('Privacy: clear personal details from finished requests', 7, 'medium'),
  ('Test every form: call back, new client, feedback, cancel, +', 30, 'medium'),
  ('Check 2-Step Verification on the business accounts', 30, 'low'),
  ('Review service lengths, prices and blog posts', 90, 'low')
) as t(title, every_days, priority)
where not exists (select 1 from public.tasks);

-- ---------- small helpers ----------
create or replace function private.site_clean(v text)
returns text language sql immutable set search_path = '' as
$$ select nullif(left(btrim(coalesce(v, '')), 1000), '') $$;

create or replace function private.clock(t timestamptz)
returns text language sql immutable set search_path = '' as
$$ select to_char(t at time zone 'America/Toronto', 'FMHH12:MI AM') $$;

create or replace function private.waited(hours numeric)
returns text language sql immutable set search_path = '' as $$
  select case when hours < 1 then 'under 1 hr' when hours < 2 then '1 hr'
              when hours < 48 then floor(hours)::text || ' hrs'
              else floor(hours / 24)::text || ' days' end
$$;


-- =====================================================================
-- site_get: what a personal link loads
-- =====================================================================
create or replace function public.site_get(p_code text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  code text := upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'));
  st public.staff;
  cl public.clients;
  today date := (now() at time zone 'America/Toronto')::date;
  result jsonb;
begin
  if length(code) <> 10 then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;

  select * into st from public.staff where link_code = code and active;
  if st.id is not null then
    select * into cl from public.clients where id = st.personal_client_id;
  else
    select * into cl from public.clients where link_code = code and status = 'active';
    if cl.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  end if;

  result := jsonb_build_object(
    'ok', true,
    'pet', coalesce((select string_agg(p.name, ', ' order by p.name) from public.pets p
                      where p.client_id = cl.id and p.status = 'active'), ''),
    'pets', coalesce((select jsonb_agg(jsonb_build_object('name', p.name, 'breed', coalesce(p.breed, ''),
                                                           'type', upper(p.species), 'gender', '') order by p.name)
                       from public.pets p where p.client_id = cl.id and p.status = 'active'), '[]'::jsonb),
    'appointments', coalesce((
      select jsonb_agg(x.j order by x.starts_at) from (
        select a.starts_at, jsonb_build_object(
          'ticket', a.id,
          'date', to_char(a.starts_at at time zone 'America/Toronto', 'YYYY-MM-DD'),
          'time', private.clock(a.starts_at),
          'service', coalesce((select string_agg(i.description, ' + ') from public.appointment_items i where i.appointment_id = a.id), ''),
          'pet', coalesce((select string_agg(distinct p.name, ' & ') from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = a.id), ''),
          'pets', coalesce((select jsonb_agg(distinct p.name) from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = a.id), '[]'::jsonb)
        ) as j
          from public.appointments a
         where a.client_id = cl.id and a.status = 'booked'
           and (a.starts_at at time zone 'America/Toronto')::date >= today) x), '[]'::jsonb),
    'notifications', coalesce((
      select jsonb_agg(n.j order by n.created_at desc) from (
        select r.created_at, jsonb_build_object(
          'label', case when r.kind = 'cancel' then 'Cancel request' else 'Appointment request' end,
          'date', to_char(r.created_at at time zone 'America/Toronto', 'YYYY-MM-DD'),
          'status', case r.status when 'approved' then 'Approved' when 'denied' then 'Denied' else 'Pending' end,
          'detail', case when r.kind = 'cancel' then coalesce(r.details ->> 'summary', '')
                         else concat_ws(' · ', nullif(r.details ->> 'pet', ''), nullif(r.details ->> 'service', '')) end,
          'message', coalesce(r.message_to_client, '')) as j
          from public.requests r
         where cl.id is not null and r.client_id = cl.id and r.kind in ('cancel', 'appointment')
         order by r.created_at desc limit 10) n), '[]'::jsonb));

  if st.id is not null then
    result := result || jsonb_build_object('staff',
      jsonb_build_object('number', st.site_number, 'name', st.display_name,
                         'work', private.site_work(st.id), 'notes', private.site_notes())
      || case when st.receives_requests then jsonb_build_object('alerts', private.site_alerts()) else '{}'::jsonb end);
  end if;
  return result;
end;
$$;

-- The WORK page: 60 days of this groomer's schedule, plus who else is working.
create or replace function private.site_work(p_staff uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  today date := (now() at time zone 'America/Toronto')::date;
  last date := today + 60;
  days jsonb := '{}'::jsonb;
  d date;
begin
  for d in
    select distinct (a.starts_at at time zone 'America/Toronto')::date
      from public.appointments a
     where a.status in ('booked', 'done')
       and (a.starts_at at time zone 'America/Toronto')::date between today and last
  loop
    days := days || jsonb_build_object(to_char(d, 'YYYY-MM-DD'), jsonb_build_object(
      'schedule', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'date', to_char(d, 'YYYY-MM-DD'),
                 'time', private.clock(a.starts_at),
                 'service', coalesce((select string_agg(i.description, ' + ') from public.appointment_items i where i.appointment_id = a.id), ''),
                 'pet', coalesce((select string_agg(distinct p.name, ' & ') from public.appointment_items i join public.pets p on p.id = i.pet_id where i.appointment_id = a.id), ''),
                 'personal', a.client_id = (select s.personal_client_id from public.staff s where s.id = p_staff))
               order by a.starts_at)
          from public.appointments a join public.appointment_staff ast on ast.appointment_id = a.id
         where ast.staff_id = p_staff and a.status in ('booked', 'done')
           and (a.starts_at at time zone 'America/Toronto')::date = d), '[]'::jsonb),
      'snapshot', coalesce((
        select jsonb_agg(jsonb_build_object('who', o.display_name,
                 'from', private.clock(o.first_start), 'to', private.clock(o.last_end), 'personal', '[]'::jsonb)
               order by o.first_start)
          from (select s.display_name, min(a.starts_at) as first_start, max(a.ends_at) as last_end
                  from public.appointments a
                  join public.appointment_staff ast on ast.appointment_id = a.id
                  join public.staff s on s.id = ast.staff_id
                 where ast.staff_id <> p_staff and a.status in ('booked', 'done')
                   and (a.starts_at at time zone 'America/Toronto')::date = d
                 group by s.display_name) o), '[]'::jsonb)));
  end loop;
  return jsonb_build_object('date', to_char(today, 'YYYY-MM-DD'), 'last', to_char(last, 'YYYY-MM-DD'), 'days', days);
end;
$$;

-- Staff notes not yet cleared, newest first (up to 30).
create or replace function private.site_notes()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(x.j order by x.created_at desc), '[]'::jsonb) from (
    select n.created_at, jsonb_build_object(
      'from', coalesce(s.display_name, ''), 'message', n.body,
      'when', to_char(n.created_at at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM'),
      'row', n.id, 'key', to_char(n.created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')) as j
      from public.staff_notes n left join public.staff s on s.id = n.author_id
     where not n.done order by n.created_at desc limit 30) x
$$;

-- The NOTIFICATIONS page (Ellice): open requests and maintenance tasks.
create or replace function private.site_alerts()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  today date := (now() at time zone 'America/Toronto')::date;
  urgent jsonb := '[]'::jsonb; reqs jsonb := '[]'::jsonb;
  due jsonb := '[]'::jsonb; upcoming jsonb := '[]'::jsonb; later jsonb := '[]'::jsonb;
  r record; hrs numeric; needs boolean; item jsonb; nxt date; late integer;
begin
  for r in
    select q.*, c.first_name, c.last_name from public.requests q left join public.clients c on c.id = q.client_id
     where not q.done and q.status <> 'done' order by q.created_at
  loop
    hrs := extract(epoch from (now() - r.created_at)) / 3600;
    needs := r.kind in ('cancel', 'appointment') and r.status = 'pending';
    item := jsonb_build_object(
      'title', initcap(replace(r.kind, '_', ' ')) || ': ' || concat_ws(' · ',
               nullif(coalesce(r.details ->> 'name', concat_ws(' ', r.first_name, r.last_name)), ''),
               nullif(r.details ->> 'pet', '')),
      'detail', 'Waiting ' || private.waited(hrs) || ' · ' || to_char(r.created_at at time zone 'America/Toronto', 'Mon FMDD, FMHH12:MI AM')
                || case when needs then ' · needs an answer' else '' end,
      'done', jsonb_build_object('kind', 'request', 'row', r.id,
               'key', to_char(r.created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')));
    if needs or hrs >= 24 then urgent := urgent || jsonb_build_array(item);
    else reqs := jsonb_build_array(item) || reqs; end if;  -- oldest first
  end loop;

  for r in
    select * from public.tasks t where t.active and t.every_days is not null
     order by case t.priority when 'high' then 0 when 'medium' then 1 else 2 end, t.title
  loop
    nxt := coalesce(r.last_done + r.every_days, today);
    late := today - nxt;
    item := jsonb_build_object('title', r.title,
      'detail', initcap(r.priority) || ' · every ' || r.every_days || ' days · ' ||
                case when late > 0 then late || ' days overdue' when late = 0 then 'due today'
                     else 'due ' || to_char(nxt, 'Mon FMDD') end,
      'done', jsonb_build_object('kind', 'task', 'row', r.id, 'key', r.title));
    if late >= 0 then due := due || jsonb_build_array(item);
    elsif late >= -7 then upcoming := upcoming || jsonb_build_array(item);
    else later := later || jsonb_build_array(item); end if;
  end loop;

  return jsonb_build_object('urgent', urgent, 'due', due, 'requests', reqs, 'upcoming', upcoming, 'later', later);
end;
$$;


-- =====================================================================
-- site_post: everything the site sends
-- =====================================================================
create or replace function public.site_post(p jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  kind_text text := coalesce(private.site_clean(p ->> 'type'), 'callback');
  st public.staff;
  cl public.clients;
  appt public.appointments;
  pet jsonb;
  new_client uuid;
  new_pet uuid;
  intake text;
  name_text text;
  hrs numeric;
  summary text;
  ticked text[];
  pet_lc text;
  digits text;
  strong text[];
  possible text[];
  rec record;
  n integer;
  req public.requests;
begin
  -- Spam trap: only bots fill in the hidden "website" box.
  if private.site_clean(p ->> 'website') is not null then return jsonb_build_object('ok', true); end if;

  -- ---------- new client intake ----------
  if kind_text = 'intake' then
    name_text := private.site_clean(p ->> 'name');
    if name_text is null or private.site_clean(p ->> 'phone') is null then
      return jsonb_build_object('ok', false, 'error', 'missing');
    end if;
    if jsonb_typeof(p -> 'pets') <> 'array' or not exists (
         select 1 from jsonb_array_elements(p -> 'pets') e where private.site_clean(e ->> 'name') is not null) then
      return jsonb_build_object('ok', false, 'error', 'nopets');
    end if;
    select coalesce(array_agg(x), '{}') into ticked from jsonb_array_elements_text(coalesce(p -> 'policies', '[]')) x;
    if not (ticked @> array['Cancellation', 'Late arrival', 'Grooming and handling', 'Disclosure of concerns', 'Emergency veterinary care'])
       or private.site_clean(p ->> 'signedAs') is null or (p ->> 'privacyConsent') is distinct from 'true' then
      return jsonb_build_object('ok', false, 'error', 'policies');
    end if;

    intake := 'IN-' || to_char(now() at time zone 'America/Toronto', 'YYMMDD-HH24MISS') || '-' || (10 + floor(random() * 90))::integer;
    insert into public.clients (first_name, last_name, phone, email, address, alternate_contact, is_test)
    values (case when private.test_mode() and name_text not like 'TEST%' then 'TEST ' else '' end || split_part(name_text, ' ', 1),
            nullif(btrim(substr(name_text, length(split_part(name_text, ' ', 1)) + 1)), ''),
            private.site_clean(p ->> 'phone'), private.site_clean(p ->> 'email'),
            private.site_clean(p ->> 'address'), private.site_clean(p ->> 'altContact'), private.test_mode())
    returning id into new_client;

    for pet in select * from jsonb_array_elements(p -> 'pets') limit 20 loop
      continue when private.site_clean(pet ->> 'name') is null;
      insert into public.pets (client_id, name, species, breed, age_note, weight_lbs, coat_type)
      values (new_client, private.site_clean(pet ->> 'name'),
              case upper(coalesce(pet ->> 'type', '')) when 'CAT' then 'cat' when 'DOG' then 'dog' else 'other' end,
              private.site_clean(pet ->> 'breed'), private.site_clean(pet ->> 'age'),
              nullif(substring(coalesce(pet ->> 'weight', '') from '(\d+(?:\.\d+)?)'), '')::numeric,
              private.site_clean(pet ->> 'coat'))
      returning id into new_pet;
      insert into public.pet_health (pet_id, vet_clinic, rabies_status)
      values (new_pet, private.site_clean(pet ->> 'vetClinic'),
              case when upper(coalesce(pet ->> 'rabies', '')) like 'YES%' then 'vaccinated'
                   when upper(coalesce(pet ->> 'rabies', '')) like '%NOTE%' then 'vet_note'
                   when upper(coalesce(pet ->> 'rabies', '')) like 'NO%' then 'not_vaccinated' else 'unknown' end);
      insert into public.pet_care_notes (pet_id, kind, body)
      select new_pet, 'groomer_note', concat_ws(E'\n',
               'From the intake (' || intake || ')',
               'Grooming history: ' || private.site_clean(pet ->> 'history'),
               'Temperament: ' || private.site_clean(pet ->> 'temperament'),
               'Service wanted: ' || private.site_clean(pet ->> 'service'),
               'Concerns to address: ' || private.site_clean(pet ->> 'concerns'),
               'Does not want: ' || private.site_clean(pet ->> 'dontWant'),
               'Recommendation: ' || private.site_clean(pet ->> 'recommendation'));
    end loop;

    insert into public.agreements (client_id, policy_version, policies, signed_as, privacy_consent)
    values (new_client, coalesce(private.site_clean(p ->> 'policyVersion'), 'unknown'), ticked,
            private.site_clean(p ->> 'signedAs'), true);

    insert into public.requests (kind, client_id, intake_no, details)
    values ('intake', new_client, intake, jsonb_build_object(
      'name', name_text, 'phone', private.site_clean(p ->> 'phone'),
      'pet', (select string_agg(private.site_clean(e ->> 'name') || ' (' || coalesce(private.site_clean(e ->> 'type'), '?') || ')', ', ')
                from jsonb_array_elements(p -> 'pets') e where private.site_clean(e ->> 'name') is not null),
      'callbackTime', private.site_clean(p ->> 'callbackTime'),
      'bookingWorks', private.site_clean(p ->> 'bookingWorks'),
      'bookingNot', private.site_clean(p ->> 'bookingNot'),
      'emergencyNotes', private.site_clean(p ->> 'emergencyNotes'),
      'pets', p -> 'pets'));
    return jsonb_build_object('ok', true, 'intakeNo', intake);
  end if;

  -- ---------- "forgot to mention something" after an intake ----------
  if kind_text = 'intake note' then
    select * into req from public.requests where intake_no = private.site_clean(p ->> 'intakeNo') and kind = 'intake';
    if req.id is null or private.site_clean(p ->> 'note') is null then
      return jsonb_build_object('ok', false, 'error', 'notfound');
    end if;
    if right(regexp_replace(coalesce(req.details ->> 'phone', ''), '\D', '', 'g'), 10)
       <> right(regexp_replace(coalesce(p ->> 'phone', ''), '\D', '', 'g'), 10) then
      return jsonb_build_object('ok', false, 'error', 'nomatch');
    end if;
    update public.requests
       set details = jsonb_set(details, '{addedNotes}', coalesce(details -> 'addedNotes', '[]'::jsonb) || to_jsonb(private.site_clean(p ->> 'note')))
     where id = req.id;
    return jsonb_build_object('ok', true);
  end if;

  -- ---------- staff: notes and DONE buttons ----------
  if kind_text in ('staff note', 'staff note done', 'staff done') then
    select * into st from public.staff
     where link_code = upper(regexp_replace(coalesce(p ->> 'code', ''), '[^A-Za-z0-9]', '', 'g')) and active;
    if st.id is null then return jsonb_build_object('ok', false, 'error', 'notstaff'); end if;

    if kind_text = 'staff note' then
      if private.site_clean(p ->> 'message') is null then return jsonb_build_object('ok', false, 'error', 'empty'); end if;
      insert into public.staff_notes (author_id, body) values (st.id, private.site_clean(p ->> 'message'));
      return jsonb_build_object('ok', true, 'notes', private.site_notes());
    end if;

    if kind_text = 'staff note done' then
      update public.staff_notes set done = true where id::text = p ->> 'row' and not done;
      get diagnostics n = row_count;
      return jsonb_build_object('ok', n = 1, 'error', case when n = 1 then null else 'moved' end, 'notes', private.site_notes());
    end if;

    -- staff done (Ellice's NOTIFICATIONS page)
    if not st.receives_requests then return jsonb_build_object('ok', false, 'error', 'notstaff'); end if;
    if p ->> 'kind' = 'task' then
      update public.tasks set last_done = (now() at time zone 'America/Toronto')::date where id::text = p ->> 'row';
    elsif p ->> 'kind' = 'request' then
      update public.requests set done = true, handled_at = now(), handled_by = st.id where id::text = p ->> 'row';
    else
      return jsonb_build_object('ok', false, 'error', 'kind');
    end if;
    get diagnostics n = row_count;
    return jsonb_build_object('ok', n = 1, 'error', case when n = 1 then null else 'moved' end, 'alerts', private.site_alerts());
  end if;

  -- ---------- returning clients: cancel and "+" requests ----------
  if kind_text in ('cancel', 'appointment') then
    select * into cl from public.clients
     where link_code = upper(regexp_replace(coalesce(p ->> 'code', ''), '[^A-Za-z0-9]', '', 'g')) and status = 'active';
    if cl.id is null then
      select c.* into cl from public.clients c join public.staff s on s.personal_client_id = c.id
       where s.link_code = upper(regexp_replace(coalesce(p ->> 'code', ''), '[^A-Za-z0-9]', '', 'g'));
    end if;
    if cl.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;

    if kind_text = 'cancel' then
      if (p ->> 'acknowledged') is distinct from 'true' then return jsonb_build_object('ok', false, 'error', 'acknowledge'); end if;
      select * into appt from public.appointments
       where id::text = p ->> 'ticket' and client_id = cl.id and status = 'booked';
      if appt.id is null then return jsonb_build_object('ok', false, 'error', 'noappointment'); end if;
      hrs := extract(epoch from (appt.starts_at - now())) / 3600;
      summary := to_char(appt.starts_at at time zone 'America/Toronto', 'YYYY-MM-DD') || ' ' || private.clock(appt.starts_at)
        || coalesce(' | ' || (select string_agg(distinct pp.name, ' & ') from public.appointment_items i join public.pets pp on pp.id = i.pet_id where i.appointment_id = appt.id), '')
        || coalesce(' | ' || (select string_agg(i.description, ' + ') from public.appointment_items i where i.appointment_id = appt.id), '');
      insert into public.requests (kind, client_id, appointment_id, details)
      values ('cancel', cl.id, appt.id, jsonb_build_object(
        'summary', summary,
        'notice', case when hrs < 24 then 'LESS THAN 24 HRS NOTICE (up to 100% fee acknowledged)'
                       when hrs < 48 then 'LESS THAN 48 HRS NOTICE (up to 50% fee acknowledged)'
                       else '48+ hrs notice' end,
        'acknowledged', true));
    else
      insert into public.requests (kind, client_id, details)
      values ('appointment', cl.id, jsonb_build_object(
        'pet', private.site_clean(p ->> 'pet'), 'service', private.site_clean(p ->> 'service'),
        'bookingWorks', private.site_clean(p ->> 'bookingWorks'), 'bookingNot', private.site_clean(p ->> 'bookingNot'),
        'notes', private.site_clean(p ->> 'notes')));
    end if;
    return jsonb_build_object('ok', true);
  end if;

  -- ---------- call back, feedback, lost link ----------
  if private.site_clean(p ->> 'name') is null or private.site_clean(p ->> 'phone') is null then
    return jsonb_build_object('ok', false, 'error', 'missing');
  end if;

  summary := null;
  if kind_text = 'lost link' then
    -- Match the pet's name, then the last 4 digits of the phone. The result is for staff only.
    pet_lc := lower(btrim(p ->> 'name'));
    digits := right(regexp_replace(coalesce(p ->> 'phone', ''), '\D', '', 'g'), 4);
    strong := '{}'; possible := '{}';
    for rec in
      select distinct c.id, concat_ws(' ', c.first_name, c.last_name) as who, c.link_code, c.phone
        from public.clients c join public.pets pp on pp.client_id = c.id
       where c.status = 'active' and lower(pp.name) = pet_lc
    loop
      if digits <> '' and right(regexp_replace(coalesce(rec.phone, ''), '\D', '', 'g'), 4) = digits then
        strong := strong || (rec.who || ' → code ' || rec.link_code);
      else
        possible := possible || (rec.who || ' → code ' || rec.link_code);
      end if;
    end loop;
    summary := case when cardinality(strong) = 1 then 'MATCH (pet name + phone): ' || strong[1]
                    when cardinality(strong) > 1 then 'MORE THAN ONE MATCH: check before sending: ' || array_to_string(strong, '; ')
                    when cardinality(possible) > 0 then 'POSSIBLE MATCH (pet name only): ' || array_to_string(possible[1:5], '; ')
                    else 'No match found' end;
  end if;

  insert into public.requests (kind, details)
  values (case kind_text when 'callback' then 'callback' when 'feedback' then 'feedback'
                         when 'lost link' then 'lost_link' else 'other' end,
          jsonb_build_object(
            'name', case when kind_text = 'lost link' then 'Pet: ' || private.site_clean(p ->> 'name') else private.site_clean(p ->> 'name') end,
            'phone', private.site_clean(p ->> 'phone'),
            'callbackTime', private.site_clean(p ->> 'callbackTime'),
            'notes', private.site_clean(p ->> 'notes'),
            'match', summary));
  return jsonb_build_object('ok', true);
end;
$$;

revoke all on function private.site_work(uuid) from public;
revoke all on function private.site_notes() from public;
revoke all on function private.site_alerts() from public;
revoke all on function public.site_get(text) from public;
revoke all on function public.site_post(jsonb) from public;
grant execute on function public.site_get(text) to anon, authenticated;
grant execute on function public.site_post(jsonb) to anon, authenticated;

-- Staff screens: the client's personal link code is shown to staff only (clients table is staff-only already).
