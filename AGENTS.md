# AGENTS.md — Project Guide for Coding Assistants

## Project Overview
Capstone smart door lock system using an **ESP32 DevKit C V4**, **Flutter** companion app, an **MQTT broker**, and **Supabase** (PostgreSQL, Auth, Realtime).

- **MQTT Broker:** **Local Mosquitto** (plain TCP `1883`, laptop on a local hotspot) is the default for testing. **AWS IoT Core** (MQTT over TLS `8883`) is optional, selected by build flag / `--dart-define`. Topics and payloads must stay identical for both.
  - Firmware: `pio run` (Mosquitto, `env:esp32dev`) or `pio run -e esp32dev-aws` (`USE_AWS_IOT=1`).
  - App: default Mosquitto; `--dart-define=MQTT_BROKER=aws` for AWS.
- **AWS Scope Constraint (when AWS is used):** Only **AWS IoT Core** is used in AWS (do **not** introduce AWS Lambda, DynamoDB, API Gateway, or Cognito).
- **Database & Auth:** **Supabase** (`supabase/schema.sql`, `supabase_flutter`).
- **Source of Truth:** Always check [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) before changing GPIO pins, MQTT topics, JSON payloads, or SQL columns.

---

## Repository Layout
- `codebase/` — PlatformIO ESP32 firmware (`src/main.cpp`, `platformio.ini`, `secrets.example.h`).
- `app/` — Flutter companion app (Android / iOS / Windows / Web). Web uses Mosquitto over WebSockets (`9001`); AWS TLS `8883` does not work on Flutter Web.
- `broker/` — Local Mosquitto config (`mosquitto.conf`: `1883` MQTT for ESP32/native app, `9001` WebSockets for Chrome).
- `cloud/` — AWS IoT Core policies (`cloud/iot_core/device_policy.json`, `cloud/iot_core/app_policy.json`) and setup guide. Thing: `Capstone-Device`, region `us-west-2`.
- `supabase/` — PostgreSQL tables, RLS policies, Realtime publication (`supabase/schema.sql`).
- `docs/` — Shared hardware pinout and protocol contracts.

---

## Security & Secrets Rules (Critical)
1. **Never** commit, print, or copy real credentials into tracked files:
   - `codebase/secrets.h`
   - `codebase/src/certificates/*.pem.key` or `*.pem.crt`
   - `app/assets/certs/*.pem.key` or `*.pem.crt` (only `AmazonRootCA1.pem` may be shared as a public CA)
   - Real Supabase project URLs / keys in gitignored `.env` files if added later.
2. When adding new config fields for firmware, always update `codebase/secrets.example.h` alongside `secrets.h`.

---

## Hardware & Firmware Rules (`codebase/`)
- **Target Board:** `esp32dev` (ESP32 DevKit C V4, Arduino framework via PlatformIO).
- **Wi-Fi:** Use `WiFi.begin(WIFI_SSID, WIFI_PASSWORD);` without a hardcoded channel number (`6` was Wokwi-only). ESP32 requires 2.4 GHz Wi-Fi.
- **Pinout Guardrails:**
  - `GPIO 34, 35, 36, 39` are input-only with **no internal pull-ups** (used for keypad columns with external 10 kΩ pull-ups to 3.3V).
  - Never use `GPIO 6–11` (SPI flash) or `GPIO 12` (boot strapping).
  - RC522 RFID is **3.3V only**; SG90 Servo uses **external 5V + common GND**.
  - I2C LCD uses **external 5V + common GND**, SDA `21` / SCL `22` through an I2C level shifter. RC522 `RST` is tied to 3V3 (soft reset), so GPIO 22 belongs to I2C. Only `loop()` may touch the LCD (never `fireTask`).
- **Single TLS Rule:** Keep only **one** MQTT network client (`WiFiClient` for Mosquitto, or `WiFiClientSecure` for AWS IoT Core). Do not open a second simultaneous HTTPS client on the ESP32; receive `allowed_users` updates over MQTT (`.../users` retained message) and cache in `Preferences` (NVS).
- **Non-blocking Loop:** Avoid long `delay()` calls in `loop()` so `client.loop()`, keypad scanning, RFID polling, button debouncing, and the 10-second auto-relock timer remain responsive.

---

## App & Database Rules (`app/` & `supabase/`)
- Keep Supabase table/column names in `snake_case` matching `supabase/schema.sql` (`allowed_users`, `device_state`, `access_logs`, `rfid_uid`, `device_id`, `last_method`, `last_user`).
- Any mutation to `allowed_users` in Flutter (`addUser`, `deleteUser`) must immediately publish the full `users` array to `devices/Capstone-Device/users` with `retain: true`.

---

## Build & Verification Commands
- **Firmware (from `codebase/`):** `pio run`
- **Flutter App (from `app/`):** `flutter pub get && flutter analyze && flutter test`
- **SQL Changes:** Validate against `supabase/schema.sql` and keep `supabase_realtime` publication and RLS policies in sync.
