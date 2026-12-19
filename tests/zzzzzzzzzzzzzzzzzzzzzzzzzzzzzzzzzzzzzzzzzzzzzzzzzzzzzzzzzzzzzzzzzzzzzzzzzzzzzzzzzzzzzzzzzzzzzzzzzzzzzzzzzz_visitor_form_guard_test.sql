-- Tests: the visitor form step refuses a junk phone number and stops a flood, and still takes normal requests.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
delete from public.requests where created_at > now() - interval '1 hour';
set role anon;
select pg_temp.check('FG a: a call-back request with junk as the phone number is refused',
  public.site_post('{"type": "callback", "name": "TEST Flood", "phone": "<script>alert(1)</script>"}'::jsonb) = '{"ok": false, "error": "phone"}'::jsonb);
select pg_temp.check('FG b: a normal call-back request is taken',
  (public.site_post('{"type": "callback", "name": "TEST Flood", "phone": "(905) 555-0147"}'::jsonb) ->> 'ok')::boolean);
select public.site_post('{"type": "callback", "name": "TEST Flood", "phone": "905-555-0147"}'::jsonb) from generate_series(1, 4);
select pg_temp.check('FG c: the sixth request from one phone number in an hour gets "busy"',
  public.site_post('{"type": "callback", "name": "TEST Flood", "phone": "9055550147"}'::jsonb) = '{"ok": false, "error": "busy"}'::jsonb);
select pg_temp.check('FG d: the hidden-box spam trap still answers ok and saves nothing',
  (public.site_post('{"type": "callback", "name": "bot", "phone": "9055550199", "website": "x"}'::jsonb) ->> 'ok')::boolean);
select public.site_post(jsonb_build_object('type', 'callback', 'name', 'TEST Flood', 'phone', '90555502' || lpad(n::text, 2, '0'))) from generate_series(1, 35) n;
select pg_temp.check('FG e: more than 40 requests in 10 minutes gets "busy"',
  public.site_post('{"type": "callback", "name": "TEST Flood", "phone": "9055550299"}'::jsonb) = '{"ok": false, "error": "busy"}'::jsonb);
reset role;
select pg_temp.check('FG f: exactly 40 were saved, none with the junk phone or from the spam trap',
  (select count(*) = 40 and count(*) filter (where details ->> 'phone' like '%script%' or details ->> 'name' = 'bot') = 0
     from public.requests where created_at > now() - interval '10 minutes'));
delete from public.requests where details ->> 'name' = 'TEST Flood';
