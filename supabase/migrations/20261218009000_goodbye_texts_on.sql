-- Goodbye texts after "cancel all" (SH-9): Ellice OK'd the wording Dec 17 ("texts ok") and asked for a fee line:
-- we never reach out asking for payment, but it must be paid before booking again.
-- Still sent only by a staff tap (one per cancel all). Safe to run twice.

update public.app_settings set value = value || jsonb_build_object('on', true,
  'fee', 'There''s a {fee} late-cancellation fee on file. We won''t reach out asking for payment, but if you ever want to come back, it will need to be paid before booking again.')
 where key = 'goodbye_texts';

-- The fee line goes in only when this cancel all left a fee on file (never for passed away).
create or replace function private.goodbye_text(p_action uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
declare act public.cancel_all_actions; c public.clients; s jsonb; t text; pets text;
begin
  select * into act from public.cancel_all_actions where id = p_action;
  if act.id is null then return null; end if;
  select * into c from public.clients where id = act.client_id;
  select value into s from public.app_settings where key = 'goodbye_texts';
  t := case when act.reason = 'passed_away' then s ->> 'passed'
            when act.reason = 'taking_a_break' then s ->> 'break' else s ->> 'sorry' end;
  if act.fees_total > 0 and act.reason <> 'passed_away' and s ? 'fee' then
    t := regexp_replace(t, '( - Shauntra and Ellice)', ' ' || replace(s ->> 'fee', '{fee}', private.money_text(act.fees_total)) || '\1');
  end if;
  if act.pet_id is not null then select name into pets from public.pets where id = act.pet_id;
  else select string_agg(name, ' & ' order by name) into pets from public.pets
        where id in (select (x ->> 'id')::uuid from jsonb_array_elements(act.pets_before) x);
  end if;
  return replace(replace(t, '{name}', coalesce(c.first_name, '')), '{pet}', coalesce(pets, 'your pet'));
end;
$$;
revoke all on function private.goodbye_text(uuid) from public, anon, authenticated;
