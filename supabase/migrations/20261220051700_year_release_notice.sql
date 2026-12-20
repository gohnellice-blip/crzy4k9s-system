-- Release only after the client is told (Ellice, Dec 19 9:23 pm: "no changes should happen without the client being made aware").
--   * New "Final notice" (staff, Not confirmed yet list): texts the client a confirm-by date 3 days out.
--   * "Release these times" works only after that date has passed and they still haven't confirmed,
--     and now sends a release text (no fee, invite to rebook). Confirming in between stops the release.
-- Wording: revised Dec 20 to say what happens and why (her note on an earlier draft); awaiting her OK before this merges.
-- To undo: drop the two columns, the 2 wordings, staff_year_notice; re-run staff_year_release and staff_year_clients
-- from 20261220034700_year_publish_confirm.sql.

alter table public.schedule_year_clients add column if not exists notice_at timestamptz;
alter table public.schedule_year_clients add column if not exists release_after date;

update public.app_settings set value = value || jsonb_build_object(
  'year_final_notice', 'Hi {first}, we booked {pets}''s visits for March to February and haven''t heard back yet. We hold these times just for {pets}, so please tap Confirm (or move any that don''t work) by {message}If we don''t hear from you by then, we''ll cancel the visits, with no fee, so other pets can have the spots: {link} - Crzy4k9s & Cats 2',
  'year_released', 'Hi {first}, we didn''t hear back about {pets}''s visits for March to February, so we''ve cancelled them, with no fee, and offered the times to other pets. We''d still love to see {pets}: you can book anytime at {link}, or reply to this text and we''ll get back to you as soon as we can. - Crzy4k9s & Cats 2')
 where key = 'text_templates';

create or replace function public.staff_year_notice(p_draft uuid, p_client uuid)
returns date language plpgsql security definer set search_path = '' as $$
declare d date := private.local_date(now()) + 3;
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  update public.schedule_year_clients set notice_at = now(), release_after = d
   where draft_id = p_draft and client_id = p_client and confirmed_at is null and released_at is null and notice_at is null;
  if not found then raise exception 'Nothing to send (already confirmed, released, or the notice went out).'; end if;
  perform private.queue_text('year_final_notice', null, p_client, now(), trim(to_char(d, 'FMDay, FMMonth FMDD')) || '.');
  return d;
end;
$$;
revoke all on function public.staff_year_notice(uuid, uuid) from public, anon;
grant execute on function public.staff_year_notice(uuid, uuid) to authenticated;

-- Same as 20261220034700 + the notice must have gone out and its date passed; sends the release text.
create or replace function public.staff_year_release(p_draft uuid, p_client uuid)
returns integer language plpgsql security definer set search_path = '' as $$
declare n int; y public.schedule_year_clients;
begin
  if not private.is_staff() or private.is_reviewer() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;
  select * into y from public.schedule_year_clients where draft_id = p_draft and client_id = p_client;
  if y.client_id is null or y.confirmed_at is not null or y.released_at is not null then
    raise exception 'Nothing to release (already confirmed or released).';
  end if;
  if y.notice_at is null then raise exception 'Send the final notice first: clients are always told before their times are released.'; end if;
  if y.release_after >= private.local_date(now()) then
    raise exception 'They have until % to confirm. Release is possible after that.', to_char(y.release_after, 'FMDay, FMMonth FMDD');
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
  perform private.queue_text('year_released', null, p_client);   -- one text for the whole release, not one per visit
  return n;
end;
$$;

create or replace function public.staff_year_clients(p_draft uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when not private.is_staff() then null else coalesce(jsonb_agg(jsonb_build_object(
    'client', y.client_id, 'name', trim(c.first_name || ' ' || coalesce(c.last_name, '')), 'phone', c.phone,
    'visits', y.visits, 'published', y.published_at, 'reminded', y.reminded_at, 'confirmed', y.confirmed_at,
    'confirmedBy', y.confirmed_by, 'released', y.released_at, 'notice', y.notice_at, 'releaseAfter', y.release_after,
    'canRelease', y.notice_at is not null and y.release_after < private.local_date(now()),
    'days', floor(extract(epoch from (now() - y.published_at)) / 86400)::int)
    order by (y.confirmed_at is null and y.released_at is null) desc, y.published_at, c.first_name), '[]'::jsonb) end
    from public.schedule_year_clients y join public.clients c on c.id = y.client_id
   where y.draft_id = p_draft
$$;
