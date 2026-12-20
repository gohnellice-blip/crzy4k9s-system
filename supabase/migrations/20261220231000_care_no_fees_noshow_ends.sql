-- Care Within Reach: no fees, ever; a no-show ends the place (Ellice, Dec 20: "confirming no penalizing or fees for
-- care program clients they just lose access to program. Late cancels get bumped back maybe? No shows get booted.").
--   * No fees: already done in 20261220230517_care_no_fees (fee_decision, text_fill, late pickup) and
--     20261220091000 (late arrivals); not repeated here.
--   * A late cancel or move (under 48 hours), an unconfirmed visit released, or a late arrival we couldn't fit:
--     bottom of the waiting list (monthly pets: one more would end the place); a second one ends the place.
--   * A no-show ends the place right away, with its own text. The visits booked ahead are held 2 days (Forgive can
--     still save them), as for any place that ends on misses.
--   * Form v6 says so (her OK needed on the lines before merging).
-- Safe to run twice.

-- Counting a miss. p_ends: a no-show, which ends the place right away.
drop function if exists private.care_apply_miss(uuid, text, uuid);
create or replace function private.care_apply_miss(p_member uuid, p_opening text, p_appt uuid, p_ends boolean default false)
returns void language plpgsql security definer set search_path = '' as $$
declare m public.care_members; lim int := coalesce((private.care_settings() ->> 'miss_limit')::int, 2); pet_name text; dates text; said text;
begin
  select * into m from public.care_members where id = p_member for update;
  if m.id is null or m.status in ('ended', 'declined') then return; end if;
  select name into pet_name from public.pets where id = m.pet_id;
  if p_ends or m.misses + 1 >= lim then
    update public.care_members set misses = misses + 1, status = 'ended',
           ended_reason = case when p_ends then 'Missed visit (no-show)' else 'Missed ' || (m.misses + 1) || ' visits' end,
           ended_at = now(), updated_at = now() where id = m.id;
    select string_agg(trim(to_char(a.starts_at at time zone 'America/Toronto', 'Mon FMDD')), ', ' order by a.starts_at) into dates
      from public.care_visits v join public.appointments a on a.id = v.appointment_id
     where v.member_id = m.id and v.kind = 'maintenance' and a.status = 'booked' and a.starts_at > now();
    said := p_opening || case when p_ends then ' Because there was no notice, ' || pet_name || '''s place in the Care Within Reach program has ended'
                              else ' This counts as a second missed visit, so ' || pet_name || '''s place in the program has ended' end
            || case when dates is not null then ', and these visits are cancelled: ' || dates || '.' else '.' end;
  else
    update public.care_members set misses = misses + 1, listed_before_miss = coalesce(listed_before_miss, listed_at),
           listed_at = case when status = 'ongoing' then listed_at else now() end, updated_at = now() where id = m.id;
    said := p_opening || ' This counts as a missed visit, so '
            || case when m.status = 'ongoing' then 'one more missed visit would end ' || pet_name || '''s place in the program.'
                    else pet_name || ' moves to the bottom of the Care Within Reach list.' end;
  end if;
  perform private.queue_text('care_missed', p_appt, m.client_id, now(), said);
end;
$$;
revoke all on function private.care_apply_miss(uuid, text, uuid, boolean) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION private.care_on_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v public.care_visits; m public.care_members; said text;
begin
  select * into v from public.care_visits where appointment_id = new.appointment_id;
  if v.appointment_id is null then return new; end if;
  select * into m from public.care_members where id = v.member_id for update;
  if new.kind = 'restored' then
    if v.miss_counted and v.released_at is null then
      update public.care_visits set miss_counted = false where appointment_id = v.appointment_id;
      update public.care_members set misses = greatest(misses - 1, 0), updated_at = now(),
             status = case when status = 'ended' and ended_reason like 'Missed %' then 'waiting' else status end,
             ended_reason = case when status = 'ended' and ended_reason like 'Missed %' then null else ended_reason end,
             ended_at = case when status = 'ended' and ended_reason like 'Missed %' then null else ended_at end
       where id = m.id;
    end if;
    return new;
  end if;
  if new.salon_asked or new.source = 'daysmart' then return new; end if;
  if coalesce(current_setting('care.no_miss', true), '') = 'on' then return new; end if;
  if (new.kind = 'no_show' or (new.kind in ('cancelled', 'moved') and coalesce(new.notice_hours, 999) < 48)) and not v.miss_counted then
    update public.care_visits set miss_counted = true where appointment_id = v.appointment_id;
    select p.name into said from public.pets p where p.id = m.pet_id;
    perform private.care_apply_miss(m.id,
      case when new.kind = 'no_show' then 'We missed ' || said || ' today.'
           else said || '''s Care Within Reach visit on ' || trim(to_char(coalesce(new.old_starts_at, (select a.starts_at from public.appointments a where a.id = new.appointment_id)) at time zone 'America/Toronto', 'FMDay, Mon FMDD'))
                || ' was ' || case when new.kind = 'moved' then 'moved' else 'cancelled' end || ' with less than 48 hours'' notice.' end,
      v.appointment_id, new.kind = 'no_show');
  end if;
  if new.kind = 'cancelled' and coalesce(new.notice_hours, 999) < 48 then
    begin
      perform private.care_offer_next(new.appointment_id);
    exception when others then null;   -- an offer hiccup must never stop a cancellation
    end;
  end if;
  return new;
end;
$function$;

revoke all on function private.care_on_change() from public, anon, authenticated;

-- Form v6 (wording awaiting her OK).
update public.app_settings
   set value = jsonb_set(value, '{points}', (
         select jsonb_agg(case when p ->> 0 = 'Missed visits'
                    then jsonb_build_array(p ->> 0, replace(p ->> 1,
                         'A missed visit, or a cancellation with less than 48 hours'' notice, moves you to the bottom of the waiting list and your spot is offered to the next pet. If it happens a second time, your pet''s place in the program ends.',
                         'A cancellation or change with less than 48 hours'' notice moves you to the bottom of the waiting list, and your spot is offered to the next pet. If it happens a second time, your pet''s place in the program ends. Not coming to a visit without telling us ends your pet''s place in the program. There are no cancellation or late fees in this program.'))
                  else p end order by o)
           from jsonb_array_elements(value -> 'points') with ordinality t(p, o)))
 where key = 'care_form';
update public.app_settings set value = jsonb_set(value, '{version}', to_jsonb('Care Within Reach form v6 - 2026-12-20'::text))
 where key = 'care_form' and value ->> 'version' = 'Care Within Reach form v5 - 2026-12-20';
