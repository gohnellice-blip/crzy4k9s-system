-- Streets that start with a number ("100 8th Line", "25 2nd Concession") are real addresses too.
-- The check wanted letters right after the house number, so these were refused. Everything else is unchanged.
create or replace function private.valid_address(a text)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(btrim(a), '') ~* '(^|[ ,#-])[0-9]+[a-z]?[ ,]+([a-z]{2,}|[0-9]+(st|nd|rd|th)[ ,]+[a-z]{2,})'  -- street number + street
     and (coalesce(a, '') ~ ',\s*[A-Za-z]{3,}'                                                  -- a town after a comma
          or array_length(array_remove(regexp_split_to_array(btrim(a), '[ ,]+'), ''), 1) >= 5)  -- or enough words for one
     and length(btrim(a)) >= 12
$$;
revoke all on function private.valid_address(text) from public;
