# System Architecture & Team Contract (AWS IoT Core + Supabase)

This document is the single source of truth shared across **Firmware (`codebase/`)**, **App (`app/`)**, **AWS IoT Core (`cloud/`)**, and **Supabase (`supabase/`)**.

---

## 1. Zero-Lambda Integration Design

* **AWS IoT Core (MQTT over TLS, port `8883`):** Handles all real-time messaging between the ESP32 and the Flutter mobile/desktop app using X.509 certificates.
  * **ESP32 Thing:** `BEC039-Capstone-Thing-Alsonado` (existing device certificate).
  * **Flutter App Client:** `BEC039-Capstone-App-Client` (2nd certificate created in AWS IoT Core with the policy in `cloud/iot_core/app_policy.json`).
* **Supabase (PostgreSQL + Auth + Realtime):**
  * `Supabase Auth`: Admin login in the Flutter app.
  * `PostgreSQL` (`allowed_users`, `device_state`, `access_logs`): Relational SQL storage with Row Level Security (`RLS`) and Realtime streams.
* **How ESP32 stays in sync without Lambda:**
  * Whenever the Flutter app adds or deletes a user in Supabase `allowed_users`, it also publishes the full `users` JSON list to `devices/BEC039-Capstone-Thing-Alsonado/users` with **`retain = true`**.
  * AWS IoT Core retains the latest message on that topic, so whenever the ESP32 boots or reconnects and subscribes to `.../users`, it automatically receives the latest user list and caches it in flash (`Preferences` / NVS) for offline RFID & PIN access.

> [!NOTE]
> Direct X.509 TLS MQTT connections on port `8883` work on **Android, iOS, Windows, and macOS** builds of Flutter (`mqtt_client`). They do **not** work in a browser (`flutter run -d chrome`) because browsers restrict raw TLS sockets and require WebSockets + IAM/Cognito auth.

---

## 2. ESP32 DevKit C V4 Pinout Map

> [!IMPORTANT]
> - **RC522 MUST connect to 3.3V** (5V will damage the module).
> - **SG90 Servo MUST use an external 5V power supply** with **GND tied to ESP32 GND** to prevent Wi-Fi/TLS brownout resets.
> - **GPIO 34, 35, 36, 39 are input-only and have NO internal pull-up resistors.** Add a **10 kΩ pull-up resistor to 3.3V** on each keypad column pin (`34, 35, 36, 39`).
> - Do **not** use GPIO `6–11` (flash) or `12` (boot voltage strapping).

| Component | Signal | ESP32 GPIO | Notes |
| :--- | :--- | :--- | :--- |
| **SG90 Servo** | `PWM` | `13` | `5V` from external supply, shared `GND` |
| **Push Button** | `IN` | `16` | Wired to `GND`, uses `INPUT_PULLUP` |
| **Active Buzzer** | `OUT` | `17` | 3.3V signal (use transistor if high current) |
| **RGB LED (Common Cathode)** | `R / G / B` | `25 / 26 / 27` | 330Ω resistor per color leg to `GND` |
| **RC522 RFID (SPI)** | `SCK` | `18` | Standard VSPI SCK |
| **RC522 RFID (SPI)** | `MISO` | `19` | Standard VSPI MISO |
| **RC522 RFID (SPI)** | `MOSI` | `23` | Standard VSPI MOSI |
| **RC522 RFID (SPI)** | `SDA (SS)` | `5` | Chip select |
| **RC522 RFID (SPI)** | `RST` | `22` | Reset |
| **4×4 Keypad (Rows)** | `R1..R4` | `32, 33, 14, 4` | Configured as `OUTPUT` |
| **4×4 Keypad (Cols)** | `C1..C4` | `34, 35, 36, 39` | Configured as `INPUT` + **10 kΩ pull-up to 3.3V** |

*Alternative:* Adding a **PCF8574 I2C expander** for the keypad (`SDA=21`, `SCL=22`) removes the 4 external resistors and frees 6 GPIOs (move RC522 `RST` to `4`).

---

## 3. RGB LED & Buzzer State Table

| System State | RGB Color | Buzzer |
| :--- | :--- | :--- |
| **Locked (Idle)** | Off / Dim Red | Silent |
| **Access Granted / Unlocked** | Solid **Green** | Short double-chime |
| **Access Denied (Bad PIN/RFID)** | Flash **Red** (2s) | 1 long buzz (800ms) |
| **Enrollment Mode (Tap Card)** | Solid **Blue** | Short single beep on enter |
| **Wi-Fi / MQTT Disconnected** | Blinking **Yellow** (`R+G`) | Silent |

---

## 4. MQTT Topics & JSON Payloads (AWS IoT Core)

Base prefix: `devices/BEC039-Capstone-Thing-Alsonado`

| Direction | Topic | Retain | Payload Example | Purpose |
| :--- | :--- | :---: | :--- | :--- |
| ESP32 → App | `.../data` | Yes | `{"state":"UNLOCKED","method":"RFID","user":"Cliff","uid":"A1B2C3D4"}` | Current lock state & granted access event |
| ESP32 → App | `.../alerts` | No | `{"event":"ACCESS_DENIED","method":"KEYPAD","detail":"WRONG_PIN"}` | Security alerts (invalid PIN / unknown card) |
| ESP32 → App | `.../enroll/result` | No | `{"status":"CAPTURED","uid":"A1B2C3D4"}` | Reports tapped RFID UID during Enrollment Mode |
| App → ESP32 | `.../commands` | No | `{"command":"unlock","source":"APP","actor":"admin@example.com"}` | `lock`, `unlock`, or `enroll` commands |
| App → ESP32 | `.../users` | **Yes** | `{"users":[{"userId":"uuid","name":"Cliff","pin":"1234","rfidUid":"A1B2C3D4"}]}` | Full `allowed_users` sync retained by AWS IoT Core |

---

## 5. End-to-End "Add User + Card Enrollment" Flow

1. Admin opens **Add User** in the Flutter app and taps **Scan Card**.
2. Flutter publishes `{"command":"enroll","source":"APP"}` to `.../commands` while listening on `.../enroll/result`.
3. ESP32 enters **Enrollment Mode** (RGB LED turns **Blue**) for 30 seconds.
4. User taps the new RFID card on the RC522 → ESP32 publishes `{"status":"CAPTURED","uid":"A1B2C3D4"}` to `.../enroll/result`.
5. Flutter auto-fills the **RFID UID** field.
6. Admin enters **Name** + **4-digit PIN** and taps **Save**.
7. Flutter inserts the row into Supabase `allowed_users` (PostgreSQL) and publishes the updated `users` array (`retain = true`) to `.../users`.
8. ESP32 immediately receives the updated list over MQTT and persists it to NVS flash.
