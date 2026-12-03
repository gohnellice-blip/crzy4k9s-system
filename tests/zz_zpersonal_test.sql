-- Tests: personal time blocks booking and shows on the WORK page.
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

select pg_temp.check('Shauntra''s WORK page shows her personal time with the reason',
  (select exists (select 1 from jsonb_array_elements(private.site_work('00000000-0000-0000-0000-00000000000a') -> 'days' -> to_char((select d from dd), 'YYYY-MM-DD') -> 'schedule') e
                   where (e ->> 'personal')::boolean and e ->> 'service' = 'Dr Liu')));
select pg_temp.check('Ellice''s WORK page shows Shauntra''s personal time in who''s working',
  (select exists (select 1 from jsonb_array_elements(private.site_work('00000000-0000-0000-0000-00000000000e') -> 'days' -> to_char((select d from dd), 'YYYY-MM-DD') -> 'snapshot') s,
                         jsonb_array_elements(s -> 'personal') p
                   where s ->> 'who' = 'Shauntra' and p ->> 'pet' = 'Dr Liu')));
delete from public.time_off;
