-- Paste-in 112 (Ellice, Dec 14): book single services online; spa upgrade $25; dogs-only is nail grinding only;
-- give the new services from 111 a groomer. Safe to run twice. No appointment or client record is touched.

update public.services set base_price = 25, species = 'any' where category = 'add_on' and name = 'Spa Upgrade';
update public.services set species = 'any' where category = 'add_on' and name = 'Triple Oil Application';

-- 111 added services with nobody assigned. Dogs: Ellice. Cats: Shauntra.
insert into public.service_staff (service_id, staff_id, pet_species)
select s.id, st.id, x.sp
  from public.services s
  join (values ('Ellice', 'dog'), ('Shauntra', 'cat')) as x(who, sp) on s.species in (x.sp, 'any')
  join public.staff st on st.display_name = x.who
 where s.name in ('Eye Cleaning', 'Eye and Ear Care', 'Eye Trim', 'Impawfect Paw Tidy', 'Sanitary Trim', 'Spa Upgrade',
                  'Breath Spray', 'Triple Oil Application')
on conflict do nothing;

update public.services set visit_type = 'alacarte'
 where category = 'add_on' and name in ('Ear Cleaning', 'Eye Cleaning', 'Eye and Ear Care', 'Eye Trim', 'Impawfect Paw Tidy', 'Sanitary Trim');

create or replace function private.single_name(p_want text) returns text language sql immutable set search_path = '' as $$
  select case p_want when 'ears' then 'Ear Cleaning' when 'eyeclean' then 'Eye Cleaning' when 'eyeear' then 'Eye and Ear Care'
                     when 'eyetrim' then 'Eye Trim' when 'paw' then 'Impawfect Paw Tidy' when 'sanitary' then 'Sanitary Trim' end
$$;
create or replace function private.single_want(p_name text) returns text language sql immutable set search_path = '' as $$
  select w from unnest(array['ears', 'eyeclean', 'eyeear', 'eyetrim', 'paw', 'sanitary']) w where private.single_name(w) = p_name
$$;

-- Teach the recommendation the new choices (only these lines change; stops if a line isn't where expected).
do $patch$
declare
  def text := pg_get_functiondef('public.site_recommend(jsonb)'::regprocedure);
  r text[];
begin
  if def like '%private.single_name%' then return; end if;
  foreach r slice 1 in array array[
    [$a$when last_svc.visit_type = 'alacarte' and last_svc.name ilike '%Matting%' then 'spot'$a$,
     $b$when private.single_want(last_svc.name) is not null then private.single_want(last_svc.name)
      when last_svc.visit_type = 'alacarte' and last_svc.name ilike '%Matting%' then 'spot'$b$],
    [$a$'ebb', 'brush', 'spot', 'talk') then$a$,
     $b$'ebb', 'brush', 'spot', 'talk') and private.single_name(want) is null then$b$],
    [$a$'matting' = any (concerns) and want in ('brush', 'spot');$a$,
     $b$'matting' = any (concerns) and (want in ('brush', 'spot') or private.single_name(want) is not null);$b$],
    [$a$elsif want in ('brush', 'spot') then$a$,
     $b$elsif private.single_name(want) is not null then
      select * into svc from public.services where active and online_bookable and visit_type = 'alacarte'
         and name = private.single_name(want);
    elsif want in ('brush', 'spot') then$b$]
  ] loop
    if position(r[1] in def) = 0 then raise exception 'site_recommend has changed; nothing was saved. Tell Claude: %', r[1]; end if;
    def := replace(def, r[1], r[2]);
  end loop;
  execute def;
end
$patch$;
