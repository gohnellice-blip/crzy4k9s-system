-- Tests: the staff "Still needed" list (Dec 20).
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
set session_replication_role = replica;
insert into public.clients (id, first_name, phone, status, link_code) values
  ('10000000-0000-0000-0000-0000000051a1', 'Needs One', '905-555-5101', 'active', 'NEEDS51010');
insert into public.pets (id, client_id, name, species, status) values
  ('20000000-0000-0000-0000-0000000051a1', '10000000-0000-0000-0000-0000000051a1', 'Pup', 'dog', 'active');
insert into public.appointments (id, client_id, starts_at, ends_at, status, allow_overlap) values
  ('30000000-0000-0000-0000-0000000051a1', '10000000-0000-0000-0000-0000000051a1', now() + interval '5 days', now() + interval '5 days 1 hour', 'booked', true);
set session_replication_role = origin;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000e';
set role authenticated;
create temp table sn as select public.staff_still_needed() as j;
reset role;
select pg_temp.check('SN1: a booked client who never signed up is listed, not signed up, with the pet''s missing rabies',
  exists (select 1 from sn, jsonb_array_elements(j) e where e ->> 'id' = '10000000-0000-0000-0000-0000000051a1'
           and (e ->> 'signed_up')::boolean = false and e ->> 'next_visit' is not null
           and (e -> 'pets' -> 0 -> 'missing') ? 'rabies'));
select pg_temp.check('SN2: TEST clients are left out', not exists (select 1 from sn, jsonb_array_elements(j) e, public.clients c
  where c.id = (e ->> 'id')::uuid and c.is_test));
create temp table sn_err (msg text); grant all on sn_err to anon;
set role anon;
do $$ begin perform public.staff_still_needed(); insert into sn_err values ('none');
exception when others then insert into sn_err values ('denied'); end $$;
reset role;
select pg_temp.check('SN3: clients and visitors can''t call it', (select msg = 'denied' from sn_err));
