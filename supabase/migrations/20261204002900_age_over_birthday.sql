-- =====================================================================
-- Pet age: when a client gives an approximate age, it wins over any
-- birthday (the birthday is cleared). Same for adding a pet, check-in
-- and later changes.
-- =====================================================================
create or replace function public.site_add_pet(p jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c public.clients := private.client_by_code(p ->> 'code');
  nm text := left(private.site_clean(p ->> 'name'), 60);
  sp text := lower(coalesce(p ->> 'species', ''));
  br text := left(private.site_clean(p ->> 'breed'), 100);
  vet text := left(private.site_clean(p ->> 'vet'), 150);
  rab text := lower(coalesce(p ->> 'rabies', ''));
  w numeric; bd date; yrs numeric; pid uuid;
begin
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'notfound'); end if;
  if not private.client_ready(c) then return jsonb_build_object('ok', false, 'error', 'checkin'); end if;
  if rab = 'no' then return jsonb_build_object('ok', false, 'error', 'rabies'); end if;
  begin w := nullif(p ->> 'weight', '')::numeric; exception when others then w := null; end;
  begin bd := nullif(p ->> 'birthDate', '')::date; exception when others then bd := null; end;
  begin yrs := nullif(p ->> 'ageYears', '')::numeric; exception when others then yrs := null; end;
  if bd is not null and (bd > current_date or bd < current_date - interval '35 years') then bd := null; end if;
  if yrs is not null and (yrs < 0 or yrs >= 35) then yrs := null; end if;
  if yrs is not null then bd := null; end if;   -- approximate age wins over a birthday
  if nm is null or sp not in ('dog', 'cat') or br is null or vet is null or rab not in ('yes', 'vet_note')
     or w is null or w <= 0 or w >= 250 or (bd is null and yrs is null) then
    return jsonb_build_object('ok', false, 'error', 'missing');
  end if;
  if (select count(*) from public.pets where client_id = c.id and status = 'active') >= 12 then
    return jsonb_build_object('ok', false, 'error', 'toomany');
  end if;
  insert into public.pets (client_id, name, species, breed, birth_date, age_note, weight_lbs)
  values (c.id, nm, sp, br, bd,
          case when bd is null then 'About ' || trim(to_char(yrs, 'FM990.9')) || ' years (owner, '
                                    || to_char(now() at time zone 'America/Toronto', 'Mon YYYY') || ')' end,
          round(w, 1))
  returning id into pid;
  insert into public.pet_health (pet_id, vet_clinic, rabies_status)
  values (pid, vet, case rab when 'yes' then 'vaccinated' else 'vet_note' end);
  insert into public.requests (kind, client_id, status, details)
  values ('other', c.id, 'pending', jsonb_build_object(
    'notes', 'Added a new pet online: ' || nm || ' (' || sp || ', ' || br || ', ' || round(w, 1) || ' lb'
             || case when rab = 'vet_note' then ', rabies: vet note to check' else '' end || ')'));
  return jsonb_build_object('ok', true, 'pet', jsonb_build_object(
    'id', pid, 'name', nm, 'species', sp, 'breed', br, 'coat', '', 'weight', round(w, 1),
    'months', private.pet_age_months(pid), 'groomDays', null, 'seen', false));
end;
$$;


-- Check-in / My pets: a new "About N years (owner …)" age clears an old birthday.
create or replace function private.age_over_birthday() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.age_note like 'About % years (owner%' and new.age_note is distinct from old.age_note
     and new.birth_date is not distinct from old.birth_date then
    new.birth_date := null;
  end if;
  return new;
end;
$$;
drop trigger if exists pets_age_over_birthday on public.pets;
create trigger pets_age_over_birthday before update on public.pets
  for each row execute function private.age_over_birthday();
revoke all on function private.age_over_birthday() from public;
