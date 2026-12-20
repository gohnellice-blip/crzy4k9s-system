-- Tests for Step 2: the service menu and the price calculator.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
create or replace function pg_temp.svc(n text) returns uuid language sql as
  $$ select id from public.services where name = n $$;
create or replace function pg_temp.q(n text, lvl int, late int) returns numeric language sql as
  $$ select public.quote_price(pg_temp.svc(n), lvl, late) $$;

select pg_temp.check('the menu has 103 services (111: +7 services, +4 take-home; SH-25: +Touch-Up Visit; SH-27: +3 add-ons, +Pay It Forward; Dec 20: +2 matting removal lines, +large spa line, +18 therapy lines, +kit)', (select count(*) from public.services where sort_order >= 100) = 103);
select pg_temp.check('every dog groom price ends in .99',
  not exists (select 1 from public.services where category in ('groom','bath_tidy') and active and sort_order >= 100 and base_price::text not like '%.99'));
select pg_temp.check('small dog, on time, no level = $109.99', pg_temp.q('Haircut Coat, up to 20 lb', 0, 0) = 109.99);
select pg_temp.check('small dog at Level 2 = $159.99', pg_temp.q('Haircut Coat, up to 20 lb', 2, 0) = 159.99);
select pg_temp.check('small dog, Level 2, Catch-up = $183.99', pg_temp.q('Haircut Coat, up to 20 lb', 2, 10) = 183.99);
select pg_temp.check('small dog, Level 2, Reset = $219.99', pg_temp.q('Haircut Coat, up to 20 lb', 2, 40) = 219.99);
select pg_temp.check('up to 20 lb Catch-up = $133.99 (framework example)', pg_temp.q('Haircut Coat, up to 20 lb', 0, 14) = 133.99);
select pg_temp.check('up to 40 lb Catch-up = $194.99 (framework example)', pg_temp.q('Haircut Coat, up to 40 lb', 0, 14) = 194.99);
select pg_temp.check('up to 40 lb Reset = $247.99 (framework example)', pg_temp.q('Haircut Coat, up to 40 lb', 0, 40) = 247.99);
select pg_temp.check('up to 50 lb Catch-up / Reset = $255.99 / $324.99', pg_temp.q('Haircut Coat, up to 50 lb', 0, 20) = 255.99 and pg_temp.q('Haircut Coat, up to 50 lb', 0, 35) = 324.99);
select pg_temp.check('up to 1 week late = no timing step', pg_temp.q('Haircut Coat, up to 20 lb', 0, 7) = 109.99);
select pg_temp.check('day 8 starts Catch-up, day 28 is still Catch-up', pg_temp.q('Haircut Coat, up to 20 lb', 0, 8) = 133.99 and pg_temp.q('Haircut Coat, up to 20 lb', 0, 28) = 133.99);
select pg_temp.check('day 29 is Reset', pg_temp.q('Haircut Coat, up to 20 lb', 0, 29) = 169.99);
select pg_temp.check('levels and timing add, never multiply (Level 2 + Reset, up to 40 lb = $297.99)', pg_temp.q('Haircut Coat, up to 40 lb', 2, 40) = 297.99);
select pg_temp.check('bath and tidy gets levels too ($84.99 + Level 1 = $109.99)', pg_temp.q('Bath and Tidy, up to 20 lb', 1, 0) = 109.99);
select pg_temp.check('specialist price is fixed (no level or timing)', pg_temp.q('Complex Coat Care, Level 3', 3, 40) = 900.00);
select pg_temp.check('nails are fixed ($44 single)', pg_temp.q('Nail Trim, single', 2, 40) = 44.00);
select pg_temp.check('Matting Removal books two groomers', (select groomers_needed from public.services where name = 'Two-Groomer Matting Removal, Full') = 2);
do $$ begin
  perform public.quote_price((select id from public.services where name = 'Haircut Coat, up to 20 lb'), 4, 0);
  raise notice 'FAIL a handling level of 4 is refused';
exception when others then raise notice 'PASS a handling level of 4 is refused';
end $$;
