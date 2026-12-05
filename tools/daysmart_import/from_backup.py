"""
DaySmart full backup (.xml) -> Crzy4k9s system: SQL load files.

Plain English
-------------
Reads the "DaySmart Pet Cloud Backup" XML (the whole DaySmart database) and
writes numbered .sql files to paste into the Supabase SQL Editor, in order.
Nothing is sent anywhere.

What gets loaded
  1. Clients: name, phone, email, address, text-reminder consent, staff notes.
     Active = a visit in the last 18 months or a future booking.
  2. Pets: dog/cat, breed, weight, birthday, passed away / archived.
     Vet clinic, DaySmart checkboxes (may bite, shy, sensitive skin ...) and
     DaySmart comments become STAFF-ONLY notes. Clients never see them.
  3. Future appointments (from --from onward), one per DaySmart ticket, with one
     line per pet and service, the groomer, and DaySmart's own booked times.
  4. Past completed visits since --history-from, as "done" (for last visit,
     last service and last price). Past cancels and no-shows are NOT loaded:
     the new fee rules start fresh.
  5. Ellice's and Shauntra's DaySmart time blocks (Not Working, holidays,
     personal) as personal time, so booking never offers those times.
     Blocks in the "Nail Trimming" column are left out (listed on review.csv).

Safe to run again
  Every record's ID comes from its DaySmart ID, and every insert is
  "add if new, otherwise only fill in what's blank", so loading a fresh backup
  never duplicates anything and never overwrites edits made in the new system.
  Future appointments cancelled in DaySmart since the last load are marked
  cancelled (no fee) if they are still "booked" here.

Optional: --waivers <WaiverMaster submissions.csv> fills in missing addresses,
emails, vets and pet birthdays.

Usage
  python from_backup.py --backup BACKUP.xml --out OUTPUT_FOLDER
                        [--waivers submissions.csv] [--from 2026-12-04]
                        [--history-from 2024-03-01]
The output folder must be OUTSIDE the GitHub project: it holds client information.
"""

import argparse
import csv
import datetime as dt
import os
import re
import sys
import uuid
import xml.etree.ElementTree as ET
from collections import defaultdict
from zoneinfo import ZoneInfo

TORONTO = ZoneInfo("America/Toronto")
NAMESPACE = uuid.UUID("6f0c4a52-6b5e-4b8e-9a43-2a5c4b6d7e81")  # same as prepare.py: IDs stay stable
ACTIVE_MONTHS = 18
MAX_FILE_BYTES = 700_000

SERVICE_LENGTHS = [
    ("consult", 20), ("puppy", 60), ("nail trim extraordinaire", 30), ("nail trim & then some", 30),
    ("nail trim", 10), ("hand stripping", 120), ("feline", 60), ("x-large", 180), ("large", 180),
    ("medium", 120), ("small", 90),
]
EMPLOYEE_TO_STAFF = {"ellice gohn": "Ellice", "nail trimming": "Ellice", "shauntra gohn": "Shauntra"}
STAFF_RECORDS = {"ellice gohn", "shauntra gohn"}
PERSONAL_NAMES = re.compile(r"^(staff \d+|appointment|404 dental)$", re.I)
TABLES = {"tblClients", "tblPets", "tblPetsVets", "tblClientNotes", "tblTicketsSummary",
          "tblTicketsRow", "tblTicketsHistory"}

PET_FLAGS = [  # (DaySmart column, wording, note kind)
    ("fldBiter", "may bite", "temperament"),
    ("fldAgWithPeople", "aggressive with people", "temperament"),
    ("fldAgWithAnimals", "aggressive with other animals", "temperament"),
    ("fldShy", "shy", "temperament"),
    ("fldHyper", "hyper", "temperament"),
    ("fldBarker", "barker", "temperament"),
    ("fldChews", "chews", "temperament"),
    ("fldSensitiveSkin", "sensitive skin", "coat_condition"),
    ("fldBurns", "clipper burns easily", "coat_condition"),
    ("fldHairDryer", "'Hair Dryer' box ticked", "handling"),
    ("fldDeaf", "deaf", "handling"),
    ("fldBlind", "blind", "handling"),
]
HEALTH_FLAGS = [("fldDiabetic", "diabetic"), ("fldEpileptic", "epileptic"), ("fldHeart", "heart condition"),
                ("fldRabies", "rabies box ticked in DaySmart")]


def sid(kind, key):
    return str(uuid.uuid5(NAMESPACE, f"{kind}:{key}"))


def clean(v):
    v = (v or "").strip()
    return "" if v.lower() in ("none", "nan", "null", "-") else v


def yes(v):
    return clean(v).lower() == "true"


def ts(v):
    v = clean(v)
    if not v:
        return None
    try:
        d = dt.datetime.fromisoformat(v.replace("T", " ")[:19])
    except ValueError:
        return None
    return None if d.year < 1950 else d


def phone(*values):
    for v in values:
        d = re.sub(r"\D", "", v or "")
        if len(d) == 11 and d.startswith("1"):
            d = d[1:]
        if len(d) == 10:
            return f"({d[:3]}) {d[3:6]}-{d[6:]}"
    return ""


def minutes_for(desc):
    text = (desc or "").lower()
    return next((m for w, m in SERVICE_LENGTHS if w in text), 60)


def q(v):
    """SQL literal."""
    if v is None or v == "":
        return "null"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(round(v, 2)) if isinstance(v, float) else str(v)
    return "'" + str(v).replace("'", "''") + "'"


def read_backup(path):
    data, depth = defaultdict(list), 0
    for ev, el in ET.iterparse(path, events=("start", "end")):
        if ev == "start":
            depth += 1
            continue
        depth -= 1
        if depth == 1 and el.tag in TABLES:
            data[el.tag].append({c.tag: (c.text or "") for c in el})
        if depth <= 1:
            el.clear()
    return data


class Writer:
    """Splits the SQL into files small enough for the Supabase SQL Editor."""

    def __init__(self, folder):
        self.folder, self.files, self.n = folder, [], 0

    def write(self, label, header, statements, footer=""):
        part, size, chunk = 1, 0, []

        def flush():
            nonlocal part, chunk, size
            if not chunk:
                return
            self.n += 1
            name = f"{self.n:02d}_{label}" + (f"_part{part}" if part > 1 or size > MAX_FILE_BYTES else "") + ".sql"
            with open(os.path.join(self.folder, name), "w", encoding="utf-8") as f:
                f.write(header + "begin;\n" + "set local app.no_texts = 'on';  -- a DaySmart refresh never texts clients\n" + PREFLIGHT + "\n".join(chunk) + "\n" + footer + "commit;\n")
            self.files.append(name)
            part, chunk, size = part + 1, [], 0

        for s in statements:
            if size + len(s) > MAX_FILE_BYTES:
                flush()
            chunk.append(s)
            size += len(s)
        flush()


PREFLIGHT = """do $$ begin
  if (select count(*) from public.staff where display_name in ('Ellice', 'Shauntra')) < 2 then
    raise exception 'Stop: the Ellice and Shauntra staff rows must exist first. Nothing was loaded.';
  end if;
end $$;
"""


def values_insert(table, cols, rows, conflict, per=200):
    out = []
    for i in range(0, len(rows), per):
        vals = ",\n".join("(" + ", ".join(r) + ")" for r in rows[i:i + per])
        out.append(f"insert into public.{table} ({', '.join(cols)}) values\n{vals}\n{conflict};")
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--backup", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--waivers")
    ap.add_argument("--from", dest="start", default=None, help="first day of future appointments (default: tomorrow)")
    ap.add_argument("--history-from", default="2024-03-01")
    ap.add_argument("--unclosed-from", default=None,
                    help="past tickets DaySmart never closed: from this day they load as open visits to close "
                         "(the 'To close' list); before it they load as done. Default: leave them out")
    a = ap.parse_args()

    out = os.path.abspath(a.out)
    repo = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
    if out == repo or out.startswith(repo + os.sep):
        sys.exit("The output folder must be outside the GitHub project, because it holds client information.")
    os.makedirs(out, exist_ok=True)
    for f in os.listdir(out):
        if f.endswith(".sql"):
            os.remove(os.path.join(out, f))

    start_day = dt.date.fromisoformat(a.start) if a.start else dt.date.today() + dt.timedelta(days=1)
    hist_day = dt.date.fromisoformat(a.history_from)
    active_since = start_day - dt.timedelta(days=ACTIVE_MONTHS * 30)
    review = []

    def flag(kind, record, detail):
        review.append({"type": kind, "record": record, "detail": detail})

    print("Reading the backup (a few minutes)...")
    d = read_backup(a.backup)

    # ---------------- tickets ----------------
    rows_by_ticket = defaultdict(list)
    for r in d["tblTicketsRow"]:
        rows_by_ticket[r.get("fldTicketID")].append(r)
    cancel_ids = set()
    future, history, blocks, unclosed = [], [], [], []
    future_clients = set()
    for t in d["tblTicketsSummary"]:
        day = ts(t.get("fldDateScheduled"))
        if not day:
            continue
        day, status, tid = day.date(), clean(t.get("fldTicketStatus")), t.get("fldTicketID")
        rows = rows_by_ticket.get(tid, [])
        if day >= start_day and status == "Open":
            if any(r.get("fldPS") == "B" for r in rows):
                blocks.append((t, rows))
            if any(r.get("fldPS") == "S" for r in rows):
                future.append((t, rows))
                future_clients.add(t.get("fldClientID"))
        elif day >= start_day and status in ("Canceled", "Rejected", "Voided"):
            cancel_ids.add(tid)
        elif hist_day <= day < start_day and status == "Closed" and any(r.get("fldPS") == "S" for r in rows):
            history.append((t, rows))
        elif a.unclosed_from and hist_day <= day < start_day and status == "Open" and any(r.get("fldPS") == "S" for r in rows):
            unclosed.append((t, rows))

    # ---------------- clients ----------------
    notes_by_client = defaultdict(list)
    for n in d["tblClientNotes"]:
        when = ts(n.get("fldDateCreated"))
        notes_by_client[n.get("fldClientID")].append(
            ((when or dt.datetime(1900, 1, 1)), f"[{when:%Y-%m-%d}] " if when else "", clean(n.get("fldNote"))))

    clients, excluded = {}, set()
    for c in d["tblClients"]:
        cid = c.get("fldClientID")
        first, last = clean(c.get("fldFirstName")), clean(c.get("fldLastName"))
        full = f"{first} {last}".strip()
        if not full or PERSONAL_NAMES.match(full) or "do not provide" in clean(c.get("fldComment")):
            excluded.add(cid)
            continue
        last_visit = ts(c.get("fldLastVisit"))
        active = (cid in future_clients) or (
            last_visit is not None and last_visit.date() >= active_since and not yes(c.get("fldInactive")))
        notes = [f"{p}{txt}" for _, p, txt in sorted(notes_by_client.get(cid, [])) if txt]
        if clean(c.get("fldComment")):
            notes.insert(0, clean(c.get("fldComment")))
        addr = ", ".join(x for x in [clean(c.get("fldAddress")), clean(c.get("fldAddress2")), clean(c.get("fldCity")),
                                     " ".join(x for x in [clean(c.get("fldState")), clean(c.get("fldZIP"))] if x)] if x)
        email = clean(c.get("fldEMail")) or clean(c.get("fldCellEmail"))
        if "@" not in email or "noemail" in email.lower():
            email = ""
        ph = phone(c.get("fldPrimaryPhoneNumber"), c.get("fldCellPhone"), c.get("fldPhoneNum"),
                   c.get("fldHomePhone"), c.get("fldWorkPhone"))
        clients[cid] = {
            "id": sid("client", cid), "daysmart_client_id": cid, "first_name": first or last,
            "last_name": last if first else "", "phone": ph, "email": email.lower(), "address": addr,
            "alternate_contact": phone(c.get("fldWorkPhone")) if phone(c.get("fldWorkPhone")) != ph else "",
            "text_consent": yes(c.get("fldAptSMS")) and bool(ph),
            "status": "active" if active else "archived",
            "staff_notes": ("From DaySmart:\n" + "\n".join(notes)) if notes else "",
            "_name": full,
        }
        if active and not ph:
            flag("no phone", full, "Active client with no usable phone number in DaySmart")

    # ---------------- pets ----------------
    vets = {v.get("fldVetID"): clean(v.get("fldBusiness")) for v in d["tblPetsVets"]}
    pets, pet_by_ds, used = {}, {}, set()
    for p in d["tblPets"]:
        cid = p.get("fldClientID")
        if cid not in clients:
            continue
        name = clean(p.get("fldName"))
        if not name:
            continue
        key = f"{cid}:{name.lower()}"
        n = 2
        while key in used:
            key, n = f"{cid}:{name.lower()}#{n}", n + 1
        used.add(key)
        w = re.sub(r"[^0-9.]", "", clean(p.get("fldWeight")))
        try:
            w = float(w) if w else None
        except ValueError:
            w = None
        if w is not None and not (0 < w < 250):
            w = None
        born = ts(p.get("fldDOB"))
        status = "passed_away" if yes(p.get("fldDead")) else (
            "archived" if yes(p.get("fldInactive")) or clients[cid]["status"] == "archived" else "active")
        species = {"dog": "dog", "cat": "cat"}.get(clean(p.get("fldType")).lower(), "other")
        if species == "other" and clients[cid]["_name"].lower() in STAFF_RECORDS:
            continue  # personal appointments saved as "pets" on Ellice's/Shauntra's own records
        pid = sid("pet", key)
        flags = defaultdict(list)
        for col, words, kind in PET_FLAGS:
            if yes(p.get(col)):
                flags[kind].append(words)
        health = [w2 for col, w2 in HEALTH_FLAGS if yes(p.get(col))]
        notes = []
        for kind, words in flags.items():
            notes.append((kind, "DaySmart checkboxes: " + ", ".join(words)))
        for col, kind in (("fldComments", "groomer_note"), ("fldGroomComments", "groomer_note"),
                          ("fldPersonalityComments", "temperament")):
            if clean(p.get(col)):
                notes.append((kind, "From DaySmart: " + clean(p.get(col))))
        vet_notes = "; ".join(health + ([clean(p.get("fldMedicalComments"))] if clean(p.get("fldMedicalComments")) else []))
        pets[pid] = {
            "id": pid, "client_id": clients[cid]["id"], "name": name, "species": species,
            "breed": clean(p.get("fldBreed")), "birth_date": born.date().isoformat() if born else "",
            "weight_lbs": w, "status": status, "_cid": cid,
            "_vet": vets.get(clean(p.get("fldVet")), clean(p.get("fldVet"))), "_vet_notes": vet_notes,
            "_notes": notes,
        }
        pet_by_ds[p.get("fldPetID")] = pid
        if species == "other" and status == "active":
            flag("pet type missing", f"{clients[cid]['_name']}: {name}", "No dog/cat in DaySmart; saved as 'other'")

    # ---------------- waivers (fill blanks only) ----------------
    if a.waivers:
        by_email = {c["email"]: c for c in clients.values() if c["email"]}
        by_phone = {re.sub(r"\D", "", c["phone"])[-10:]: c for c in clients.values() if c["phone"]}
        filled = 0
        with open(a.waivers, newline="", encoding="utf-8-sig") as f:
            for w in csv.DictReader(f):
                if "New Client" not in w.get("doc_title", ""):
                    continue
                c = by_email.get(clean(w.get("email")).lower()) or by_phone.get(
                    re.sub(r"\D", "", w.get("primary_phone", ""))[-10:])
                if not c:
                    continue
                if not c["address"] and clean(w.get("address")):
                    c["address"] = re.sub(r"\s+,", ",", re.sub(r"\s+", " ", clean(w.get("address"))))
                    filled += 1
                if not c["email"] and "@" in clean(w.get("email")):
                    c["email"] = clean(w.get("email")).lower()
                signed = ts(w.get("created_ISO"))
                for p in pets.values():
                    if p["client_id"] == c["id"] and p["name"].lower() == clean(w.get("pets_name")).lower():
                        if not p["_vet"] and clean(w.get("veterinary_clinic")):
                            p["_vet"] = clean(w.get("veterinary_clinic"))
                        born = ts(w.get("pets_birthday"))
                        if (not p["birth_date"] and born and signed
                                and born.date() < signed.date() - dt.timedelta(days=60)):
                            p["birth_date"] = born.date().isoformat()
        print(f"Waivers: filled {filled} missing addresses (plus emails, vets and birthdays where blank)")

    # ---------------- appointments ----------------
    def build(ticket, rows, status):
        cid = ticket.get("fldClientID")
        if cid not in clients:
            return None
        client = clients[cid]
        svc = [r for r in rows if r.get("fldPS") == "S"]
        starts, ends, items, staff = [], [], [], set()
        client_pets = [p for p in pets.values() if p["_cid"] == cid and p["status"] == "active"]
        for n, r in enumerate(sorted(svc, key=lambda r: int(clean(r.get("fldRowOrder")) or 0))):
            s, e = ts(r.get("fldStartDateTime")), ts(r.get("fldEndDateTime"))
            desc = clean(r.get("fldDescription"))
            mins = int((e - s).total_seconds() // 60) if s and e and e > s else minutes_for(desc)
            if not s:
                s = dt.datetime.combine(ts(ticket.get("fldDateScheduled")).date(), dt.time(9))
            s = s.replace(tzinfo=TORONTO)
            starts.append(s)
            ends.append(s + dt.timedelta(minutes=mins))
            pid = pet_by_ds.get(r.get("fldPetID"))
            if not pid and len(client_pets) == 1:
                pid = client_pets[0]["id"]
            if not pid and status == "booked":
                flag("check pet", f"{client['_name']} {s:%Y-%m-%d %H:%M}", f'"{desc}": which pet? (left blank)')
            emp = EMPLOYEE_TO_STAFF.get(clean(r.get("fldEmployeeName")).lower())
            if emp:
                staff.add(emp)
            try:
                qty = float(clean(r.get("fldQuantity")) or 1)
                price = round(float(clean(r.get("fldPrice")) or 0) * qty, 2)
                total = round(float(clean(r.get("fldRowTotal")) or 0), 2)
            except ValueError:
                price = total = None
            items.append({"id": sid("item", f"{ticket['fldTicketID']}:{ts(ticket['fldDateScheduled']).date().isoformat()}:{n}"),
                          "pet_id": pid or "", "description": desc, "quoted_price": price,
                          "final_price": total if status == "done" else None, "planned_minutes": mins})
        if not items:
            return None
        day = ts(ticket["fldDateScheduled"]).date().isoformat()
        nails = all("nail" in i["description"].lower() for i in items)
        return {"id": sid("appointment", f"{ticket['fldTicketID']}:{day}"), "client_id": client["id"],
                "starts_at": min(starts), "ends_at": max(ends), "status": status, "ticket": ticket["fldTicketID"],
                "allow_overlap": nails or status == "done", "items": items, "staff": sorted(staff),
                "_who": client["_name"]}

    fut = [x for x in (build(t, r, "booked") for t, r in future) if x]
    hist = [x for x in (build(t, r, "done") for t, r in history) if x]
    # Tickets DaySmart never closed. Skip all-$0 tickets (reminders, "not an appointment") and any
    # that sit within 3 days of a closed ticket for the same client (likely duplicates).
    uncl_day = dt.date.fromisoformat(a.unclosed_from) if a.unclosed_from else None
    closed_days = defaultdict(set)
    for x in hist:
        closed_days[x["client_id"]].add(x["starts_at"].date())
    uncl = []
    for t, r in unclosed:
        tday = ts(t["fldDateScheduled"]).date()
        x = build(t, r, "booked" if tday >= uncl_day else "done")
        if not x or not any((i["quoted_price"] or 0) > 0 for i in x["items"]):
            continue
        if any(abs((tday - c).days) <= 3 for c in closed_days[x["client_id"]]):
            continue
        x["allow_overlap"] = True
        uncl.append(x)

    # Overlaps between imported future bookings (using DaySmart's own times).
    busy = defaultdict(list)
    overlaps = 0
    for ap in sorted(fut, key=lambda x: x["starts_at"]):
        if ap["allow_overlap"]:
            continue
        clash = [o for s in ap["staff"] for o in busy[s] if o["starts_at"] < ap["ends_at"] and ap["starts_at"] < o["ends_at"]]
        if clash:
            ap["allow_overlap"] = True
            overlaps += 1
            flag("overlapping booking", f"{ap['_who']} {ap['starts_at']:%Y-%m-%d %H:%M}",
                 f"Overlaps {clash[0]['_who']} ({clash[0]['starts_at']:%H:%M}-{clash[0]['ends_at']:%H:%M}) in DaySmart; kept, marked allow overlap")
            continue
        for s in ap["staff"]:
            busy[s].append(ap)
    for ap in fut:
        if not ap["staff"]:
            flag("no groomer", f"{ap['_who']} {ap['starts_at']:%Y-%m-%d %H:%M}", "No Ellice/Shauntra on this DaySmart ticket")

    # Time blocks -> personal time.
    time_off, skipped_nail_blocks = [], 0
    for t, rows in blocks:
        for r in rows:
            if r.get("fldPS") != "B":
                continue
            who = {"ellice gohn": "Ellice", "shauntra gohn": "Shauntra"}.get(clean(r.get("fldEmployeeName")).lower())
            if not who:
                skipped_nail_blocks += 1
                continue
            s, e = ts(r.get("fldStartDateTime")), ts(r.get("fldEndDateTime"))
            if not s or not e or e <= s:
                continue
            reason = re.sub(r"^time block:?\s*", "", clean(r.get("fldDescription")), flags=re.I).replace("\n", " ").strip()
            time_off.append({"id": sid("timeoff", f"{t['fldTicketID']}:{r.get('fldID')}:{s.isoformat()}"), "who": who,
                             "starts_at": s.replace(tzinfo=TORONTO), "ends_at": e.replace(tzinfo=TORONTO),
                             "reason": reason or "Time block (from DaySmart)"})
    if skipped_nail_blocks:
        flag("nail column blocks", f"{skipped_nail_blocks} blocks",
             "DaySmart time blocks in the 'Nail Trimming' column were not loaded (nail-day availability is set in the new system)")

    # ---------------- SQL ----------------
    W = Writer(out)
    hdr = lambda title: f"-- Crzy4k9s: DaySmart backup load. {title}\n-- Paste the whole file into Supabase > SQL Editor and press Run.\n\n"
    staff_id = lambda who: f"(select id from public.staff where display_name = '{who}')"

    cl_rows = [[q(c["id"]), q(c["daysmart_client_id"]), q(c["first_name"]), q(c["last_name"]), q(c["phone"]),
                q(c["email"]), q(c["address"]), q(c["alternate_contact"]), q(c["text_consent"]), q(c["status"]),
                q(c["staff_notes"])] for c in clients.values()]
    W.write("clients", hdr("Step 1: clients"), values_insert(
        "clients", ["id", "daysmart_client_id", "first_name", "last_name", "phone", "email", "address",
                    "alternate_contact", "text_consent", "status", "staff_notes"], cl_rows,
        "on conflict (daysmart_client_id) do update set\n"
        "  phone = coalesce(clients.phone, excluded.phone), email = coalesce(clients.email, excluded.email),\n"
        "  address = coalesce(clients.address, excluded.address),\n"
        "  alternate_contact = coalesce(clients.alternate_contact, excluded.alternate_contact),\n"
        "  staff_notes = coalesce(clients.staff_notes, excluded.staff_notes)"))

    pet_rows = [[q(p["id"]), q(p["client_id"]), q(p["name"]), q(p["species"]), q(p["breed"]), q(p["birth_date"]),
                 q(p["weight_lbs"]), q(p["status"])] for p in pets.values()]
    health_rows = [[q(p["id"]), q(p["_vet"]), q(p["_vet_notes"])] for p in pets.values() if p["_vet"] or p["_vet_notes"]]
    note_rows = [[q(sid("note", f"{p['id']}:{i}")), q(p["id"]), q(k), q(body)]
                 for p in pets.values() for i, (k, body) in enumerate(p["_notes"])]
    W.write("pets", hdr("Step 2: pets, vets and staff-only pet notes"),
            values_insert("pets", ["id", "client_id", "name", "species", "breed", "birth_date", "weight_lbs", "status"],
                          pet_rows,
                          "on conflict (id) do update set\n"
                          "  breed = coalesce(pets.breed, excluded.breed), birth_date = coalesce(pets.birth_date, excluded.birth_date),\n"
                          "  weight_lbs = coalesce(pets.weight_lbs, excluded.weight_lbs)")
            + values_insert("pet_health", ["pet_id", "vet_clinic", "vet_notes"], health_rows,
                            "on conflict (pet_id) do update set\n"
                            "  vet_clinic = coalesce(pet_health.vet_clinic, excluded.vet_clinic),\n"
                            "  vet_notes = coalesce(pet_health.vet_notes, excluded.vet_notes)")
            + values_insert("pet_care_notes", ["id", "pet_id", "kind", "body"], note_rows, "on conflict (id) do nothing"))

    def appt_sql(aps, label, title, update_status):
        a_rows = [[q(x["id"]), q(x["client_id"]), q(x["starts_at"].isoformat()), q(x["ends_at"].isoformat()),
                   q(x["status"]), q("daysmart"), q(x["ticket"]), q(x["allow_overlap"])] for x in aps]
        conflict = ("on conflict (id) do update set starts_at = excluded.starts_at, ends_at = excluded.ends_at,\n"
                    "  allow_overlap = appointments.allow_overlap or excluded.allow_overlap\n"
                    "  where appointments.status = 'booked' and appointments.source = 'daysmart'"
                    if update_status else "on conflict (id) do nothing")
        i_rows = [[q(i["id"]), q(x["id"]), q(i["pet_id"]), q(i["description"]), q(i["quoted_price"]),
                   q(i["final_price"]), q(i["planned_minutes"])] for x in aps for i in x["items"]]
        stmts = values_insert("appointments", ["id", "client_id", "starts_at", "ends_at", "status", "source",
                                               "daysmart_ticket_id", "allow_overlap"], a_rows, conflict)
        stmts += values_insert("appointment_items", ["id", "appointment_id", "pet_id", "description", "quoted_price",
                                                     "final_price", "planned_minutes"], i_rows,
                               "on conflict (id) do nothing")
        # Groomer lines one at a time: if a DaySmart booking clashes with something
        # already in the new system, keep it and mark it "allow overlap" instead of failing.
        s_rows = [(x["id"], w) for x in aps for w in x["staff"]]
        for k in range(0, len(s_rows), 300):
            vals = ",\n".join(f"({q(a_id)}::uuid, {staff_id(w)})" for a_id, w in s_rows[k:k + 300])
            stmts.append(
                "do $$ declare r record; begin\n"
                f"  for r in select * from (values\n{vals}\n  ) v(appointment_id, staff_id) loop\n"
                "    begin\n"
                "      insert into public.appointment_staff (appointment_id, staff_id) values (r.appointment_id, r.staff_id)\n"
                "        on conflict do nothing;\n"
                "    exception when exclusion_violation then\n"
                "      update public.appointments set allow_overlap = true where id = r.appointment_id;\n"
                "      insert into public.appointment_staff (appointment_id, staff_id) values (r.appointment_id, r.staff_id)\n"
                "        on conflict do nothing;\n"
                "      raise notice 'Overlap kept (marked allow overlap): appointment %', r.appointment_id;\n"
                "    end;\n"
                "  end loop;\nend $$;")
        W.write(label, hdr(title), stmts)

    appt_sql(fut, "future_appointments", f"Step 3: future appointments from {start_day}", True)
    if cancel_ids:
        W.write("cancelled_in_daysmart", hdr("Step 4: bookings cancelled in DaySmart since the last load (no fee)"), [
            "update public.appointments set status = 'cancelled', cancelled_at = now(),\n"
            "  cancel_reason = 'Cancelled in DaySmart (before the new system)'\n"
            " where source = 'daysmart' and status = 'booked' and daysmart_ticket_id in ("
            + ", ".join(q(t) for t in sorted(cancel_ids)) + ");"])
    to_rows = [[q(t["id"]), staff_id(t["who"]), q(t["starts_at"].isoformat()), q(t["ends_at"].isoformat()),
                q(t["reason"])] for t in time_off]
    if to_rows:
        W.write("personal_time", hdr("Step 5: Ellice's and Shauntra's DaySmart time blocks"),
                values_insert("time_off", ["id", "staff_id", "starts_at", "ends_at", "reason"], to_rows,
                              "on conflict (id) do nothing"))
    appt_sql(hist, "past_visits", f"Step 6: completed visits {hist_day} to {start_day - dt.timedelta(days=1)}", False)
    if uncl:
        appt_sql(uncl, "unclosed_visits", f"Step 7: visits DaySmart never closed ({hist_day} on; open to close from {uncl_day})", False)

    with open(os.path.join(out, "review.csv"), "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=["type", "record", "detail"])
        w.writeheader()
        w.writerows(review)

    act = [c for c in clients.values() if c["status"] == "active"]
    summary = [
        f"Backup: {os.path.basename(a.backup)}",
        f"Clients: {len(clients)} ({len(act)} active, {len(clients) - len(act)} archived); left out {len(excluded)} personal/placeholder",
        f"  active with phone {sum(1 for c in act if c['phone'])}, email {sum(1 for c in act if c['email'])}, "
        f"address {sum(1 for c in act if c['address'])}, text reminders on {sum(1 for c in act if c['text_consent'])}",
        f"Pets: {len(pets)} ({sum(1 for p in pets.values() if p['status'] == 'active')} active); "
        f"active with weight {sum(1 for p in pets.values() if p['status'] == 'active' and p['weight_lbs'])}, "
        f"vet {sum(1 for p in pets.values() if p['status'] == 'active' and p['_vet'])}",
        f"Staff-only pet notes: {len(note_rows)}",
        f"Future appointments from {start_day}: {len(fut)} ({sum(len(x['items']) for x in fut)} lines, "
        f"${sum((i['quoted_price'] or 0) for x in fut for i in x['items']):,.2f}); overlaps kept: {overlaps}",
        f"Personal time blocks: {len(time_off)}",
        f"Past completed visits since {hist_day}: {len(hist)} (${sum((i['final_price'] or 0) for x in hist for i in x['items']):,.2f})",
        f"Cancelled-in-DaySmart ticket IDs checked: {len(cancel_ids)}",
        f"Never-closed DaySmart visits: {len(uncl)} ({sum(1 for x in uncl if x['status'] == 'booked')} to close from {uncl_day}, "
        f"{sum(1 for x in uncl if x['status'] == 'done')} older as done)" if a.unclosed_from else "Never-closed DaySmart visits: not loaded",
        f"Review items: {len(review)} (review.csv)",
        "Load order: " + " -> ".join(W.files),
    ]
    with open(os.path.join(out, "summary.txt"), "w", encoding="utf-8") as f:
        f.write("\n".join(summary) + "\n")
    print("\n".join(summary))


if __name__ == "__main__":
    main()
