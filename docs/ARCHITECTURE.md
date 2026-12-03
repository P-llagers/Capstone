# System Architecture & Team Contract (MQTT + Supabase)

This document is the single source of truth shared across **Firmware (`codebase/`)**, **App (`app/`)**, **AWS IoT Core (`cloud/`)**, and **Supabase (`supabase/`)**.

---

## 1. Zero-Lambda Integration Design

* **MQTT broker (choose one, same topics & payloads):**
  * **Local Mosquitto (default for testing):** plain TCP port `1883`, no certificates. Runs on the laptop; the laptop, phone and ESP32 join the same local hotspot (2.4 GHz). With Windows Mobile Hotspot the laptop is always `192.168.137.1`.
    * Firmware: `MOSQUITTO_HOST` / `MOSQUITTO_PORT` in `codebase/secrets.h`, build `env:esp32dev`.
    * App: `--dart-define=MOSQUITTO_HOST=...` (default `192.168.137.1`; `localhost` on Flutter Web).
    * Flutter Web (Chrome) connects over **MQTT WebSockets on port `9001`**; ESP32 and native app builds use `1883`. Config: [broker/mosquitto.conf](../broker/mosquitto.conf).
  * **AWS IoT Core (optional):** described below. Firmware `env:esp32dev-aws`, app `--dart-define=MQTT_BROKER=aws`.
* **AWS IoT Core (optional; MQTT over TLS, port `8883`):** Handles all real-time messaging between the ESP32 and the Flutter mobile/desktop app using X.509 certificates.
  * **ESP32 Thing:** `Capstone-Device` (`THING_NAME`) — set once in `codebase/secrets.h` (`THING_NAME`), the app (`--dart-define=THING_NAME=...`) and `cloud/iot_core/app_policy.json`. Also used as `device_id` in Supabase.
  * **Flutter App Client:** `Capstone-App` (2nd certificate, see `cloud/iot_core/app_policy.json`; `--dart-define=MQTT_CLIENT_ID=...`).
  * **Setup guide:** [cloud/README.md](../cloud/README.md) (Thing, certificates, policies — no Rules needed).
* **Supabase (PostgreSQL + Auth + Realtime):**
  * `Supabase Auth`: Admin login in the Flutter app.
  * `PostgreSQL` (`allowed_users`, `device_state`, `device_settings`, `access_logs`, `fire_alerts`): Relational SQL with RLS and Realtime streams.
* **Retained user sync:** Flutter publishes the full `allowed_users` list to `.../users` with `retain = true` after every add/delete, so the ESP32 always receives the current list on boot/reconnect and caches it in NVS.
* **Retained config sync:** Flutter publishes the access mode to `.../config` with `retain = true` after every change (same pattern); the ESP32 caches it in NVS.

> [!NOTE]
> Direct X.509 TLS MQTT on port `8883` works on **Android, iOS, Windows, and macOS**. It does **not** work in Flutter Web; use Mosquitto (WebSockets `9001`) for Chrome.

---

## 2. ESP32 DevKit C V4 Pinout Map

> [!IMPORTANT]
> - **RC522 MUST connect to 3.3V** (5V will damage the module).
> - **SG90 Servo MUST use an external 5V supply** with a **shared GND** to prevent brownout resets.
> - **GPIO 34, 35, 36, 39 are input-only with NO internal pull-ups.** Add a **10 kΩ pull-up to 3.3V** on each keypad column.
> - Do **not** use GPIO `6–11` (flash) or `12` (boot strapping).
> - **I2C LCD runs on the external 5V supply** (shared GND). Its PCF8574 backpack pulls SDA/SCL up to 5V, and ESP32 pins are **not 5V-tolerant**: put a **bidirectional I2C level shifter** (BSS138 type, HV = 5V, LV = 3V3) between the LCD and GPIO 21/22.
> - **RC522 `RST` is tied to 3V3** (firmware does a soft reset), so GPIO 22 is free for I2C SCL.

| Component | Signal | ESP32 GPIO | Notes |
| :--- | :--- | :--- | :--- |
| **SG90 Servo** | `PWM` | `13` | External 5V supply, shared GND |
| **Push Button** | `IN` | `16` | Wired to GND, `INPUT_PULLUP` |
| **Active Buzzer** | `OUT` | `17` | 3.3V signal |
| **RGB LED — Red** | `R` | `25` | 330 Ω in series (GPIO → resistor → LED pin) |
| **RGB LED — Green** | `G` | `26` | 330 Ω in series (GPIO → resistor → LED pin) |
| **RGB LED — Blue** | `B` | `27` | 330 Ω in series (GPIO → resistor → LED pin) |
| **RGB LED — common** | `GND` | `GND` | Common-cathode LED (HIGH = on) |
| **Flame Sensor** | `VCC` | `3V3` | **3.3V only**, so DO never drives 5V into the ESP32 |
| **Flame Sensor** | `GND` | `GND` | |
| **Flame Sensor** | `DO` | `15` | Active-LOW (LOW = fire detected). `INPUT_PULLUP`, so an unplugged sensor reads "no fire". **Falling-edge interrupt.** Threshold set by the module's potentiometer. |
| **Flame Sensor** | `AO` | — | **Not connected.** All ADC1 pins (32–39) are used by the keypad, and ADC2 does not work while Wi-Fi is on. |
| **RC522 RFID** | `SCK` | `18` | VSPI SCK |
| **RC522 RFID** | `MISO` | `19` | VSPI MISO |
| **RC522 RFID** | `MOSI` | `23` | VSPI MOSI |
| **RC522 RFID** | `SDA (SS)` | `5` | Chip select |
| **RC522 RFID** | `RST` | `3V3` | Tied high, not a GPIO. Firmware uses soft reset (`MFRC522::UNUSED_PIN`). |
| **I2C LCD (16×2)** | `VCC` | ext. `5V` | External 5V supply (same one as the servo), **not** the ESP32's 3V3 |
| **I2C LCD (16×2)** | `GND` | `GND` | Common GND with the ESP32 and external supply |
| **I2C LCD (16×2)** | `SDA` | `21` | Via level shifter. Address auto-detected (`0x27` or `0x3F`) |
| **I2C LCD (16×2)** | `SCL` | `22` | Via level shifter |
| **4×4 Keypad** | Rows `R1..R4` | `32, 33, 14, 4` | `OUTPUT` |
| **4×4 Keypad** | Cols `C1..C4` | `34, 35, 36, 39` | `INPUT` + 10 kΩ pull-up to 3.3V |

---

## 3. RGB LED, Buzzer & LCD State Table

| System State | RGB Color | Buzzer | LCD (16×2) |
| :--- | :--- | :--- | :--- |
| **Locked (Idle)** | Off | Silent | `LOCKED` / `Card or PIN` (or `Tap your card` / `Enter your PIN` / `Card, then PIN` per access mode) |
| **Card accepted, waiting for PIN** (`RFID_AND_PIN` only) | — | One click | `Card OK` / `Enter PIN Ns` (15 s), or `PIN timed out` / `Tap card again` |
| **Typing a PIN** | — | Click per key | `PIN: ***` / `#=OK  *=Clear` (digits never shown) |
| **Access Granted / Unlocked** | Solid **Green** | Unlock jingle (opening riff of *Megalovania*, ~3.5 s, non-blocking) | `Access granted` / `Welcome <name>` (2.5 s), then `UNLOCKED` / `Relock in Ns` |
| **Access Denied (Bad PIN / RFID)** | Flash **Red** (2 s) | 1 long low tone (800 ms) | `ACCESS DENIED` / `Wrong PIN`, `Unknown card`, `Cards disabled`, `Keypad disabled` or `Tap card first` |
| **Enrollment Mode (Tap Card)** | Solid **Blue** | — | `Enroll: tap card` / `Ns left`, then `Card captured` / `<UID>` |
| **Wi-Fi / MQTT Disconnected** | Blinking **Yellow** | Silent | `Connecting...` / `Wi-Fi` or `MQTT broker` |
| **🔥 Fire Alert (Flame Sensor)** | Blinking **Red** rapidly | 3-pulse burst every 1 s | `!! FIRE ALERT !!` / `Door unlocked` |

The LCD is driven only from `loop()` (never from `fireTask`), so the fire screen appears within ~100 ms of the alert, or within ~1 s while MQTT is reconnecting. If no LCD answers on I2C at boot, the firmware runs without it.

---

## 4. MQTT Topics & JSON Payloads (Mosquitto or AWS IoT Core)

Base prefix: `devices/Capstone-Device`

| Direction | Topic | Retain | Payload Example | Purpose |
| :--- | :--- | :---: | :--- | :--- |
| ESP32 → App | `.../data` | Yes | `{"state":"UNLOCKED","method":"RFID","user":"Cliff"}` | Lock state changes |
| ESP32 → App | `.../alerts` | No | `{"event":"ACCESS_DENIED","method":"KEYPAD","detail":"WRONG_PIN"}` | Security alerts |
| ESP32 → App | `.../alerts` | No | `{"event":"FIRE_ALERT","method":"FLAME_SENSOR","detail":"Fire detected — door unlocked for evacuation"}` | 🔥 Fire alert |
| ESP32 → App | `.../alerts` | No | `{"event":"FIRE_CLEARED","method":"FLAME_SENSOR","detail":"No fire detected — door will auto-relock"}` | 🔥 Fire cleared |
| ESP32 → App | `.../enroll/result` | No | `{"status":"CAPTURED","uid":"A1B2C3D4"}` | RFID UID captured in Enrollment Mode |
| ESP32 → App | `.../enroll/result` | No | `{"status":"TIMEOUT"}` | No card tapped within 30 s |
| ESP32 → App | `.../alerts` | No | `{"event":"ACCESS_DENIED","method":"RFID","detail":"UNKNOWN_CARD"}` | Card not in allowed users |
| ESP32 → App | `.../alerts` | No | `{"event":"ACCESS_DENIED","method":"RFID","detail":"METHOD_DISABLED"}` | Credential type turned off by access mode |
| ESP32 → App | `.../alerts` | No | `{"event":"ACCESS_DENIED","method":"KEYPAD","detail":"CARD_FIRST"}` | `RFID_AND_PIN`: PIN typed without tapping a card first |
| ESP32 → App | `.../alerts` | No | `{"event":"ACCESS_DENIED","method":"RFID_PIN","detail":"WRONG_PIN"}` | `RFID_AND_PIN`: PIN does not belong to the tapped card's owner |
| ESP32 → App | `.../data` | Yes | `{"state":"UNLOCKED","method":"RFID_PIN","user":"Cliff"}` | `RFID_AND_PIN`: card + matching PIN accepted |
| App → ESP32 | `.../commands` | No | `{"command":"unlock","source":"APP","actor":"admin@example.com"}` | `lock` / `unlock` / `enroll` |
| App → ESP32 | `.../users` | **Yes** | `{"users":[{"userId":"uuid","name":"Cliff","pin":"1234","rfidUid":"A1B2C3D4"}]}` | AllowedUsers sync |
| App → ESP32 | `.../config` | **Yes** | `{"accessMode":"BOTH"}` | `RFID_ONLY` / `KEYPAD_ONLY` / `BOTH` (either one opens the door) / `RFID_AND_PIN` (card, then that user's PIN within 15 s) |

---

## 5. Fire Alert Behaviour (Firmware Logic)

The flame sensor uses a **falling-edge interrupt** on GPIO 15. The ISR only wakes a dedicated FreeRTOS task (`fireTask`, priority 3, above `loop()`), which sets the servo target to UNLOCKED. All servo movement is done by `servoTask` (priority 2), which ramps the servo in 5° steps every 40 ms (90° in ~0.7 s) so the current spike of a full jump doesn't sag the shared 5V rail (stalled servo, garbled LCD); the LCD is re-initialised after every move. The door therefore opens even while `loop()` is blocked reconnecting to Wi-Fi/MQTT, and even before the first connection at boot. MQTT publishing stays in `loop()` (PubSubClient is not thread-safe), so fire events are sent as soon as MQTT is available.

1. **Flame sensor DO goes LOW** (interrupt; still LOW after a 50 ms glitch check):
   - Servo immediately moves to **UNLOCKED (90°)** — evacuation route.
   - RGB LED flashes **Red** rapidly (250 ms period).
   - Buzzer fires a 3-pulse burst every second.
   - App `lock` command is **rejected** while fire is active.
   - Auto-relock timer is **disabled**.
   - Publishes `FIRE_ALERT` to `.../alerts` and `UNLOCKED` (method `FLAME_SENSOR`) to `.../data`.
2. **Flame sensor DO stays HIGH for 5 s** (fire cleared — a flickering flame does not count as cleared):
   - Blinking and buzzer stop.
   - LED returns to **Green** (door still open).
   - Auto-relock re-enabled — door will re-lock 10 seconds after the clear.
   - Publishes `FIRE_CLEARED` to `.../alerts`.

> [!CAUTION]
> App `lock` commands are intentionally blocked while `fireAlertActive = true` in firmware. Only clearing the fire (or a hardware reset) allows locking again.

---

## 6. Supabase Table Summary

| Table | Key Columns | Purpose |
| :--- | :--- | :--- |
| `allowed_users` | `id`, `name`, `pin`, `rfid_uid` | Authorized RFID/PIN users |
| `device_state` | `device_id`, `state`, `last_method`, `last_user` | Current lock state |
| `device_settings` | `device_id`, `access_mode`, `updated_by` | Which credentials can open the door |
| `access_logs` | `device_id`, `event`, `method`, `user`, `detail` | All access and alert history |
| `fire_alerts` | `device_id`, `detected_at`, `cleared_at`, `acknowledged_at` | Active and historical fire events |

---

## 7. End-to-End "Add User + Card Enrollment" Flow

1. Admin opens **Add User** in the Flutter app and taps **Scan Card**.
2. Flutter publishes `{"command":"enroll"}` to `.../commands`; listens on `.../enroll/result`.
3. ESP32 enters **Enrollment Mode** (Blue LED) for 30 seconds.
4. Card tapped → ESP32 publishes `{"status":"CAPTURED","uid":"A1B2C3D4"}` to `.../enroll/result`.
5. Flutter auto-fills the **RFID UID** field.
6. Admin enters **Name** + **4-digit PIN** → taps **Save**.
7. Flutter `INSERT`s into Supabase `allowed_users` and publishes the updated list (`retain = true`) to `.../users`.
8. ESP32 receives the updated list and persists it to NVS.

**UID format:** uppercase hex, no separators (`A1B2C3D4`). The app and firmware both normalise typed UIDs (`a1 b2:c3` → `A1B2C3`).

**Keypad:** type the 4-digit PIN; it submits automatically on the 4th digit (or press `#`). `*` clears. A half-typed PIN is cleared after 10 s idle. `A`–`D` are unused.
