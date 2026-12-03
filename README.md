# Smart Access Control System

An IoT smart door lock built on an **ESP32 DevKit C V4**. You can open it with an **RFID card**, a **4-digit keypad PIN**, the **Flutter companion app**, or a **push button** on the inside of the door. A **flame sensor** unlocks the door automatically so people can get out during a fire.

The ESP32 and the app talk over **MQTT** (a local Mosquitto broker by default, AWS IoT Core as an option). Users, lock state, settings and history are stored in **Supabase** (PostgreSQL, Auth and Realtime).

> 📘 **Full write-up:** [docs/DOCUMENTATION.md](docs/DOCUMENTATION.md) covers objectives, wiring, procedures, testing and troubleshooting.
> 📐 **System contract:** [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) is the source of truth for GPIO pins, MQTT topics, JSON payloads and SQL tables.

---

## Features

- **Multiple ways to unlock:** RFID card (RC522), 4×4 keypad PIN, remote unlock from the app, and a local override button.
- **Access mode:** the admin chooses **RFID only**, **Keypad only**, **RFID or PIN** (either one), or **RFID + PIN** (tap the card, then type that user's PIN).
- **Card enrollment from the door:** tap **Scan Card** in the app, tap the new card on the reader, and its UID fills in automatically.
- **Auto-relock** 10 seconds after the door opens.
- **Fire-safety unlock:** the flame sensor triggers an interrupt and a dedicated FreeRTOS task. The door opens even while Wi-Fi or MQTT is down, the app shows a fire alert, and lock commands are refused until the fire clears.
- **Live status and history:** lock state, the last user and the access log update in real time through Supabase Realtime.
- **Works offline for existing users:** the user list is synced as a retained MQTT message and cached in the ESP32's NVS, so registered cards and PINs keep working without the network.
- **Local feedback:** an RGB LED and a buzzer signal granted, denied, enrollment, disconnected and fire states.

## Architecture

```text
 ┌──────────────────────┐   MQTT 1883    ┌──────────────────────┐   MQTT 1883 / WS 9001   ┌──────────────────────┐
 │   ESP32 Door Unit     │ ◄────────────► │  Mosquitto broker     │ ◄─────────────────────► │  Flutter app (admin)  │
 │ RFID · Keypad · Servo │                │  (laptop on hotspot)  │                         │ Android / Win / Web   │
 │ Button · Flame · LED  │                └──────────────────────┘                         └──────────┬───────────┘
 └──────────────────────┘          (optional: AWS IoT Core, MQTT over TLS 8883)                       │ HTTPS
                                                                                                       ▼
                                                                                           ┌──────────────────────┐
                                                                                           │       Supabase        │
                                                                                           │ Auth · Postgres · RT  │
                                                                                           └──────────────────────┘
```

- The ESP32 only talks MQTT. It publishes state and alerts, and it receives commands, the user list and the access mode.
- The **app** is the bridge to Supabase. It writes `device_state`, `access_logs` and `fire_alerts`, and it publishes the retained `users` and `config` messages after every change.

| Layer | Technology |
| :--- | :--- |
| Microcontroller | ESP32 DevKit C V4, Arduino framework, PlatformIO |
| Firmware libraries | PubSubClient, ArduinoJson, ESP32Servo, MFRC522, LiquidCrystal_I2C |
| Messaging | Eclipse Mosquitto (default) · AWS IoT Core (optional) |
| Backend | Supabase: PostgreSQL, Row Level Security, Auth, Realtime |
| App | Flutter (`supabase_flutter`, `mqtt_client`) |

## Hardware

| Component | ESP32 GPIO |
| :--- | :--- |
| SG90 servo (latch) | `13` (external 5 V, shared GND) |
| Push button | `16` |
| Passive buzzer | `17` (TX2) |
| RGB LED (R / G / B) | `25` / `26` / `27` |
| Flame sensor (DO) | `15` (VCC on 3.3 V, AO unused) |
| RC522 RFID (SCK / MISO / MOSI / SS / RST) | `18` / `19` / `23` / `5` / tied to 3V3 (**3.3 V only**) |
| I2C LCD 16×2 (SDA / SCL) | `21` / `22` (VCC on **external 5 V**, through an I2C level shifter) |
| 4×4 keypad rows / columns | `32, 33, 14, 4` / `34, 35, 36, 39` (10 kΩ pull-ups) |

See [docs/ARCHITECTURE.md §2](docs/ARCHITECTURE.md#2-esp32-devkit-c-v4-pinout-map) for the full wiring notes.

## Repository Structure

```text
capstone/
├── codebase/   # ESP32 firmware (PlatformIO): src/main.cpp, src/hw_test.cpp, secrets.example.h
├── app/        # Flutter companion app (Supabase + MQTT)
├── broker/     # Mosquitto config + Windows setup script
├── supabase/   # schema.sql, migrations/, setup guide
├── cloud/      # Optional AWS IoT Core policies and setup guide
├── docs/       # ARCHITECTURE.md (contract) and DOCUMENTATION.md (full write-up)
└── AGENTS.md   # Guidelines for AI coding assistants
```

## Quick Start

**Prerequisites:** VS Code with PlatformIO, the Flutter SDK, Eclipse Mosquitto, a Supabase account, and a **2.4 GHz** hotspot (Windows Mobile Hotspot puts the laptop at `192.168.137.1`).

1. **Broker:** install Mosquitto, then run this in PowerShell as Administrator:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\broker\setup-mosquitto.ps1
   ```
2. **Supabase:** create a project, run [`supabase/schema.sql`](supabase/schema.sql) in the SQL Editor, and add an admin user under **Authentication → Users**. Details: [supabase/README.md](supabase/README.md).
3. **Firmware:** copy `codebase/secrets.example.h` to `codebase/secrets.h`, fill in your Wi-Fi details and `MOSQUITTO_HOST`, then:
   ```bash
   cd codebase
   pio run -e hwtest -t upload -t monitor   # optional: check the LED, RFID, keypad and LCD wiring first
   pio run -t upload -t monitor
   ```
4. **App:** copy `app/env.example.json` to `app/env.json` and add your Supabase URL and publishable key, then:
   ```bash
   cd app
   flutter pub get
   flutter run --dart-define-from-file=env.json                # phone on the same hotspot
   flutter run -d chrome --dart-define-from-file=env.json      # or Chrome on the laptop (WebSockets 9001)
   ```
   Details and every `--dart-define` option: [app/README.md](app/README.md) and [DOCUMENTATION.md §14](docs/DOCUMENTATION.md#14-setup-and-installation-procedure).

### Optional: AWS IoT Core

Follow [cloud/README.md](cloud/README.md), then build the firmware with `pio run -e esp32dev-aws` and run the app with `--dart-define=MQTT_BROKER=aws --dart-define=AWS_IOT_ENDPOINT=...`. The topics and payloads are the same as with Mosquitto. Flutter Web cannot use AWS (TLS on port 8883).

## MQTT Topics

Every topic starts with `devices/Capstone-Device/`.

| Topic | Direction | Retained | Purpose |
| :--- | :--- | :---: | :--- |
| `data` | ESP32 → App | ✓ | Lock state changes |
| `alerts` | ESP32 → App | | Access denied, fire alert / cleared |
| `enroll/result` | ESP32 → App | | Captured RFID UID or timeout |
| `commands` | App → ESP32 | | `lock` / `unlock` / `enroll` |
| `users` | App → ESP32 | ✓ | Full allowed-users list |
| `config` | App → ESP32 | ✓ | Access mode |

Payload examples: [docs/ARCHITECTURE.md §4](docs/ARCHITECTURE.md#4-mqtt-topics--json-payloads-mosquitto-or-aws-iot-core).

## Testing

```bash
# from the repo root
(cd codebase && pio run)                                 # firmware builds
(cd app && flutter analyze && flutter test)              # app lints + unit tests
```

The functional test cases are in [DOCUMENTATION.md §15](docs/DOCUMENTATION.md#15-testing-procedure).

## Security Notes

- Never commit `codebase/secrets.h`, `app/env.json`, or any `*.pem.key` / `*.pem.crt` file. They are git-ignored.
- The app uses only the Supabase **publishable/anon** key. Never put the `service_role` key in the app or the firmware.
- The local Mosquitto broker allows anonymous access and is meant for a private hotspot only. Do not expose it to the internet.
- This is a prototype. PINs are stored in plain text, and the SG90 servo and IR flame sensor are for demonstration, not certified hardware.

## Team

**Authors:** Cliff Edward E. Alsonado · Benideck J. Longakit · Tweetie M. Zapanta

| Role | Owns | Primary directory |
| :--- | :--- | :--- |
| Hardware & Local UI | Servo lock, RGB LED, buzzer, override button, auto-relock, flame sensor | `codebase/` |
| App Development | Flutter UI, Supabase Auth/SQL, MQTT control | `app/` |
| Cloud & Security | RC522 RFID, 4×4 keypad, broker / AWS IoT Core, SQL RLS | `broker/`, `cloud/`, `supabase/`, `codebase/` |
