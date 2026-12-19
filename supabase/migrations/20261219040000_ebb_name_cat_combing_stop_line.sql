-- Ellice, Dec 19 (audit 11 answers: "1. fix, 2. lets go everything but the bath, 3. fix"):
-- 1. The late pickup reminder text ends with "Reply STOP to opt out." like every other text the system starts.
-- 2. One name per service: "Nail Trim Extraordinaire" becomes "Everything but the bath" (the name the menu
--    already uses), so staff screens, Cash out and visit summaries say the same thing as the client menu.
-- 3. Cats: "thorough combing and deshedding", never "brushing". The cat brushing services are renamed.
-- Prices, minutes, staff and rules are unchanged. Past visits keep the name they were booked under.
-- Safe to run twice.

-- 1. Late pickup reminder: add the STOP line (only if it isn't there yet; a Settings edit is kept otherwise).
update public.app_settings
   set value = jsonb_set(value, '{pickup_reminder}', to_jsonb((value ->> 'pickup_reminder') || '. Reply STOP to opt out.'))
 where key = 'text_templates'
   and value ? 'pickup_reminder'
   and value ->> 'pickup_reminder' not ilike '%reply stop%';

-- 2. Everything but the bath
update public.services set name = 'Everything but the bath, dog up to 40 lb'   where name = 'Nail Trim Extraordinaire, dog up to 40 lb';
update public.services set name = 'Everything but the bath, dog over 40 lb'    where name = 'Nail Trim Extraordinaire, dog over 40 lb';
update public.services set name = 'Feline Everything but the bath'             where name = 'Feline Nail Trim Extraordinaire';
update public.services set name = 'Feline Everything but the bath, large cat'  where name = 'Feline Nail Trim Extraordinaire, large cat';

-- 3. Cats: combing and deshedding
update public.services set name = 'Feline Combing and Deshedding'            where name = 'Feline Brushing / Combing';
update public.services set name = 'Feline Combing and Deshedding, moderate'  where name = 'Feline Brushing / Combing, moderate';
update public.services set name = 'Feline Combing and Deshedding, heavy'     where name = 'Feline Brushing / Combing, heavy';

-- The booking recommendation picks Everything but the bath by name: teach it the new names
-- (only these lines change; stops if a line isn't where expected). "Same as last time" still
-- recognises visits booked under the old name.
do $patch$
declare
  def text := pg_get_functiondef('public.site_recommend(jsonb)'::regprocedure);
  r text[];
begin
  if def like '%Feline Everything but the bath%' then return; end if;
  foreach r slice 1 in array array[
    [$a$when last_svc.name ilike '%Extraordinaire%' then 'ebb'$a$,
     $b$when last_svc.name ilike '%Extraordinaire%' or last_svc.name ilike '%Everything but the bath%' then 'ebb'$b$],
    [$a$then 'Feline Nail Trim Extraordinaire, large cat'$a$, $b$then 'Feline Everything but the bath, large cat'$b$],
    [$a$then 'Feline Nail Trim Extraordinaire'$a$,            $b$then 'Feline Everything but the bath'$b$],
    [$a$then 'Nail Trim Extraordinaire, dog over 40 lb'$a$,   $b$then 'Everything but the bath, dog over 40 lb'$b$],
    [$a$else 'Nail Trim Extraordinaire, dog up to 40 lb' end;$a$, $b$else 'Everything but the bath, dog up to 40 lb' end;$b$]
  ] loop
    if position(r[1] in def) = 0 then raise exception 'site_recommend has changed; nothing was saved. Tell Claude: %', r[1]; end if;
    def := replace(def, r[1], r[2]);
  end loop;
  execute def;
end
$patch$;
