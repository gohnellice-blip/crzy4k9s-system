-- Family area: at most three people can ever have access at once:
-- two helpers (staff) and one parent. Ellice's rule, Dec 19.
-- Enforced on the table itself, so no screen or function can get round it.
-- Switching someone off frees their place; nothing is deleted.
-- Undo (by hand, only if needed): drop trigger family_members_three on family.members;
-- drop function private.family_members_three().

create or replace function private.family_members_three()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if not new.active then return new; end if;
  if new.role = 'helper' and (select count(*) from family.members m
        where m.active and m.role = 'helper' and m.id <> new.id) >= 2 then
    raise exception 'family_full_helpers' using errcode = '22023', hint = 'Two helpers at most. Switch one off first.';
  end if;
  if new.role = 'parent' and (select count(*) from family.members m
        where m.active and m.role = 'parent' and m.id <> new.id) >= 1 then
    raise exception 'family_full_parent' using errcode = '22023', hint = 'One parent at most. Switch the other off first.';
  end if;
  return new;
end;
$$;
revoke all on function private.family_members_three() from public, anon, authenticated;

drop trigger if exists family_members_three on family.members;
create trigger family_members_three
  before insert or update of active, role on family.members
  for each row execute function private.family_members_three();
