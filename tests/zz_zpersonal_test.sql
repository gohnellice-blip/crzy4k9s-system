-- Tests: personal time blocks booking.
\set ON_ERROR_STOP on
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;

create temp table dd as select ((now() at time zone 'America/Toronto')::date + 10) as d;
-- make sure it's a weekday both work
update dd set d = d + case extract(dow from d) when 0 then 1 when 6 then 2 else 0 end;

insert into public.time_off (staff_id, starts_at, ends_at, reason)
select '00000000-0000-0000-0000-00000000000a',
       ((select d from dd) + time '13:00') at time zone 'America/Toronto',
       ((select d from dd) + time '14:00') at time zone 'America/Toronto', 'Dr Liu';

do $$ begin
  perform private.check_slot('00000000-0000-0000-0000-00000000000a',
    ((select d from dd) + time '13:30') at time zone 'America/Toronto',
    ((select d from dd) + time '14:30') at time zone 'America/Toronto', 'groom', true);
  raise notice 'FAIL booking skips personal time';
exception when others then
  raise notice '% booking skips personal time', case when sqlerrm like '%personal time%' then 'PASS' else 'FAIL (' || sqlerrm || ')' end;
end $$;

delete from public.time_off;
