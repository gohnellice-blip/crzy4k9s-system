-- =====================================================================
-- Security tidy-up (Ellice OK'd Dec 5). Nothing clients see changes.
--  1. New personal link codes come from a secure random source
--     (gen_random_uuid) instead of random(). Same look: 10 characters,
--     no look-alike letters. Existing codes stay as they are.
--  2. Two small helper functions get a fixed search_path (Supabase flagged it).
--  3. The price calculator (quote_price) runs with the caller's own access.
--     Staff (and the system's booking functions) get full prices as before.
--     A signed-in client calling it directly can't read the Catch-up/Reset
--     rules, so it can't be used to work out the percentages.
-- =====================================================================

create or replace function private.new_link_code()
returns text language plpgsql volatile security definer set search_path = '' as $$
declare
  letters constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';  -- 31 letters/digits, no look-alikes
  code text;
  b bytea;
  v integer;
begin
  loop
    code := '';
    while length(code) < 10 loop
      b := uuid_send(gen_random_uuid());          -- 16 secure random bytes
      for i in 0..15 loop
        continue when i in (6, 8);                -- these two hold the uuid version, not randomness
        v := get_byte(b, i);
        continue when v >= 248;                   -- 248 = 31 x 8, so every letter is equally likely
        code := code || substr(letters, 1 + (v % 31), 1);
        exit when length(code) = 10;
      end loop;
    end loop;
    exit when not exists (select 1 from public.clients where link_code = code)
          and not exists (select 1 from public.staff where link_code = code);
  end loop;
  return code;
end;
$$;

alter function private.price_reason_ok(text) set search_path = '';
alter function private.required_policies() set search_path = '';

alter function public.quote_price(uuid, integer, integer) security invoker;
