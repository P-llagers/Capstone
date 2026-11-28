# AWS IoT + Supabase Smart Access Control System

Multi-modal smart door lock powered by an **ESP32 DevKit C V4**, **Flutter Companion App**, **AWS IoT Core** (MQTT broker), and **Supabase** (PostgreSQL, Auth, Realtime) — with **no AWS Lambda** required.

## Repository Structure

```text
capstone/
├── codebase/     # ESP32 PlatformIO firmware (rename to firmware/ when ready)
├── app/          # Flutter companion app (Supabase Auth/SQL + AWS IoT MQTT)
├── cloud/        # AWS IoT Core policy & broker configuration (IoT Core only)
├── supabase/     # PostgreSQL schema, RLS policies, and setup guide
├── docs/         # Shared pinout, MQTT topics, and system contracts
└── AGENTS.md     # Project guidelines for AI coding assistants
```

## Team Ownership (3 Members)

| Member | Role | Owns | Primary Directory |
| :--- | :--- | :--- | :--- |
| **Member 1** | Hardware & Local UI | Servo lock, RGB LED, Buzzer, Override button, Auto-relock | `codebase/` |
| **Member 2** | App Development | Flutter UI, Supabase Auth/SQL, MQTT control | `app/` |
| **Member 3** | Cloud & Security | RC522 RFID, 4x4 Keypad, AWS IoT Core certs/policies, SQL RLS | `cloud/`, `supabase/`, `codebase/` |

## Quick Start

1. **Read the Contract:** Review [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) so all 3 members use the same GPIO pins, MQTT topics, and JSON payloads.
2. **AWS IoT Core (`cloud/`):** Follow [cloud/README.md](cloud/README.md) to create a second X.509 certificate for the Flutter app and disable the old Wokwi echo rule.
3. **Supabase (`supabase/`):** Follow [supabase/README.md](supabase/README.md) to run `supabase/schema.sql` and create an admin user.
4. **Firmware (`codebase/`):** Copy `codebase/secrets.example.h` to `codebase/secrets.h`, add your Wi-Fi & certs, and open `codebase/` in PlatformIO.
5. **App (`app/`):** Follow [app/README.md](app/README.md) to run `flutter create .`, configure Supabase URL/anon key, and drop your IoT app certs into `app/assets/certs/`.
