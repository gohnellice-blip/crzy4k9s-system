-- Next year's schedule, step 4: publish, confirm, follow up, release (Ellice "ok", Dec 19 9:10 pm).
--
-- Plain English:
--   * Publish (staff, from the draft): books every planned visit and sends each household ONE text with a link
--     (wording approved). The usual per-visit "you're booked" texts are switched off while publishing.
--     A visit whose time was taken since the draft is not booked: it goes on the draft's "Needs you" list.
--   * Clients see "Your visits for the year" on their home screen with CONFIRM THESE DATES. Confirming sends
--     the approved thank-you text.
--   * 3 days after publishing, anyone who hasn't confirmed gets one reminder text (daily job, 10 am).
--   * Staff see who has confirmed, who is waiting, and after 7 days a "Not confirmed yet" list to phone.
--     "Confirmed by phone" marks it done (no text). "Release these times" cancels that household's visits from
--     this schedule with no fee and no text. Nothing is ever cancelled by itself.
--   * Preference deadline (approved dates): the sign-up screen says "Please tell us by Sunday, January 31...".
--     Two staff buttons send the approved texts: VIP first pick (by Jan 24) and a reminder to regulars who
--     haven't answered (by Jan 31). Each shows how many it will text first. Test mode still applies to every text.
--
-- New: table schedule_year_clients; column schedule_draft_visits.appointment_id; app_settings.year_planning;
-- 5 text wordings; functions staff_year_publish_step, staff_year_clients, staff_year_confirm_for,
-- staff_year_release, staff_prefs_texts, site_year_status, site_year_confirm, private.year_followups (+ daily job).
-- To undo: drop those functions/table/column, remove the 5 wordings and the 'year-followups' job.

alter table public.schedule_drafts drop constraint if exists schedule_drafts_status_check;
alter table public.schedule_drafts add constraint schedule_drafts_status_check
  check (status in ('building', 'ready', 'publishing', 'published', 'discarded'));
alter table public.schedule_draft_visits add column if not exists appointment_id uuid references public.appointments (id) on delete set null;

create table if not exists public.schedule_year_clients (
  draft_id     uuid not null references public.schedule_drafts (id) on delete cascade,
  client_id    uuid not null references public.clients (id) on delete cascade,
  visits       integer not null default 0,
  published_at timestamptz not null default now(),
  reminded_at  timestamptz,
  confirmed_at timestamptz,
  confirmed_by text check (confirmed_by in ('client', 'staff')),
  released_at  timestamptz,
  released_by  uuid references public.staff (id) on delete set null,
  primary key (draft_id, client_id)
);
alter table public.schedule_year_clients enable row level security;
drop policy if exists "staff: read" on public.schedule_year_clients;
create policy "staff: read" on public.schedule_year_clients for select to authenticated using ((select private.is_staff()));
revoke all on public.schedule_year_clients from anon, authenticated;
grant select on public.schedule_year_clients to authenticated;

insert into public.app_settings (key, value)
values ('year_planning', '{"year": "2027-03-01", "vipDeadline": "2027-01-24", "prefsDeadline": "2027-01-31"}'::jsonb)
on conflict (key) do nothing;

-- Approved wording (Dec 19). {message} carries "13 visits, starting Monday, March 8." for year_booked.
update public.app_settings set value = value || jsonb_build_object(
  'year_booked', 'Hi {first}! {pets}''s visits from March to February are booked: {message}Please look them over and tap Confirm, or move any that don''t work: {link} - Crzy4k9s & Cats 2. Reply STOP to opt out.',
  'year_confirm_reminder', 'Hi {first}, just checking you saw {pets}''s visits for the year. Please tap Confirm, or move any that don''t work, so we can hold your spots: {link} - Crzy4k9s & Cats 2',
  'year_confirmed', 'Thanks {first}, {pets}''s visits for the year are confirmed! We''ll still send a reminder before each one. - Crzy4k9s & Cats 2',
  'prefs_vip', 'Hi {first}! As a VIP, you get first pick for next year. Please tell us which days and times work for {pets} by Sunday, January 24: {link} - Crzy4k9s & Cats 2. Reply STOP to opt out.',
  'prefs_reminder', 'Hi {first}! We''re planning next year''s visits now. Please tell us which days and times work for {pets} by Sunday, January 31, so we can save your spots: {link} - Crzy4k9s & Cats 2. Reply STOP to opt out.')
 where key = 'text_templates';

-- The price to put on a published visit: what this pet last paid for the same thing (else its last visit's price).
create or replace function private.year_visit_price(p_pet uuid, p_what text)
returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select coalesce(i.final_price, i.quoted_price) from public.appointment_items i join public.appointments a on a.id = i.appointment_id
      where i.pet_id = p_pet and a.status = 'done' and i.description is not distinct from p_what
      order by a.starts_at desc limit 1),
    (select coalesce(i.final_price, i.quoted_price) from public.appointment_items i join public.appointments a on a.id = i.appointment_id
      where i.pet_id = p_pet and a.status = 'done' order by a.starts_at desc, coalesce(i.final_price, i.quoted_price) desc limit 1), 0)
$$;
revoke all on function private.year_visit_price(uuid, text) from public;

-- Publish in batches of about 4 seconds (call again until left = 0).
create or replace function public.staff_year_publish_step(p_draft uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  dr public.schedule_drafts; c uuid; v public.schedule_draft_visits; started timestamptz := clock_timestamp();
  ap uuid; ok boolean; why text; n_booked int; first_at timestamptz; left_n int; x jsonb;
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  select * into dr from public.schedule_drafts where id = p_draft for update;
  if dr.id is null or dr.status not in ('ready', 'publishing') then raise exception 'That draft can''t be published (it isn''t finished, or was already published).'; end if;
  if dr.status = 'ready' then
    if exists (select 1 from public.schedule_drafts where status in ('publishing', 'published') and year_start = dr.year_start) then
      raise exception 'A schedule for this year was already published.';
    end if;
    update public.schedule_drafts set status = 'publishing' where id = p_draft;
  end if;
  for c in select distinct dv.client_id from public.schedule_draft_visits dv
            where dv.draft_id = p_draft and dv.starts_at is not null and dv.appointment_id is null and dv.how not in ('none', 'already')
              and not exists (select 1 from public.schedule_year_clients y where y.draft_id = p_draft and y.client_id = dv.client_id)
            order by 1 loop
    exit when clock_timestamp() - started > interval '4 seconds';
    perform set_config('app.no_texts', 'on', true);
    -- The draft already passed every booking rule; only a clash or new time off since then stops a visit now.
    perform set_config('crzy.skip_rules', 'on', true);
    for v in select * from public.schedule_draft_visits where draft_id = p_draft and client_id = c and starts_at is not null
               and appointment_id is null and how not in ('none', 'already') order by starts_at loop
      ok := true; why := null;
      if v.starts_at <= now() then ok := false; why := 'In the past now';
      elsif exists (select 1 from public.time_off t where t.staff_id = v.staff_id and t.starts_at < v.ends_at and t.ends_at > v.starts_at) then
        ok := false; why := 'Day off or closed since the draft: book by hand';
      else
        begin
          perform private.check_slot(v.staff_id, v.starts_at, v.ends_at, 'nails', false);
        exception when others then ok := false; why := 'Taken since the draft: book by hand';
        end;
      end if;
      if not ok then
        update public.schedule_draft_visits set how = 'none', note = why where id = v.id;
        continue;
      end if;
      insert into public.appointments (client_id, starts_at, ends_at, status, source)
      values (c, v.starts_at, v.ends_at, 'booked', 'staff') returning id into ap;
      insert into public.appointment_staff (appointment_id, staff_id) values (ap, v.staff_id);
      for x in select * from jsonb_array_elements(v.items) loop
        insert into public.appointment_items (appointment_id, pet_id, description, quoted_price)
        values (ap, (x ->> 'pet')::uuid, x ->> 'what', private.year_visit_price((x ->> 'pet')::uuid, x ->> 'what'));
      end loop;
      update public.schedule_draft_visits set appointment_id = ap where id = v.id;
    end loop;
    perform set_config('crzy.skip_rules', '', true);
    perform set_config('app.no_texts', '', true);
    select count(*), min(dv.starts_at) into n_booked, first_at from public.schedule_draft_visits dv
     where dv.draft_id = p_draft and dv.client_id = c and dv.appointment_id is not null;
    insert into public.schedule_year_clients (draft_id, client_id, visits) values (p_draft, c, n_booked);
    if n_booked > 0 then
      perform private.queue_text('year_booked', null, c, now(),
        n_booked || ' visit' || case when n_booked = 1 then '' else 's' end || ', starting '
        || trim(to_char(first_at at time zone 'America/Toronto', 'FMDay, FMMonth FMDD')) || '.');
    end if;
  end loop;
  select count(distinct dv.client_id) into left_n from public.schedule_draft_visits dv
   where dv.draft_id = p_draft and dv.starts_at is not null and dv.appointment_id is null and dv.how not in ('none', 'already')
     and not exists (select 1 from public.schedule_year_clients y where y.draft_id = p_draft and y.client_id = dv.client_id);
  if left_n = 0 then update public.schedule_drafts set status = 'published', finished_at = now() where id = p_draft; end if;
  return jsonb_build_object('left', left_n,
    'done', (select count(*) from public.schedule_year_clients where draft_id = p_draft),
    'booked', (select count(*) from public.schedule_draft_visits where draft_id = p_draft and appointment_id is not null));
end;
$$;

-- Staff: who has confirmed, who is waiting (days since publishing), who was released.
create or replace function public.staff_year_clients(p_draft uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when not private.is_staff() then null else coalesce(jsonb_agg(jsonb_build_object(
    'client', y.client_id, 'name', trim(c.first_name || ' ' || coalesce(c.last_name, '')), 'phone', c.phone,
    'visits', y.visits, 'published', y.published_at, 'reminded', y.reminded_at, 'confirmed', y.confirmed_at,
    'confirmedBy', y.confirmed_by, 'released', y.released_at,
    'days', floor(extract(epoch from (now() - y.published_at)) / 86400)::int)
    order by (y.confirmed_at is null and y.released_at is null) desc, y.published_at, c.first_name), '[]'::jsonb) end
    from public.schedule_year_clients y join public.clients c on c.id = y.client_id
   where y.draft_id = p_draft
$$;

create or replace function public.staff_year_confirm_for(p_draft uuid, p_client uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  update public.schedule_year_clients set confirmed_at = now(), confirmed_by = 'staff'
   where draft_id = p_draft and client_id = p_client and confirmed_at is null and released_at is null;
end;
$$;

-- Release: cancel this household's future visits from this schedule, no fee, no text (staff phoned them first).
create or replace function public.staff_year_release(p_draft uuid, p_client uuid)
returns integer language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  if not exists (select 1 from public.schedule_year_clients where draft_id = p_draft and client_id = p_client
                  and confirmed_at is null and released_at is null) then
    raise exception 'Nothing to release (already confirmed or released).';
  end if;
  perform set_config('app.no_texts', 'on', true);
  update public.appointments a set status = 'cancelled', cancelled_at = now(),
         cancel_reason = 'Year schedule released (not confirmed)'
   where a.status = 'booked' and a.starts_at > now()
     and a.id in (select dv.appointment_id from public.schedule_draft_visits dv where dv.draft_id = p_draft and dv.client_id = p_client);
  get diagnostics n = row_count;
  perform set_config('app.no_texts', '', true);
  update public.schedule_year_clients set released_at = now(), released_by = auth.uid()
   where draft_id = p_draft and client_id = p_client;
  return n;
end;
$$;

-- One reminder, 3 days after publishing, to anyone who hasn't confirmed (daily, 10 am).
create or replace function private.year_followups() returns integer
language plpgsql security definer set search_path = '' as $$
declare y record; n int := 0;
begin
  if not coalesce((private.texting() ->> 'enabled')::boolean, false) then return 0; end if;
  for y in select * from public.schedule_year_clients
            where confirmed_at is null and released_at is null and reminded_at is null and visits > 0
              and published_at <= now() - interval '3 days' loop
    perform private.queue_text('year_confirm_reminder', null, y.client_id);
    update public.schedule_year_clients set reminded_at = now() where draft_id = y.draft_id and client_id = y.client_id;
    n := n + 1;
  end loop;
  return n;
end;
$$;
revoke all on function private.year_followups() from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'year-followups';
    perform cron.schedule('year-followups', '0 15 * * *', 'select private.year_followups();');  -- 10 am Toronto (11 in summer)
  end if;
end $$;

-- Staff: the two preference texts. p_send = false only counts (and lists names) so staff see it first.
-- vip: every VIP regular. reminder: regulars who haven't told us their days and times yet.
-- Regular = active, not blocked, a finished visit in the last 9 months. Nobody gets the same one twice in 20 days.
create or replace function public.staff_prefs_texts(p_kind text, p_send boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare tpl text := case p_kind when 'vip' then 'prefs_vip' when 'reminder' then 'prefs_reminder' end;
        who uuid[]; names jsonb; k uuid;
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  if tpl is null then raise exception 'Pick vip or reminder.'; end if;
  select array_agg(c.id order by c.first_name), jsonb_agg(trim(c.first_name || ' ' || coalesce(c.last_name, '')) order by c.first_name)
    into who, names
    from public.clients c
   where c.merged_into is null and c.inactive_at is null and c.blocked_at is null and c.phone is not null
     and exists (select 1 from public.appointments a where a.client_id = c.id and a.status = 'done'
                  and a.starts_at > now() - interval '9 months')
     and not exists (select 1 from public.messages m where m.client_id = c.id and m.template = tpl and m.created_at > now() - interval '20 days')
     and case when p_kind = 'vip' then coalesce((private.client_rewards(c.id) ->> 'member')::boolean, false)
              else not exists (select 1 from public.client_preferences cp where cp.client_id = c.id
                                and (jsonb_array_length(coalesce(cp.days, '[]'::jsonb)) > 0 or cp.how_often is not null)) end;
  if p_send then
    foreach k in array coalesce(who, '{}') loop perform private.queue_text(tpl, null, k); end loop;
  end if;
  return jsonb_build_object('count', coalesce(cardinality(who), 0), 'names', coalesce(names, '[]'::jsonb), 'sent', p_send);
end;
$$;

-- Client: the preference deadline line, and their published year to confirm.
create or replace function public.site_year_status(p_code text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code); s jsonb; y public.schedule_year_clients; dl date; vdl date; vip boolean;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  s := coalesce((select value from public.app_settings where key = 'year_planning'), '{}'::jsonb);
  dl := nullif(s ->> 'prefsDeadline', '')::date; vdl := nullif(s ->> 'vipDeadline', '')::date;
  vip := coalesce((private.client_rewards(c.id) ->> 'member')::boolean, false);
  select yc.* into y from public.schedule_year_clients yc join public.schedule_drafts d on d.id = yc.draft_id
   where yc.client_id = c.id and d.status in ('publishing', 'published') and yc.released_at is null and yc.visits > 0
   order by yc.published_at desc limit 1;
  return jsonb_build_object('ok', true,
    'deadline', case when dl >= private.local_date(now()) then
                  case when vip and vdl >= private.local_date(now()) then vdl else dl end end,
    'vip', vip,
    'year', case when y.draft_id is not null then jsonb_build_object(
      'confirmed', y.confirmed_at is not null,
      'visits', (select coalesce(jsonb_agg(jsonb_build_object(
                    'when', to_char(a.starts_at at time zone 'America/Toronto', 'FMDy Mon FMDD "at" FMHH12:MI AM'),
                    'pets', (select string_agg(distinct p.name, ' & ') from public.appointment_items i join public.pets p on p.id = i.pet_id
                              where i.appointment_id = a.id)) order by a.starts_at), '[]'::jsonb)
                   from public.schedule_draft_visits dv join public.appointments a on a.id = dv.appointment_id
                  where dv.draft_id = y.draft_id and dv.client_id = c.id and a.status = 'booked' and a.starts_at > now())) end);
end;
$$;

create or replace function public.site_year_confirm(p_code text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.clients := private.client_by_code(p_code); n int;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  update public.schedule_year_clients yc set confirmed_at = now(), confirmed_by = 'client'
    from public.schedule_drafts d
   where d.id = yc.draft_id and d.status in ('publishing', 'published')
     and yc.client_id = c.id and yc.confirmed_at is null and yc.released_at is null;
  get diagnostics n = row_count;
  if n > 0 then perform private.queue_text('year_confirmed', null, c.id); end if;
  return jsonb_build_object('ok', true, 'confirmed', true);
end;
$$;

revoke all on function public.staff_year_publish_step(uuid), public.staff_year_clients(uuid), public.staff_year_confirm_for(uuid, uuid),
                       public.staff_year_release(uuid, uuid), public.staff_prefs_texts(text, boolean) from public, anon;
grant execute on function public.staff_year_publish_step(uuid), public.staff_year_clients(uuid), public.staff_year_confirm_for(uuid, uuid),
                          public.staff_year_release(uuid, uuid), public.staff_prefs_texts(text, boolean) to authenticated;
revoke all on function public.site_year_status(text), public.site_year_confirm(text) from public;
grant execute on function public.site_year_status(text), public.site_year_confirm(text) to anon, authenticated;
