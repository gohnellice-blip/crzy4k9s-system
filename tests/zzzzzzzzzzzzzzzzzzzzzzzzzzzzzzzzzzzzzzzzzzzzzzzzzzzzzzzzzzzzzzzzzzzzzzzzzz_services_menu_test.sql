do $$
declare l jsonb := public.site_price_list();
  function_ok boolean;
begin
  if exists (select 1 from jsonb_array_elements(l) x where x->>'name' = 'Nail Grinding' and (x->>'price')::numeric = 15 and (x->>'addOn')::boolean and x->>'species' = 'dog')
    then raise notice 'PASS nail grinding is a $15 dog add-on'; else raise notice 'FAIL nail grinding'; end if;
  if exists (select 1 from jsonb_array_elements(l) x where x->>'name' = 'Mini Balm (take home)' and x->>'category' = 'retail')
    then raise notice 'PASS take-home items are on the price list'; else raise notice 'FAIL take-home'; end if;
  if (select count(*) from jsonb_array_elements(l) x where (x->>'addOn')::boolean) = 8
    then raise notice 'PASS exactly eight add-ons (SH-27: +3; Dec 20: +large spa)'; else raise notice 'FAIL add-on count'; end if;
  if (select (x->>'price')::numeric from jsonb_array_elements(l) x where x->>'name' = 'Eye Trim') = 44
    then raise notice 'PASS eye trim 44'; else raise notice 'FAIL eye trim'; end if;
end $$;
