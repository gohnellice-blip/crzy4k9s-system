-- Tests: easier address check (Dec 6): street number + street + town; postal code optional.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
select pg_temp.check('address with town, no postal code is OK', private.valid_address('45 Grist Mill Road, Holland Landing, ON'));
select pg_temp.check('address with postal code is still OK', private.valid_address('11 Anchor Ct, Holland Landing, ON L9N 1G1'));
select pg_temp.check('typed without commas is OK', private.valid_address('12 Main St Holland Landing'));
select pg_temp.check('a street that starts with a number is OK', private.valid_address(E'100 8th Line\nBradford, ON\nL3Z 1A1')
  and private.valid_address('100 8th Line, Bradford, ON') and private.valid_address('25 2nd Concession Rd, Mount Albert, ON'));
select pg_temp.check('a numbered street with no house number is not enough', not private.valid_address('8th Line, Bradford, ON'));
select pg_temp.check('street only (no town) is not enough', not private.valid_address('45 Grist Mill Rd'));
select pg_temp.check('no house number is not enough', not private.valid_address('Grist Mill Rd, East Gwillimbury, ON'));
