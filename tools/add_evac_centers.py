#!/usr/bin/env python3
"""Adds the 5 evacuation-center entries to assets/data/facilities_iloilo.json.

Run from the project root:   python3 tools/add_evac_centers.py
Safe to re-run: entries are matched by id and never duplicated. Existing
facilities are left untouched. On next app launch DatabaseHelper's onOpen sync
loads them (no DB migration needed: `category` is a plain TEXT column).

!! COORDINATES ARE APPROXIMATE (town/plaza level, roughly +/- 300 m to 1 km) !!
Before the demo, open each place in Google Maps, long-press the exact building,
copy the "lat, lng" it shows, and paste it over the values below, then re-run
with --update (or edit the JSON directly). `verified` is false and phone/sms
are null on purpose: nobody has confirmed an official contact number yet.
"""
import json, sys

PATH = "assets/data/facilities_iloilo.json"

NEW = [
    {"id": "evac-iloilo-sports-complex", "name": "Iloilo Sports Complex",
     "category": "evacuation", "city": "Iloilo City",
     "address": "Magsaysay Road, Magsaysay Village, La Paz",
     "lat": 10.7190, "lng": 122.5775, "phone": None, "sms": None, "verified": False},
    {"id": "evac-jaro-plaza-gym", "name": "Jaro Plaza Gym (Jaro Plaza Complex)",
     "category": "evacuation", "city": "Iloilo City",
     "address": "Jaro Plaza, Jaro District",
     "lat": 10.7235, "lng": 122.5572, "phone": None, "sms": None, "verified": False},
    {"id": "evac-pavia-nhs-covered-gym", "name": "Pavia National High School / Covered Gym",
     "category": "evacuation", "city": "Pavia",
     "address": "Poblacion, Pavia",
     "lat": 10.7767, "lng": 122.5452, "phone": None, "sms": None, "verified": False},
    {"id": "evac-leganes-municipal-gym", "name": "Leganes Municipal Gym / Covered Court",
     "category": "evacuation", "city": "Leganes",
     "address": "Poblacion, Leganes",
     "lat": 10.7873, "lng": 122.5918, "phone": None, "sms": None, "verified": False},
    {"id": "evac-oton-municipal-gym", "name": "Oton Municipal Gym",
     "category": "evacuation", "city": "Oton",
     "address": "Poblacion, Oton",
     "lat": 10.6937, "lng": 122.4738, "phone": None, "sms": None, "verified": False},
]

update = "--update" in sys.argv
with open(PATH, encoding="utf-8") as fh:
    data = json.load(fh)

rows = data["facilities"]
index = {r["id"]: i for i, r in enumerate(rows)}
added = updated = 0
for entry in NEW:
    if entry["id"] in index:
        if update:
            rows[index[entry["id"]]] = entry
            updated += 1
    else:
        rows.append(entry)
        added += 1

with open(PATH, "w", encoding="utf-8") as fh:
    json.dump(data, fh, indent=2, ensure_ascii=False)
    fh.write("\n")
print(f"added {added}, updated {updated}, total facilities now {len(rows)}")
