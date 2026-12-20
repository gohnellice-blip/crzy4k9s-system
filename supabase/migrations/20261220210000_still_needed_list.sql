-- Still needed (Dec 20): one staff list of who still owes us what before go-live.
-- Clients with a booked visit come first (soonest first), then other active clients.
-- Uses the same checks as the client's own "Ready when you are" card (public.site_needs), so the two always agree.
-- Read-only: changes nothing, sends nothing.
create or replace function public.staff_still_needed()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_staff() then raise exception 'not_allowed' using errcode = '42501'; end if;
  return coalesce((
    with active as (
      select c.*,
             (select min(a.starts_at) from public.appointments a
               where a.client_id = c.id and a.status = 'booked' and a.starts_at > now()) as next_visit
        from public.clients c
       where c.status = 'active' and c.merged_into is null and not c.is_test
         and exists (select 1 from public.appointments a where a.client_id = c.id
                      and ((a.status = 'booked' and a.starts_at > now())
                        or (a.status = 'done' and a.starts_at > now() - interval '12 months')))
    ), n as (
      select a.id, a.next_visit, a.auth_user_id, btrim(a.first_name || ' ' || coalesce(a.last_name, '')) as name,
             public.site_needs(a.link_code) as needs
        from active a
    )
    select jsonb_agg(jsonb_build_object(
             'id', n.id, 'name', n.name, 'next_visit', n.next_visit,
             'signed_up', n.auth_user_id is not null,
             'policies_needed', coalesce((n.needs ->> 'policies_needed')::boolean, true),
             'client_missing', coalesce(n.needs -> 'client_missing', '[]'::jsonb),
             'pets', coalesce(n.needs -> 'pets', '[]'::jsonb),
             -- No working sign-in code: the checks couldn't run, so staff look at the page instead.
             'unknown', coalesce((n.needs ->> 'ok')::boolean, false) = false)
           order by n.next_visit nulls last, n.name)
      from n
     where n.auth_user_id is null
        or coalesce((n.needs ->> 'ok')::boolean, false) = false
        or coalesce((n.needs ->> 'policies_needed')::boolean, true)
        or jsonb_array_length(coalesce(n.needs -> 'client_missing', '[]'::jsonb)) > 0
        or jsonb_array_length(coalesce(n.needs -> 'pets', '[]'::jsonb)) > 0
  ), '[]'::jsonb);
end;
$$;
revoke all on function public.staff_still_needed() from public, anon;
grant execute on function public.staff_still_needed() to authenticated;
