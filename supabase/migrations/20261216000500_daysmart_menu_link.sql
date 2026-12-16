-- Link DaySmart visit lines to the new service menu.
--
-- Why: visits copied from DaySmart only carry the old DaySmart service name (no menu link).
-- Because of that, every pet we already groom counted as "first groom with us" (last spot of
-- the day online) and "Same as last time" never showed.
--
-- What this does: points each DaySmart visit line at the matching menu item, using the
-- name-to-menu list Ellice confirmed. The DaySmart name stays on the line, so visit history
-- reads exactly as before.
--
-- What this never does: change a price, fee, kept price, booked amount or service length.
--   * The two price triggers on visit lines are switched off while lines are linked.
--   * Linked lines on visits not yet done are marked "kept", so moving one of those visits
--     keeps the price it was booked at (as today).
--   * Plain "Nail Trim" and "Frequent ..." lines keep counting exactly as they did for the
--     monthly nail price.
--   * Every pet's timing (Catch-up / Reset), monthly price and every visit amount is checked
--     before and after. If anything would differ, the whole change cancels itself.
--
-- Only lines that are still unlinked are touched; nothing already linked changes.
-- The same function can be run again after a later DaySmart import.

-- 1. Monthly-program detection keeps today's answer for DaySmart names that were never
--    monthly programs, even once they point at a menu item.
create or replace function private.visit_family(p_service uuid, p_description text)
returns text language sql stable security definer set search_path = '' as $$
  select case
    when p_description ~* '^\s*(feline\s+)?nail\s+trim\s*$'
      or p_description ~* '^\s*(pre-paid\s+)?frequent\s+(flyer|program)\s*$' then null
    else coalesce((select s.program_family from public.services s where s.id = p_service),
      case when p_service is not null then null
           when p_description ~* '^\s*(feline\s+)?nail\s+trim\s+program\s*$' then 'nails'
           when p_description ~* '^\s*nail\s+trim\s*&\s*then\s+some\s*$' then 'then_some'
           when p_description ~* '^\s*(feline\s+)?nail\s+trim\s+extraordinaire\s*$' then 'ebb' end)
  end
$$;

-- 2. The DaySmart name list. rule = which menu family; size = DaySmart size word
--    (S up to 20 lb, M up to 30, ML up to 40, L up to 50, XL over 50; ? = work it out per pet).
create table if not exists private.daysmart_service_map (
  daysmart_name text primary key,
  rule text not null,
  size text not null default '-'
);
revoke all on private.daysmart_service_map from public;

insert into private.daysmart_service_map (daysmart_name, rule, size) values
  ('X-small Full Service Grooming', 'full', 'S'),
  ('Small Full Service Grooming', 'full', 'S'),
  ('Small/Medium Full Service Grooming', 'full', 'M'),
  ('Medium Full Service Grooming', 'full', 'M'),
  ('Medium  Full Service Grooming', 'full', 'M'),
  ('Medium - Large Full Service Grooming', 'full', 'ML'),
  ('Large Full Service Grooming', 'full', 'L'),
  ('X-Large Full Service Grooming', 'full', 'XL'),
  ('X-Large Full Service', 'full', 'XL'),
  ('Full Service Grooming', 'full', '?'),
  ('Full Service', 'full', '?'),
  ('Full Service Hand Stripping', 'full', '$'),
  ('Partial Hand Stripping', 'full', '$'),
  ('Small Shedding Full Service', 'shedding', 'S'),
  ('Medium  Shedding Full Service', 'shedding', 'M'),
  ('Large Shedding Full Service', 'shedding', 'L'),
  ('Large Full Service Shedding', 'shedding', 'L'),
  ('Small Dog Short Haired Bath', 'short', 'S'),
  ('Medium Dog Short Haired Bath', 'short', 'M'),
  ('Medium - Large Dog Short Haired Bath', 'short', 'ML'),
  ('Large Dog Short Haired Bath', 'short', 'L'),
  ('Small Bath', 'short', 'S'),
  ('Medium Bath', 'short', 'M'),
  ('Medium Dog Bath', 'short', 'M'),
  ('PRE-PAID Medium Bath', 'short', 'M'),
  ('Medium Dog Bath / Short Hair Full Service', 'short', 'M'),
  ('Large Dog Bath', 'short', 'L'),
  ('Bath', 'short', '?'),
  ('Small Full Service Tidy', 'bath_tidy', 'S'),
  ('Small Bath And Tidy', 'bath_tidy', 'S'),
  ('Full Do - Small Bath And Tidy', 'bath_tidy', 'S'),
  ('Medium Bath And Tidy', 'bath_tidy', 'M'),
  ('Medium Bath And tidy', 'bath_tidy', 'M'),
  ('Bath & Tidy', 'bath_tidy', '?'),
  ('Bath & Tidy - FULL', 'bath_tidy', '?'),
  ('Full Service Bath & Tidy', 'bath_tidy', '?'),
  ('Long Haired Feline Full Service', 'cat_long', '-'),
  ('Short Haired Feline Full Service', 'cat_short', '-'),
  ('Hairless Feline Full Service', 'cat_hairless', '-'),
  ('Nail Trim  Program', 'nails_plan', '-'),
  ('Nail Trim Program', 'nails_plan', '-'),
  ('Feline Nail Trim Program', 'nails_plan', '-'),
  ('Frequent Flyer', 'nails_plan', '-'),
  ('PRE-PAID Frequent Flyer', 'nails_plan', '-'),
  ('Frequent Program', 'nails_plan', '-'),
  ('Nail Trim', 'nails_single', '-'),
  ('Feline Nail Trim', 'nails_single', '-'),
  ('Nail Trim Extraordinaire', 'nte', '-'),
  ('Feline Nail Trim Extraordinaire', 'nte', '-'),
  ('Nail Trim & Then Some', 'then_some', '-'),
  ('FREE Puppy Program Up To 5 Months', 'program_5', '-'),
  ('Puppy Program Up To 8 Months Of Age', 'program_8', '-'),
  ('Puppy Program', 'program_8', '-')
on conflict (daysmart_name) do update set rule = excluded.rule, size = excluded.size;

-- 3. The linking itself, with the before/after safety check. Returns how many lines it linked.
create or replace function private.link_daysmart_lines()
returns integer language plpgsql security definer set search_path = '' as $$
declare n integer; bad integer; before_amounts text; after_amounts text;
begin
  -- Which menu item each unlinked DaySmart line should point at.
  create temp table ds_link on commit drop as
  with lines as (
    select i.id, i.pet_id, a.starts_at, a.status, p.species, p.weight_lbs, m.rule, m.size,
           coalesce(i.final_price, i.quoted_price) price
      from public.appointment_items i
      join public.appointments a on a.id = i.appointment_id
      join public.pets p on p.id = i.pet_id
      join private.daysmart_service_map m on m.daysmart_name = i.description
     where a.source = 'daysmart' and i.service_id is null and i.perk is null
  ),
  own_size as (   -- the pet's most recent DaySmart visit that names a size
    select distinct on (l.pet_id) l.pet_id, l.size from lines l
     where l.size in ('S', 'M', 'ML', 'L', 'XL') order by l.pet_id, l.starts_at desc
  ),
  strip_size as ( -- hand stripping: the DaySmart size whose usual price is closest to what was paid
    select l.pet_id, case when avg(l.price) < 116 then 'S' when avg(l.price) < 144 then 'M'
                          when avg(l.price) < 183 then 'ML' when avg(l.price) < 241 then 'L' else 'XL' end size
      from lines l where l.size = '$' and l.price > 0 group by l.pet_id
  ),
  sized as (
    select l.*,
      case when l.size in ('S', 'M', 'ML', 'L', 'XL') then l.size
           when l.size in ('?', '$') and l.weight_lbs is not null then
             case when l.weight_lbs <= 20 then 'S' when l.weight_lbs <= 30 then 'M' when l.weight_lbs <= 40 then 'ML'
                  when l.weight_lbs <= 50 then 'L' else 'XL' end
           when l.size in ('?', '$') then coalesce(o.size, case when l.size = '$' then ss.size end)
      end eff_size
      from lines l left join own_size o on o.pet_id = l.pet_id left join strip_size ss on ss.pet_id = l.pet_id
  )
  select x.id, (
    select s.id from public.services s
     where s.active and case
       when x.rule in ('full', 'short', 'shedding', 'bath_tidy') then
         x.species = 'dog' and x.eff_size is not null and s.species = 'dog'
         and s.category = case when x.rule = 'bath_tidy' then 'bath_tidy' else 'groom' end
         and s.coat_type = case when x.rule = 'bath_tidy' then 'full' else x.rule end
         and s.max_lbs is not distinct from case x.eff_size when 'S' then 20 when 'M' then 30 when 'ML' then 40 when 'L' then 50 end
       when x.rule = 'cat_long' then x.species = 'cat' and s.name = 'Long Haired Feline Full Service'
       when x.rule = 'cat_short' then x.species = 'cat' and s.name = 'Short Haired Feline Full Service'
       when x.rule = 'cat_hairless' then x.species = 'cat' and s.name = 'Hairless Feline Full Service'
       when x.rule = 'nails_plan' then x.species in ('dog', 'cat') and s.name = 'Nail Trim, 4-week plan'
       when x.rule = 'nails_single' then x.species in ('dog', 'cat') and s.name = 'Nail Trim, single'
       when x.rule = 'then_some' then x.species in ('dog', 'cat') and s.name = 'Nail Trim and Then Some (nails, eyes, ears)'
       when x.rule = 'nte' then (x.species = 'cat' and s.name = 'Feline Nail Trim Extraordinaire')
         or (x.species = 'dog' and s.name = case when x.weight_lbs > 40 then 'Nail Trim Extraordinaire, dog over 40 lb'
                                                 else 'Nail Trim Extraordinaire, dog up to 40 lb' end)
       when x.rule = 'program_5' then x.species in ('dog', 'cat') and s.name = 'Puppies & Kittens 2, up to 5 months'
       when x.rule = 'program_8' then x.species in ('dog', 'cat') and s.name = 'Puppies & Kittens 2, up to 8 months'
       else false end
     limit 1) service_id, x.status
    from sized x;
  delete from ds_link where service_id is null;

  -- Before: every pet's timing, monthly prices, and every visit amount.
  create temp table ds_before on commit drop as
  select p.id pet_id,
         private.days_late_for(p.id, current_date) l0, private.days_late_for(p.id, current_date + 28) l28,
         private.staff_days_late(p.id, current_date) s0, private.days_late_any(p.id, current_date) a0,
         private.last_visit_before(p.id, current_date) v0, private.last_visit_before(p.id, current_date, true) v1,
         (select jsonb_object_agg(s.id, private.program_pick(p.id, s.id, current_date))
            from public.services s where s.active and s.program_family is not null) picks
    from public.pets p where p.id in (select i.pet_id from public.appointment_items i join ds_link d on d.id = i.id);
  select md5(string_agg(concat_ws('|', i.id, i.quoted_price, i.final_price, i.price_pending), ',' order by i.id))
    into before_amounts from public.appointment_items i;
  before_amounts := before_amounts || (select md5(string_agg(concat_ws('|', a.id, a.agreed_total), ',' order by a.id)) from public.appointments a);

  -- Link, with the price triggers off so no amount is recalculated.
  alter table public.appointment_items disable trigger appointment_items_kept_price;
  alter table public.appointment_items disable trigger appointment_items_program_price;
  update public.appointment_items i
     set service_id = d.service_id,
         price_rule = case when d.status in ('booked', 'requested') and i.final_price is null and i.price_rule is null
                           then 'kept' else i.price_rule end
    from ds_link d where d.id = i.id and i.service_id is null;
  get diagnostics n = row_count;
  alter table public.appointment_items enable trigger appointment_items_kept_price;
  alter table public.appointment_items enable trigger appointment_items_program_price;

  -- After: the same numbers must come out.
  select md5(string_agg(concat_ws('|', i.id, i.quoted_price, i.final_price, i.price_pending), ',' order by i.id))
    into after_amounts from public.appointment_items i;
  after_amounts := after_amounts || (select md5(string_agg(concat_ws('|', a.id, a.agreed_total), ',' order by a.id)) from public.appointments a);
  if after_amounts is distinct from before_amounts then
    raise exception 'DaySmart link stopped: a visit amount would change. Nothing was changed.';
  end if;
  select count(*) into bad from ds_before b
   where b.l0 is distinct from private.days_late_for(b.pet_id, current_date)
      or b.l28 is distinct from private.days_late_for(b.pet_id, current_date + 28)
      or b.s0 is distinct from private.staff_days_late(b.pet_id, current_date)
      or b.a0 is distinct from private.days_late_any(b.pet_id, current_date)
      or b.v0 is distinct from private.last_visit_before(b.pet_id, current_date)
      or b.v1 is distinct from private.last_visit_before(b.pet_id, current_date, true)
      or b.picks is distinct from (select jsonb_object_agg(s.id, private.program_pick(b.pet_id, s.id, current_date))
                                     from public.services s where s.active and s.program_family is not null);
  if bad > 0 then
    raise exception 'DaySmart link stopped: timing or monthly price would change for % pet(s). Nothing was changed.', bad;
  end if;

  drop table ds_link;
  drop table ds_before;
  return n;
end;
$$;
revoke all on function private.link_daysmart_lines() from public;

-- 4. Run it now.
do $$ begin raise notice 'DaySmart lines linked to the menu: %', private.link_daysmart_lines(); end $$;
