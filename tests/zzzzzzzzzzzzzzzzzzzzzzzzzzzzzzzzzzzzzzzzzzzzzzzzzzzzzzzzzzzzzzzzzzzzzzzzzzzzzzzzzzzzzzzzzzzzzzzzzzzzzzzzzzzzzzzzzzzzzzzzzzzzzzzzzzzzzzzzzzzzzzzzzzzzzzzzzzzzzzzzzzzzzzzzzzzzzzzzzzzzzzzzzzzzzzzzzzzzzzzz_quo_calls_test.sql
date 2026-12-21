-- Tests: missed calls and voicemails from Quo become staff notes (Dec 21). TEST data only.
create or replace function pg_temp.check(label text, ok boolean) returns void language plpgsql as
  $$ begin raise notice '% %', case when ok then 'PASS' else 'FAIL' end, label; end $$;
reset role;
insert into public.clients (id, first_name, last_name, phone, link_code) values
  ('10000000-0000-0000-0000-dec21ca10001', 'TEST Caller', 'Client', '905-555-0381', 'CALLER0001');
select public.calls_incoming('TESTCALL1', '+19055550381', 'missed', '2026-12-21 19:14:00+00');
select pg_temp.check('QC a: a missed call from a client makes one note with their name and the time',
  (select count(*) = 1 from public.staff_notes where body like 'Missed call: TEST Caller Client, +19055550381, Mon Dec 21, 2:14 PM. No voicemail.'));
select public.calls_incoming('TESTCALL1', '+19055550381', 'missed', '2026-12-21 19:14:00+00');
select pg_temp.check('QC b: the same call sent twice is saved once, still one note',
  (select count(*) = 1 from public.calls where quo_call_id = 'TESTCALL1')
  and (select count(*) = 1 from public.staff_notes where body like '%TEST Caller Client%'));
select public.calls_incoming('TESTCALL1', '+19055550381', 'voicemail', '2026-12-21 19:14:30+00', 'Hi, can we move Tuesday?', 'https://example.test/vm', 22);
select pg_temp.check('QC c: its voicemail rewrites the same note with the transcript',
  (select count(*) = 1 from public.staff_notes where body like '%TEST Caller Client%')
  and exists (select 1 from public.staff_notes where body like 'Voicemail: TEST Caller Client, +19055550381, Mon Dec 21, 2:14 PM. "Hi, can we move Tuesday?" Listen in the Quo app.')
  and exists (select 1 from public.calls where quo_call_id = 'TESTCALL1' and has_voicemail and voicemail_seconds = 22));
select public.calls_incoming('TESTCALL2', '+12895550999', 'voicemail', '2026-12-21 20:00:00+00', null, null, null);
select pg_temp.check('QC d: an unknown number with a voicemail (no transcript yet) still makes a note',
  exists (select 1 from public.staff_notes where body = 'Voicemail: +12895550999, Mon Dec 21, 3:00 PM. No transcript yet. Listen in the Quo app.')
  and exists (select 1 from public.calls where quo_call_id = 'TESTCALL2' and client_id is null));
update public.staff_notes set done = true where body like 'Missed call: +12895550111%' or body like 'Voicemail: +12895550999%';
select public.calls_incoming('TESTCALL2', '+12895550999', 'voicemail', '2026-12-21 20:00:00+00', 'Transcript arrived late', null, null);
select pg_temp.check('QC e: after Got it, a later update does not bring back a second voicemail note',
  (select count(*) = 1 from public.staff_notes where body like 'Voicemail: +12895550999%'));
select public.calls_incoming('TESTCALL3', '+12895550111', 'missed', '2026-12-21 21:00:00+00');
update public.staff_notes set done = true where body like 'Missed call: +12895550111%';
select public.calls_incoming('TESTCALL3', '+12895550111', 'voicemail', '2026-12-21 21:00:20+00', 'Late voicemail', null, null);
select pg_temp.check('QC f: a voicemail after the missed-call note was cleared gets its own note',
  exists (select 1 from public.staff_notes where not done and body like 'Voicemail: +12895550111%Late voicemail%'));
select pg_temp.check('QC g: bad input is ignored',
  public.calls_incoming(null, '+12895550111', 'missed') is null and public.calls_incoming('X', '+1', 'answered') is null);
select pg_temp.check('QC h: only the texting helper can record calls; visitors and signed-in users cannot',
  not has_function_privilege('anon', 'public.calls_incoming(text, text, text, timestamptz, text, text, integer)', 'execute')
  and not has_function_privilege('authenticated', 'public.calls_incoming(text, text, text, timestamptz, text, text, integer)', 'execute')
  and not has_table_privilege('anon', 'public.calls', 'select'));
select pg_temp.check('QC i: no text is queued by a call',
  not exists (select 1 from public.messages where status = 'queued' and phone in ('+19055550381', '+12895550999', '+12895550111')));
