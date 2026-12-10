# Bantay Tabang

An offline-first mobile emergency response and disaster preparedness app built with Flutter for **Iloilo City & Iloilo Province, Philippines**.

---

## Key Features

- **1-Tap SOS Dispatch (Offline SMS + Direct Dial):** Sends pre-formatted emergency SMS alerts with live GPS coordinates, Google Maps link, category (Medical, Fire, Police, Flood/Rescue), and optional notes directly to the nearest local responder (e.g., MDRRMO, BFP, PNP, Hospital) or a saved Friend/Family contact—plus direct facility calling and `911` fallback.
- **Medical ID (ICE):** Stores blood type, allergies, medical conditions, and home barangay locally on the device and automatically appends a compact summary to outgoing SOS texts.
- **Nearest Emergency Facilities:** Ranks local hospitals, police stations, fire stations, MDRRMO units, and evacuation centers by real-time GPS distance using an offline SQLite database.
- **Offline Interactive Map:** Displays Metro Iloilo map tiles and color-coded facility pins without requiring an active internet connection.
- **Earthquake Advisories & Offline Checklists:** Syncs Philippine seismic activity from USGS (with offline caching) and provides interactive, persistent disaster preparedness checklists (Typhoon/Flood, Earthquake, Fire, Medical).

---

## Tech Stack

- **Framework:** Flutter (Dart)
- **Local Storage:** SQLite (`sqflite`) & local JSON persistence
- **Location & Maps:** `geolocator`, `flutter_map`, `latlong2`
- **Native Device Integrations:** `url_launcher` (`sms:` and `tel:` intents), `connectivity_plus`

---

## Getting Started

### Prerequisites
- Flutter SDK (3.x+)
- Android SDK / Android Studio (for building or running on Android)

### Run Locally
```bash
git clone [https://github.com/](https://github.com/)<your-username>/<your-repo-name>.git
cd <your-repo-name>
flutter pub get
flutter run