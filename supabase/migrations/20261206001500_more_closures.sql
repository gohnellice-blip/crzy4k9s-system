-- Paste-in 80 (Dec 6, 2026), Ellice: more days closed (both groomers, 9 am - 7 pm).
--  * Easter weekend + Shauntra's big birthday: Fri Mar 26 (Good Friday, already closed) through Mon Mar 29, 2027.
--  * Civic Holiday: Mon Aug 2, 2027.
--  * Christmas to New Year: Fri Dec 24, 2027 through Sat Jan 1, 2028.
-- Nothing is booked on these days (checked Dec 6). Safe to run twice.
insert into public.time_off (staff_id, starts_at, ends_at, reason)
select s.id, (h.d + time '09:00') at time zone 'America/Toronto', (h.d + time '19:00') at time zone 'America/Toronto', h.why
  from public.staff s
 cross join (values
  ('2027-03-27'::date, 'Holiday: Shauntra''s birthday weekend'),
  ('2027-03-28'::date, 'Holiday: Shauntra''s birthday weekend'),
  ('2027-03-29'::date, 'Holiday: Easter Monday + Shauntra''s birthday'),
  ('2027-08-02'::date, 'Holiday: Civic Holiday'),
  ('2027-12-24'::date, 'Holiday: Christmas to New Year'),
  ('2027-12-25'::date, 'Holiday: Christmas to New Year'),
  ('2027-12-26'::date, 'Holiday: Christmas to New Year'),
  ('2027-12-27'::date, 'Holiday: Christmas to New Year'),
  ('2027-12-28'::date, 'Holiday: Christmas to New Year'),
  ('2027-12-29'::date, 'Holiday: Christmas to New Year'),
  ('2027-12-30'::date, 'Holiday: Christmas to New Year'),
  ('2027-12-31'::date, 'Holiday: Christmas to New Year'),
  ('2028-01-01'::date, 'Holiday: Christmas to New Year')) h(d, why)
 where s.active and s.display_name in ('Ellice', 'Shauntra')
   and not exists (select 1 from public.time_off t where t.staff_id = s.id and t.reason = h.why
                     and (t.starts_at at time zone 'America/Toronto')::date = h.d);
