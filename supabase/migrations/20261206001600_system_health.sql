-- Paste-in 81 (Dec 6, 2026): a red "Needs attention" box at the top of the staff screen when something is wrong,
-- so a problem never sits unnoticed (Ellice). Checked every minute while the staff screen is open.
--  * Texting is paused (no texts or reminders going out).
--  * Texts that failed to send in the last 2 days.
--  * Texts stuck waiting more than 20 minutes (the sender or its 5-minute timer is down).
--  * The 5-minute texting timer hasn't run in 20 minutes, or its last run failed.
--  * Client texts unread for more than a day.
--  * Client requests (bookings, cancels, call-backs) waiting more than a day.
create or replace function public.staff_system_health() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare out jsonb := '[]'::jsonb; n int; last_run timestamptz; last_status text;
begin
  if not private.is_staff() then raise exception 'Only staff can do that.' using errcode = '42501'; end if;

  if not coalesce((private.texting() ->> 'enabled')::boolean, false) then
    out := out || jsonb_build_object('text', 'Texting is paused: no texts or reminders are going out. Turn it back on in Texts.', 'go', 'texts');
  end if;

  select count(*) into n from public.messages
   where direction = 'outgoing' and status = 'failed' and coalesce(sent_at, send_after, created_at) > now() - interval '2 days';
  if n > 0 then
    out := out || jsonb_build_object('text', n || case when n = 1 then ' text' else ' texts' end
                   || ' didn''t send in the last 2 days. Open Texts to see why, then tap "Try again".', 'go', 'texts');
  end if;

  select count(*) into n from public.messages
   where direction = 'outgoing' and status in ('queued', 'sending') and send_after < now() - interval '20 minutes';
  if n > 0 then
    out := out || jsonb_build_object('text', n || case when n = 1 then ' text is' else ' texts are' end
                   || ' stuck waiting to send for over 20 minutes. Texting may be down: tell Claude, and phone any client who needs to hear from us today.', 'go', 'texts');
  end if;

  begin
    execute $q$select max(d.end_time), (array_agg(d.status order by d.end_time desc))[1]
                 from cron.job_run_details d join cron.job j on j.jobid = d.jobid
                where j.jobname = 'texts-every-5-min' and d.start_time > now() - interval '1 day'$q$
      into last_run, last_status;
    if last_run is null or last_run < now() - interval '20 minutes' then
      out := out || jsonb_build_object('text', 'The automatic texting timer hasn''t run in over 20 minutes, so reminders may not go out. Tell Claude.', 'go', null);
    elsif last_status = 'failed' then
      out := out || jsonb_build_object('text', 'The automatic texting timer''s last run failed. If this stays, tell Claude.', 'go', null);
    end if;
  exception when others then null;   -- no timer information here (e.g. the test database)
  end;

  select count(*) into n from public.messages
   where direction = 'incoming' and read_at is null and created_at < now() - interval '1 day';
  if n > 0 then
    out := out || jsonb_build_object('text', n || case when n = 1 then ' client text has' else ' client texts have' end
                   || ' been waiting more than a day for you to read it.', 'go', 'texts');
  end if;

  select count(*) into n from public.requests where status = 'pending' and created_at < now() - interval '1 day';
  if n > 0 then
    out := out || jsonb_build_object('text', n || case when n = 1 then ' client request has' else ' client requests have' end
                   || ' been waiting more than a day.', 'go', 'requests');
  end if;
  return out;
end;
$$;
revoke all on function public.staff_system_health() from public, anon;
grant execute on function public.staff_system_health() to authenticated;
