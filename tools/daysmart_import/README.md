# DaySmart import tool

## Recommended: from the full DaySmart backup (`from_backup.py`)
DaySmart's "Pet Cloud Backup" (.xml) holds the whole database, so it fills in what the reports can't:
phones, emails, addresses, text-reminder consent, staff notes, pet weights, birthdays, vets,
DaySmart checkboxes as staff-only notes, future appointments with DaySmart's own booked times,
Ellice's and Shauntra's time blocks (as personal time) and completed visits since March 2024.
Past cancels and no-shows are left out on purpose: the new fee rules start fresh.

```
python tools/daysmart_import/from_backup.py --backup BACKUP.xml --out "C:\path\outside\project" [--waivers submissions.csv] [--from 2026-12-04]
```
It writes numbered `.sql` files to paste into the Supabase SQL Editor in order, plus `09_check_it_worked.sql`,
`review.csv` and `summary.txt`. Every insert only fills blanks and IDs come from DaySmart IDs, so loading a
fresh backup later adds what's new without duplicating or overwriting anything edited in the new system.
First real load: December 3, 2026 (1,752 clients, 2,262 pets, 304 upcoming, 2,930 past visits, 253 time blocks).

## Older: from DaySmart reports (`prepare.py`)

Turns your DaySmart exports into clean files, one per database table, ready to load into Supabase.

## What it does
- **Clients:** one per DaySmart client ID. *Active* means a visit in the last 18 months or a future booking; everyone else is kept as *archived* (searchable, out of the daily lists).
- **Pets:** each client's pets, with dog/cat and breed.
- **Future appointments:** rows that share a DaySmart ticket become **one** appointment with one line per pet and service. Nothing is split or deleted. Lengths come from your service lengths.
- **Groomer on each appointment:** "Ellice Gohn" and "Nail Trimming" become Ellice; "Shauntra Gohn" becomes Shauntra.
- **Nail-only tickets** are marked "allow overlap" so packed nail days still fit.
- **Overlaps:** where DaySmart has two bookings overlapping for the same groomer (using the planned lengths), the later one is marked "allow overlap" and listed for you to check.
- **Left out:** personal calendar entries (staff accounts and the "Appointment" client) and DaySmart's "Total" rows.
- **IDs stay the same between runs:** each record's ID is worked out from its DaySmart ID, so re-running on fresh exports never creates duplicates.
- **review.csv** lists anything uncertain: possible duplicate clients, pets with no dog/cat, bookings with no completed visits, overlapping bookings, and tickets where it can't tell which pet each line is for. Nothing is merged automatically.

## What it doesn't do (yet)
- **Phone numbers, emails and addresses:** it only finds phones in the open-tickets report. A DaySmart client contact export will fill these in once we add it.
- **Past visit history:** DaySmart's "Services Sold" report dates tickets by when they were closed, not when the groom happened, so history waits for an export with real appointment dates.

## Privacy
- Your exports are only read, never changed.
- The output files hold client information. The tool refuses to write them inside this GitHub project, and `.gitignore` blocks spreadsheets and CSVs from ever being uploaded here.

## Running it
The simplest way: put fresh exports in the Claude project, and Claude runs it and sends you the files.

On a computer with Python 3.9+:
```
pip install openpyxl
python tools/daysmart_import/prepare.py --exports "C:\path\to\exports" --out "C:\path\outside\project" --ellice-id YOUR_UID --shauntra-id SHAUNTRA_UID
```

## Loading into Supabase (for the final move)
Load the files in number order: **1_clients → 2_pets → 3_appointments → 4_appointment_items → 5_appointment_staff**. Use the Table Editor's import, or ask Claude to prepare a single load step.

## Tested
Run on the project's DaySmart reports from December 1, 2026:

| What | Result |
| --- | --- |
| Clients | 1,723 (219 active) |
| Pets | 2,222 |
| Future appointments | 329, with 384 lines |
| Total value | $32,463.69, matching DaySmart's own grand total |
| Loaded into a test database with every rule on | Loaded cleanly, no double bookings |
