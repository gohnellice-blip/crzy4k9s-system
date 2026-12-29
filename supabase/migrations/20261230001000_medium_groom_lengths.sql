-- Haircut grooms up to 30 lb book at 90 minutes and up to 40 lb at 120, close to their DaySmart lengths, until there is better timing data (Ellice, Dec 29).
-- New visits only: the length of a booked visit, prices and texts do not change. Runs safely twice, and leaves a later change alone.
update public.services set planned_minutes = 90 where name = 'Haircut Coat, up to 30 lb' and planned_minutes = 78;
update public.services set planned_minutes = 120 where name = 'Haircut Coat, up to 40 lb' and planned_minutes = 96;
