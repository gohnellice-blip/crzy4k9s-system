-- Small full service grooms book at 90 minutes, as they were in DaySmart, until there is better timing data (Ellice, Dec 29).
-- New visits only: the length of a booked visit, prices and texts do not change. Runs safely twice, and leaves a later change alone.
update public.services set planned_minutes = 90 where name = 'Haircut Coat, up to 20 lb' and planned_minutes = 66;
