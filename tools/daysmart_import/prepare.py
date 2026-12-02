"""
DaySmart -> Crzy4k9s system: prepare clean import files.

Plain English
-------------
Reads the DaySmart reports you export, cleans them, and writes one CSV file
per database table, in the order they must be loaded. Nothing is sent
anywhere: everything stays on the computer this runs on.

  - Your original export files are only read, never changed.
  - Rows that share a DaySmart ticket ID become ONE appointment with
    several lines (one per pet and service), never separate or deleted rows.
  - Every record gets an ID worked out from its DaySmart ID, so running
    this again on fresh exports gives the same IDs (no duplicates).
  - Personal calendar entries (staff accounts, the "Appointment" client)
    are left out.
  - Anything uncertain goes on review.csv for Ellice. Nothing is merged
    automatically.

Usage
-----
  python prepare.py --exports "PATH/TO/EXPORT/FOLDER" --out "PATH/TO/OUTPUT/FOLDER"
                    --ellice-id UUID --shauntra-id UUID [--today 2026-12-01]

The output folder must be OUTSIDE the GitHub project. It holds client information.

Reports it looks for in the exports folder (by name):
  - "All Pets for All Dates"            (required) clients and pets
  - "All Open Tickets"                  (optional) future appointments
  - "Pet Info on Open Tickets"          (optional) which pet each future ticket is for
"""

import argparse
import csv
import datetime as dt
import glob
import os
import re
import sys
import uuid
from collections import defaultdict
from zoneinfo import ZoneInfo

try:
    import openpyxl
except ImportError:
    sys.exit("This tool needs openpyxl: pip install openpyxl")

TORONTO = ZoneInfo("America/Toronto")
NAMESPACE = uuid.UUID("6f0c4a52-6b5e-4b8e-9a43-2a5c4b6d7e81")  # fixed: keeps IDs stable between runs
ACTIVE_MONTHS = 18

# Minutes per service, from Code.gs SERVICE_LENGTHS (Ellice, 2026-11-28). First match wins.
SERVICE_LENGTHS = [
    ("consult", 20), ("puppy", 60), ("nail trim extraordinaire", 30), ("nail trim & then some", 30),
    ("nail trim", 10), ("hand stripping", 120), ("feline", 60), ("x-large", 180), ("large", 180),
    ("medium", 120), ("small", 90),
]
MISC_MINUTES = 60

EMPLOYEE_TO_STAFF = {"ellice gohn": "ellice", "nail trimming": "ellice", "shauntra gohn": "shauntra"}
PERSONAL_CLIENT_NAMES = re.compile(r"^(staff \d+|appointment)$", re.I)


def stable_id(kind, key):
    return str(uuid.uuid5(NAMESPACE, f"{kind}:{key}"))


def minutes_for(description):
    text = (description or "").lower()
    for words, mins in SERVICE_LENGTHS:
        if words in text:
            return mins
    return MISC_MINUTES


def money(text):
    if text is None or str(text).strip() == "":
        return None
    return float(re.sub(r"[^0-9.\-]", "", str(text)) or 0)


def clean(value):
    if value is None:
        return ""
    text = str(value).strip()
    return "" if text.lower() in ("none", "nan") else text


def as_date(value):
    if isinstance(value, dt.datetime):
        return value.date()
    if isinstance(value, dt.date):
        return value
    text = clean(value)
    m = re.match(r"(\d{4})-(\d{1,2})-(\d{1,2})", text)
    if m and int(m.group(1)) > 1900:
        return dt.date(int(m.group(1)), int(m.group(2)), int(m.group(3)))
    m = re.match(r"(\d{1,2})/(\d{1,2})/(\d{4})", text)
    if m:
        return dt.date(int(m.group(3)), int(m.group(1)), int(m.group(2)))
    return None


def as_time(value):
    if isinstance(value, dt.time):
        return value
    if isinstance(value, dt.datetime):
        return value.time()
    m = re.match(r"(\d{1,2}):(\d{2})\s*([AP]M)", clean(value), re.I)
    if not m:
        return None
    hour = int(m.group(1)) % 12 + (12 if m.group(3).upper() == "PM" else 0)
    return dt.time(hour, int(m.group(2)))


def read_report(folder, name_part, required=False):
    """Reads the first sheet of the newest export whose file name contains name_part."""
    wanted = name_part.lower()
    files = sorted(
        (f for f in glob.glob(os.path.join(folder, "*.xlsx"))
         if wanted in os.path.basename(f).lower().replace("_", " ")),
        key=os.path.getmtime)
    if not files:
        if required:
            sys.exit(f'Could not find the "{name_part}" report in {folder}')
        return []
    sheet = openpyxl.load_workbook(files[-1], read_only=True, data_only=True).worksheets[0]
    rows = list(sheet.iter_rows(values_only=True))
    head = [clean(h) for h in rows[0]]
    return [dict(zip(head, r)) for r in rows[1:] if any(c is not None for c in r)]


def write_csv(folder, name, fieldnames, rows):
    path = os.path.join(folder, name)
    with open(path, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fieldnames)
        w.writeheader()
        w.writerows(rows)
    return path


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--exports", required=True, help="folder holding the DaySmart .xlsx exports")
    p.add_argument("--out", required=True, help="folder for the import files (outside the GitHub project)")
    p.add_argument("--ellice-id", default="ELLICE_USER_UID", help="Ellice's User UID from Supabase")
    p.add_argument("--shauntra-id", default="SHAUNTRA_USER_UID", help="Shauntra's User UID from Supabase")
    p.add_argument("--today", help="date the exports were taken, YYYY-MM-DD (default: today)")
    a = p.parse_args()

    out = os.path.abspath(a.out)
    repo = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
    if out == repo or out.startswith(repo + os.sep):
        sys.exit("The output folder must be outside the GitHub project, because it holds client information.")
    os.makedirs(out, exist_ok=True)

    today = dt.date.fromisoformat(a.today) if a.today else dt.date.today()
    active_since = today.replace(day=1) - dt.timedelta(days=ACTIVE_MONTHS * 30)
    staff_ids = {"ellice": a.ellice_id, "shauntra": a.shauntra_id}
    review = []

    def flag(kind, what, detail):
        review.append({"type": kind, "record": what, "detail": detail})

    # ---------- Future appointments (read first: they decide who is active) ----------
    open_rows = read_report(a.exports, "All Open Tickets")
    ticket_pet_rows = read_report(a.exports, "Pet Info on Open Tickets")
    booked_names = {clean(r.get("Name")).lower() for r in open_rows if clean(r.get("Ticket ID"))}
    phones = {}
    for r in open_rows:
        name = clean(r.get("Name")).lower()
        phone = clean(r.get("Home Phone")) or clean(r.get("Work Phone"))
        if name and phone and name not in phones:
            phones[name] = phone

    # ---------- Clients and pets ----------
    clients, pets = {}, []
    name_to_ids = defaultdict(set)
    for r in read_report(a.exports, "All Pets for All Dates", required=True):
        cid = clean(r.get("Client ID"))
        first, last = clean(r.get("First Name")), clean(r.get("Last Name"))
        full = f"{first} {last}".strip()
        if not cid or not full or PERSONAL_CLIENT_NAMES.match(full):
            continue
        last_visit = as_date(r.get("Owner's Last Visit"))
        visits = int(float(clean(r.get("Owner's Total Visits")) or 0))
        if cid not in clients:
            active = (last_visit and last_visit >= active_since and visits > 0) or full.lower() in booked_names
            clients[cid] = {
                "id": stable_id("client", cid), "daysmart_client_id": cid,
                "first_name": first or last, "last_name": last if first else "",
                "phone": phones.get(full.lower(), ""), "status": "active" if active else "archived",
                "_name": full, "_visits": visits,
            }
            name_to_ids[full.lower()].add(cid)
        pet_name = clean(r.get("Pet Name"))
        if not pet_name:
            continue
        species = {"dog": "dog", "cat": "cat"}.get(clean(r.get("Pet Type")).lower(), "other")
        pets.append({
            "id": stable_id("pet", f"{cid}:{pet_name.lower()}"), "client_id": clients[cid]["id"],
            "name": pet_name, "species": species, "breed": clean(r.get("Pet Breed")),
            "status": clients[cid]["status"],
        })
        if species == "other" and clients[cid]["status"] == "active":
            flag("pet type missing", f"{full}: {pet_name}", "DaySmart has no dog/cat on file; saved as 'other'")

    # De-duplicate pets that appear twice for the same client.
    seen, unique_pets = set(), []
    for pet in pets:
        if pet["id"] not in seen:
            seen.add(pet["id"])
            unique_pets.append(pet)
    pets = unique_pets
    pet_by_client_name = {(pet["client_id"], pet["name"].lower()): pet["id"] for pet in pets}

    for name, ids in name_to_ids.items():
        if len(ids) > 1:
            active = [i for i in ids if clients[i]["status"] == "active"]
            if active:
                flag("possible duplicate", clients[active[0]]["_name"],
                     f"{len(ids)} DaySmart clients share this name (IDs {', '.join(sorted(ids))}). Merge or keep separate?")
    for c in clients.values():
        if c["status"] == "active" and c["_visits"] == 0:
            flag("no completed visits", c["_name"], "Has a booking but no completed visits in DaySmart")

    # ---------- Appointments (future) ----------
    client_by_name = {}
    for c in clients.values():
        client_by_name.setdefault(c["_name"].lower(), c)

    pets_on_ticket = defaultdict(list)
    for r in ticket_pet_rows:
        t, pet = clean(r.get("Ticket ID")), clean(r.get("Pet Name"))
        if t and pet and pet not in pets_on_ticket[t]:
            pets_on_ticket[t].append(pet)

    groups = defaultdict(list)
    for r in open_rows:
        t = clean(r.get("Ticket ID"))
        d = as_date(r.get("Date Scheduled"))
        if not t or not d:
            continue  # "Total" rows
        groups[(t, d)].append(r)

    appointments, items, staff_lines = [], [], []
    for (ticket, day), lines in sorted(groups.items(), key=lambda kv: (kv[0][1], kv[0][0])):
        name = clean(lines[0].get("Name"))
        if PERSONAL_CLIENT_NAMES.match(name):
            continue
        client = client_by_name.get(name.lower())
        if not client:
            flag("booking without client", f"ticket {ticket} {day}", f'"{name}" is not in All Pets: add the client first')
            continue
        starts, ends = [], []
        for r in lines:
            t = as_time(r.get("Time Scheduled")) or dt.time(9, 0)
            start = dt.datetime.combine(day, t, TORONTO)
            starts.append(start)
            ends.append(start + dt.timedelta(minutes=minutes_for(clean(r.get("Description")))))
        appt_id = stable_id("appointment", f"{ticket}:{day.isoformat()}")
        nails_only = all("nail" in clean(r.get("Description")).lower() for r in lines)
        appointments.append({
            "id": appt_id, "client_id": client["id"], "starts_at": min(starts).isoformat(),
            "ends_at": max(ends).isoformat(), "status": "booked", "source": "daysmart",
            "daysmart_ticket_id": ticket, "allow_overlap": "true" if nails_only else "false",
        })
        ticket_pets = pets_on_ticket.get(ticket, [])
        if len(ticket_pets) > 1 and len(ticket_pets) != len(lines):
            flag("check pets on ticket", f"ticket {ticket} {day} ({name})",
                 f"{len(ticket_pets)} pets but {len(lines)} service lines: pick the pet for each line")
        for n, r in enumerate(lines):
            if len(ticket_pets) == 1:
                pet_name = ticket_pets[0]
            elif len(ticket_pets) == len(lines):
                pet_name = ticket_pets[n]
            else:
                pet_name = ""
            pet_id = pet_by_client_name.get((client["id"], pet_name.lower()), "")
            desc = clean(r.get("Description"))
            items.append({
                "id": stable_id("item", f"{ticket}:{day.isoformat()}:{n}"), "appointment_id": appt_id,
                "pet_id": pet_id, "description": desc, "quoted_price": money(r.get("Price")),
                "planned_minutes": minutes_for(desc),
            })
        for staff in sorted({EMPLOYEE_TO_STAFF.get(clean(r.get("Employee")).lower(), "") for r in lines} - {""}):
            staff_lines.append({"appointment_id": appt_id, "staff_id": staff_ids[staff]})

    # ---------- Overlaps ----------
    # DaySmart allows overlapping bookings; the new system doesn't (unless marked).
    # Where two of a groomer's appointments overlap once service lengths are applied,
    # the later one is marked "allow overlap" and listed for review, so nothing is lost.
    by_id = {ap["id"]: ap for ap in appointments}
    per_staff = defaultdict(list)
    for line in staff_lines:
        per_staff[line["staff_id"]].append(by_id[line["appointment_id"]])
    overlaps = 0
    for staff, appts in per_staff.items():
        busy_until, busy_with = None, None
        for ap in sorted(appts, key=lambda x: x["starts_at"]):
            if ap["allow_overlap"] == "true":
                continue
            start, end = dt.datetime.fromisoformat(ap["starts_at"]), dt.datetime.fromisoformat(ap["ends_at"])
            if busy_until and start < busy_until:
                ap["allow_overlap"] = "true"
                overlaps += 1
                who = next(k for k, v in staff_ids.items() if v == staff).title()
                flag("overlapping booking", f"ticket {ap['daysmart_ticket_id']} at {start:%Y-%m-%d %H:%M}",
                     f"{who}: starts before ticket {busy_with['daysmart_ticket_id']} ends ({busy_until:%H:%M}) "
                     "using the planned service lengths. Check the lengths or the times.")
                continue
            busy_until, busy_with = end, ap

    # ---------- Write files, in load order ----------
    client_rows = [{k: v for k, v in c.items() if not k.startswith("_")} for c in clients.values()]
    write_csv(out, "1_clients.csv", ["id", "daysmart_client_id", "first_name", "last_name", "phone", "status"], client_rows)
    write_csv(out, "2_pets.csv", ["id", "client_id", "name", "species", "breed", "status"], pets)
    write_csv(out, "3_appointments.csv",
              ["id", "client_id", "starts_at", "ends_at", "status", "source", "daysmart_ticket_id", "allow_overlap"], appointments)
    write_csv(out, "4_appointment_items.csv",
              ["id", "appointment_id", "pet_id", "description", "quoted_price", "planned_minutes"], items)
    write_csv(out, "5_appointment_staff.csv", ["appointment_id", "staff_id"], staff_lines)
    write_csv(out, "review.csv", ["type", "record", "detail"], review)

    active = sum(1 for c in client_rows if c["status"] == "active")
    summary = [
        f"Exports read from: {a.exports}",
        f"Active since: {active_since} (a visit in the last {ACTIVE_MONTHS} months, or a future booking)",
        f"Clients: {len(client_rows)} ({active} active, {len(client_rows) - active} archived)",
        f"Pets: {len(pets)}",
        f"Future appointments: {len(appointments)} with {len(items)} service lines",
        f"Overlapping bookings marked for review: {overlaps}",
        f"Items to review: {len(review)} (review.csv)",
        f"Active clients with no phone yet: {sum(1 for c in client_rows if c['status'] == 'active' and not c['phone'])}"
        " (add a DaySmart client contact export to fill these in)",
    ]
    if "UID" in a.ellice_id or "UID" in a.shauntra_id:
        summary.append("NOTE: staff User UIDs were not given, so 5_appointment_staff.csv holds placeholders.")
    with open(os.path.join(out, "summary.txt"), "w", encoding="utf-8") as f:
        f.write("\n".join(summary) + "\n")
    print("\n".join(summary))


if __name__ == "__main__":
    main()
