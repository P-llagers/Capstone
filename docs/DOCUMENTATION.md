# Smart Access Control System
### An IoT-Based Smart Door Lock with RFID, Keypad, Mobile App Control, and Fire-Safety Unlock

**Authors:**
- Cliff Edward E. Alsonado
- Benideck J. Longakit
- Tweetie M. Zapanta

---

## Table of Contents

1. [Introduction](#1-introduction)
2. [Objectives](#2-objectives)
3. [Scope and Limitations](#3-scope-and-limitations)
4. [System Overview](#4-system-overview)
5. [Technologies Used](#5-technologies-used)
6. [Hardware Components](#6-hardware-components)
7. [Wiring and Pin Assignment](#7-wiring-and-pin-assignment)
8. [System Architecture](#8-system-architecture)
9. [Firmware Design (ESP32)](#9-firmware-design-esp32)
10. [Communication Protocol (MQTT)](#10-communication-protocol-mqtt)
11. [Database Design (Supabase)](#11-database-design-supabase)
12. [Companion Mobile App (Flutter)](#12-companion-mobile-app-flutter)
13. [System Procedures (How It Works)](#13-system-procedures-how-it-works)
14. [Setup and Installation Procedure](#14-setup-and-installation-procedure)
15. [Testing Procedure](#15-testing-procedure)
16. [Troubleshooting](#16-troubleshooting)
17. [Security Considerations](#17-security-considerations)
18. [Alternative Cloud Broker (Optional)](#18-alternative-cloud-broker-optional)
19. [Future Improvements](#19-future-improvements)
20. [Repository Structure](#20-repository-structure)
21. [Glossary](#21-glossary)

---

## 1. Introduction

Traditional mechanical locks rely on physical keys that can be lost, copied, or shared without the owner's knowledge. They also leave no record of who entered and when, and they cannot be controlled remotely.

The **Smart Access Control System** replaces the mechanical key with an electronic door lock built around an **ESP32 microcontroller**. Authorized users can open the door in several ways:

- by tapping a registered **RFID card**,
- by typing a personal **4-digit PIN** on a keypad,
- by pressing **Unlock** in the **Flutter companion app**, or
- by pressing a **local push button** on the inside of the door.

An administrator manages the list of authorized users from the app, chooses which credentials are accepted, and sees the live lock state and an activity history. A **flame sensor** adds a life-safety feature: when fire is detected, the door unlocks automatically so occupants can evacuate, and the app shows a fire alert.

The ESP32 and the app talk to each other through an **MQTT broker** (Eclipse Mosquitto running on a laptop). User records, lock state, settings and logs are stored in **Supabase** (a hosted PostgreSQL database with built-in authentication and real-time updates).

---

## 2. Objectives

### 2.1 General Objective
To design and build a low-cost, network-connected smart door lock that supports multiple authentication methods, remote management, access logging, and automatic emergency unlocking.

### 2.2 Specific Objectives
1. Control a servo-driven door latch using an ESP32 DevKit C V4.
2. Authenticate users through **RFID cards (RC522)** and a **4×4 keypad PIN**.
3. Let administrators **lock/unlock the door remotely** from a Flutter app.
4. Let administrators **add and remove authorized users**, including capturing a new card's UID directly from the door reader ("card enrollment").
5. Let administrators choose the **access mode**: RFID only, keypad only, either one, or card **and** PIN (two-factor).
6. **Log** every unlock, lock, denied attempt, and fire event to a cloud database.
7. Automatically **unlock the door when a flame is detected** and alert the administrator.
8. Automatically **re-lock** the door 10 seconds after it is opened.
9. Keep the door usable for already-registered users even if the network is temporarily unavailable.

---

## 3. Scope and Limitations

### 3.1 Scope
- One door / one ESP32 device, identified as `Capstone-Device`.
- Admin-only app: only administrators sign in to the app; regular users interact with the door through RFID or keypad.
- Local network operation: the ESP32, the laptop running the MQTT broker, and the phone running the app are on the same Wi-Fi network or hotspot.
- Prototype-scale hardware (SG90 micro servo as the latch actuator).

### 3.2 Limitations
- **The ESP32 requires 2.4 GHz Wi-Fi.** 5 GHz-only networks are not supported.
- **Logging depends on the app being open.** The ESP32 publishes events over MQTT; it is the app that writes them into Supabase. Events that happen while no app is running update the door, but are not recorded in `access_logs`. If several app instances are open at once, an event may be logged more than once (the fire alert table is protected against duplicates; the general log is not).
- **The local broker is unauthenticated.** Mosquitto is configured with anonymous access for testing on a private hotspot. It must not be exposed to the internet.
- **PINs are stored and synchronized in plain text** (see [Security Considerations](#17-security-considerations)).
- **The SG90 servo is a demonstration actuator.** A real installation would use a solenoid lock or electric strike with a proper driver circuit.
- **The flame sensor is an IR flame detector**, not a certified smoke/fire alarm. It reacts to open flame within its line of sight and should be seen as a demonstration of the emergency-unlock behaviour.
- Flutter Web (Chrome) is supported for development via MQTT over WebSockets; the primary target is the Android app.

---

## 4. System Overview

```
 ┌─────────────────────────────┐        MQTT (TCP 1883)       ┌──────────────────────────┐
 │        ESP32 Door Unit       │ ◄──────────────────────────► │   Mosquitto MQTT Broker   │
 │                             │                              │   (laptop on hotspot)     │
 │  RC522 RFID   4×4 Keypad    │                              │   1883 = MQTT             │
 │  Push Button  Flame Sensor  │                              │   9001 = MQTT/WebSockets  │
 │  SG90 Servo   RGB LED       │                              └────────────┬─────────────┘
 │  Buzzer       NVS cache     │                                           │ MQTT
 └─────────────────────────────┘                                           │
                                                                           ▼
                                                              ┌──────────────────────────┐
                                                              │  Flutter Companion App    │
                                                              │  (Android / Windows /     │
                                                              │   Web)                    │
                                                              └────────────┬─────────────┘
                                                                           │ HTTPS + Realtime
                                                                           ▼
                                                              ┌──────────────────────────┐
                                                              │        Supabase           │
                                                              │  Auth · PostgreSQL ·      │
                                                              │  Realtime · RLS           │
                                                              └──────────────────────────┘
```

**Key design idea:** the ESP32 has only **one** network connection — the MQTT client. It never talks to the database directly. The app acts as the bridge:

- **Device → Database:** the ESP32 publishes an event → the app receives it → the app writes it to Supabase.
- **Database → Device:** the admin changes users or settings in the app → the app saves them to Supabase → the app publishes the new data to the ESP32 as a **retained** MQTT message.

Because the user list and the access mode are sent as retained messages, the broker hands the latest copy to the ESP32 every time it boots or reconnects. The ESP32 also stores them in its flash memory (NVS), so RFID and keypad access keep working after a reboot, even before the network comes back.

---

## 5. Technologies Used

### 5.1 Hardware Platform
| Technology | Purpose |
| :--- | :--- |
| **ESP32 DevKit C V4** (ESP32-WROOM-32) | Dual-core 240 MHz microcontroller with built-in 2.4 GHz Wi-Fi; runs the door-lock firmware. |
| **RC522 (MFRC522) RFID module** | Reads 13.56 MHz MIFARE cards and key fobs over SPI. |
| **4×4 matrix membrane keypad** | PIN entry. |
| **SG90 micro servo** | Moves the latch between locked (0°) and unlocked (90°). |
| **IR flame sensor module** (digital output) | Detects open flame; triggers emergency unlock. |
| **Common-cathode RGB LED** | Visual status indicator. |
| **Passive buzzer** | Audio feedback, unlock jingle and fire alarm (driven with PWM tones; set `BUZZER_PASSIVE 0` in `main.cpp` for an active buzzer). |
| **Tactile push button** | Inside-door manual lock/unlock override. |
| **16×2 I2C character LCD** (PCF8574 backpack) | Shows lock status, PIN entry, access results and fire alerts at the door. |

### 5.2 Firmware
| Technology | Purpose |
| :--- | :--- |
| **C++ / Arduino framework** | Firmware language and core API. |
| **PlatformIO** | Build system, dependency manager, flashing and serial monitor (`codebase/platformio.ini`). |
| **FreeRTOS** (built into ESP32 Arduino core) | Dedicated high-priority fire-safety task, mutex protecting the servo, ISR-to-task notification. |
| **PubSubClient** `^2.8` | MQTT client. |
| **ArduinoJson** `^7.4.3` | Parsing and building JSON payloads. |
| **ESP32Servo** `1.2.1` | PWM servo control. |
| **MFRC522** `^1.4.12` | RC522 RFID driver. |
| **LiquidCrystal_I2C** `^1.1.4` | 16×2 LCD over I2C (PCF8574 backpack). |
| **Preferences (NVS)** | Non-volatile storage of the user list and access mode. |

### 5.3 Messaging
| Technology | Purpose |
| :--- | :--- |
| **MQTT 3.1.1** | Lightweight publish/subscribe protocol between the ESP32 and the app. |
| **Eclipse Mosquitto** | MQTT broker running on the laptop. Listens on `1883` (MQTT) and `9001` (MQTT over WebSockets for the browser build). Persistence is on so retained messages survive a broker restart. |

### 5.4 Backend
| Technology | Purpose |
| :--- | :--- |
| **Supabase** | Hosted backend platform. |
| **PostgreSQL** | Relational database for users, device state, settings, logs and fire alerts. |
| **Supabase Auth** | Email/password sign-in for administrators. |
| **Row Level Security (RLS)** | Only signed-in (authenticated) users can read or change any table. |
| **Supabase Realtime** | Pushes table changes to the app instantly, so the dashboard updates without refreshing. |

### 5.5 Companion App
| Technology | Purpose |
| :--- | :--- |
| **Flutter** (Dart SDK ≥ 3.3) with **Material 3** | Cross-platform UI (Android, iOS, Windows, Web). |
| **supabase_flutter** `^2.8.0` | Auth, database queries, real-time streams. |
| **mqtt_client** `^10.5.1` | MQTT over TCP (mobile/desktop) and over WebSockets (web). |
| **flutter_test** / **flutter_lints** | Unit tests and static analysis. |

### 5.6 Development Tools
- **Visual Studio Code** with the PlatformIO and Flutter extensions
- **Git** for version control
- **Windows PowerShell** (broker setup script `broker/setup-mosquitto.ps1`)
- **Windows Mobile Hotspot** (laptop always at `192.168.137.1`) or a phone hotspot
- **Supabase Dashboard** (SQL Editor, Authentication)

---

## 6. Hardware Components

### 6.1 Bill of Materials

| Qty | Component | Notes |
| :---: | :--- | :--- |
| 1 | ESP32 DevKit C V4 | Main controller |
| 1 | RC522 RFID reader + cards/fobs | **3.3 V only** |
| 1 | 4×4 membrane keypad | |
| 1 | SG90 micro servo | Powered from an **external 5 V** supply |
| 1 | IR flame sensor module (4-pin: VCC, GND, DO, AO) | Uses DO only (active-LOW digital output); AO unused |
| 1 | RGB LED, common cathode | |
| 3 | 330 Ω resistors | One per LED colour |
| 4 | 10 kΩ resistors | Pull-ups for keypad columns |
| 1 | Passive buzzer | + to GPIO 17, – to GND |
| 1 | Tactile push button | |
| 1 | 16×2 LCD with I2C (PCF8574) backpack | 4-pin: GND, VCC, SDA, SCL. Powered from the external 5 V |
| 1 | Bidirectional I2C logic level shifter (BSS138, 4-channel) | Between the 5 V LCD and the 3.3 V ESP32 |
| 1 | 5 V power supply (≥ 1 A) | For the servo and LCD |
| — | Breadboard, jumper wires, USB cable | |

### 6.2 Electrical Rules
- **RC522 must be powered from 3.3 V.** 5 V will damage the module.
- **The servo must have its own 5 V supply**, with its GND tied to the ESP32 GND. Powering the servo from the ESP32 causes voltage drops and random resets (brownouts).
- **GPIO 34, 35, 36 and 39 are input-only and have no internal pull-up resistors.** Each keypad column needs an external 10 kΩ pull-up to 3.3 V.
- **Do not use GPIO 6–11** (connected to the on-board flash) or **GPIO 12** (boot strapping pin).
- **The LCD runs on the external 5 V supply**, not the ESP32's 3V3 (the backlight draws more current than the ESP32 regulator should supply). Its I2C backpack pulls SDA/SCL up to 5 V, and **ESP32 pins are not 5 V-tolerant**, so SDA/SCL go through a bidirectional level shifter (HV side = 5 V, LV side = ESP32 3V3).
- **The flame sensor's VCC goes to 3.3 V**, so its DO output never exceeds 3.3 V.
- **RC522 RST is tied to 3.3 V.** The firmware resets the chip in software, which frees GPIO 22 for the LCD's SCL.

---

## 7. Wiring and Pin Assignment

| Component | Signal | ESP32 GPIO | Notes |
| :--- | :--- | :---: | :--- |
| SG90 Servo | PWM | **13** | External 5 V, shared GND |
| Push Button | IN | **16** | Other leg to GND; `INPUT_PULLUP` |
| Active Buzzer | OUT | **17** | |
| RGB LED — Red | R | **25** | Through 330 Ω |
| RGB LED — Green | G | **26** | Through 330 Ω |
| RGB LED — Blue | B | **27** | Through 330 Ω |
| RGB LED — Common | GND | GND | Common cathode (HIGH = on) |
| Flame Sensor | VCC / GND | 3V3 / GND | **3.3 V only**, so DO never drives 5 V into the ESP32 |
| Flame Sensor | DO | **15** | Active-LOW; falling-edge interrupt; `INPUT_PULLUP` so an unplugged sensor reads "no fire". Trigger threshold set with the module's potentiometer |
| Flame Sensor | AO | — | Not connected (ADC1 pins are used by the keypad; ADC2 does not work with Wi-Fi on) |
| RC522 | SCK | **18** | VSPI |
| RC522 | MISO | **19** | VSPI |
| RC522 | MOSI | **23** | VSPI |
| RC522 | SDA (SS) | **5** | Chip select |
| RC522 | RST | 3V3 | Tied high; firmware uses soft reset |
| RC522 | 3.3V / GND | 3V3 / GND | |
| Keypad | Rows R1–R4 | **32, 33, 14, 4** | Outputs |
| Keypad | Columns C1–C4 | **34, 35, 36, 39** | Inputs + 10 kΩ pull-up to 3.3 V |
| I2C LCD | VCC / GND | ext. 5 V / GND | External 5 V supply; GND shared with ESP32 |
| I2C LCD | SDA | **21** | Through level shifter; address auto-detected (`0x27` or `0x3F`) |
| I2C LCD | SCL | **22** | Through level shifter |

Keypad layout:

```
 ┌───┬───┬───┬───┐
 │ 1 │ 2 │ 3 │ A │
 ├───┼───┼───┼───┤
 │ 4 │ 5 │ 6 │ B │
 ├───┼───┼───┼───┤
 │ 7 │ 8 │ 9 │ C │
 ├───┼───┼───┼───┤
 │ * │ 0 │ # │ D │
 └───┴───┴───┴───┘
   * = clear   # = submit   A–D = unused
```

---

## 8. System Architecture

### 8.1 Layers

| Layer | Component | Responsibility |
| :--- | :--- | :--- |
| **Perception / Device** | ESP32 + sensors + actuators | Reads cards, PINs, button and flame sensor; drives servo, LED and buzzer; decides whether to grant access. |
| **Network** | Wi-Fi + Mosquitto MQTT | Carries commands, events, user lists and settings between the device and the app. |
| **Data** | Supabase (PostgreSQL, Auth, Realtime) | Stores users, state, settings, logs and fire alerts; authenticates admins; streams changes. |
| **Application** | Flutter app | Admin dashboard, remote control, user management, bridge between MQTT and the database. |

### 8.2 Design Decisions

1. **Access decisions are made on the device.** The ESP32 checks cards and PINs against its own cached list. This makes unlocking fast and lets it work during network outages.
2. **One network client on the ESP32.** The ESP32 uses a single MQTT connection and never opens a separate HTTPS connection to the database. This saves memory on the microcontroller and keeps the firmware simple.
3. **Retained messages for configuration.** The user list and the access mode are published with the MQTT *retain* flag, so the device always receives the latest values right after it connects.
4. **Supabase is the source of truth for users.** The app writes to the database first, then pushes the full, fresh list to the device.
5. **Fire safety runs independently.** Fire handling is a separate FreeRTOS task triggered by a hardware interrupt, so it works even while the main loop is stuck reconnecting to Wi-Fi or MQTT, and even during boot.

---

## 9. Firmware Design (ESP32)

Source: `codebase/src/main.cpp`.

### 9.1 Start-up Sequence (`setup()`)
1. Start the serial console at **115200 baud**.
2. Configure GPIO: button and flame sensor as `INPUT_PULLUP`; LED and buzzer as outputs; everything off. Start I2C (SDA 21, SCL 22), look for the LCD at `0x27` / `0x3F`, and show "Starting..." (the firmware carries on without a display if none is found).
3. Create the **lock mutex** that protects the servo and lock state.
4. Attach the servo (50 Hz, 500–2400 µs pulse), move it to **LOCKED (0°)**, and start the **servo task** (priority 2). From then on every lock/unlock only sets a target angle; the servo task ramps there in 5° steps every 40 ms (90° in about 0.7 s). Ramping avoids the current spike of a full 90° jump, which can sag the shared 5 V supply, stall the servo and garble the LCD. The LCD is re-initialised after each move as a safety net.
5. Start the **fire task** (priority 3, higher than the main loop) and attach the **falling-edge interrupt** on the flame sensor pin. This happens *before* Wi-Fi, so a fire during boot still opens the door.
6. Configure the keypad (rows HIGH, columns as inputs).
7. Initialise SPI and the RC522 reader at maximum antenna gain; print its version register.
8. Load the **access mode** and **allowed users** from NVS flash.
9. Connect to **Wi-Fi** (yellow LED blinks while connecting). Every 20 seconds without success it prints the reason and a list of visible networks to help spot SSID or band problems.
10. Connect to the **MQTT broker** and subscribe to `commands`, `users` and `config`.
11. Publish the initial **LOCKED** state (retained), unless a fire has already opened the door.

### 9.2 Main Loop (`loop()`)
The loop is **non-blocking** (no long delays), so all inputs stay responsive:

1. Reconnect to MQTT if the connection dropped.
2. Process incoming MQTT messages (`client.loop()`).
3. Publish any pending fire events produced by the fire task.
4. If no fire is active:
   - read the push button (50 ms debounce),
   - poll the RFID reader,
   - scan the keypad (30 ms debounce),
   - check the 30-second enrollment timeout,
   - check the 10-second auto-relock timer.

### 9.3 Lock Control
- `applyLockState()` moves the servo while holding the mutex. **Locking is refused while a fire alert is active**, and this check happens under the same mutex the fire task uses, so a lock command can never override an evacuation unlock.
- `unlock()` → servo 90°, green LED, double chime, publish `UNLOCKED`.
- `lock()` → servo 0°, LED off, publish `LOCKED`.
- **Auto-relock:** 10 seconds after any unlock, the door locks itself (method `AUTO_RELOCK`, user `System`). Auto-relock is disabled during a fire.

### 9.4 RFID Handling
1. When a card is detected, its UID is read and converted to **uppercase hex without separators** (e.g. `A1B2C3D4`).
2. The same card held on the reader is ignored for 2 seconds to avoid repeated triggers.
3. If **enrollment mode** is active, the UID is sent to the app instead of being checked.
4. Otherwise, if the access mode disallows RFID → **denied** (`METHOD_DISABLED`).
5. If the UID matches no allowed user → **denied** (`UNKNOWN_CARD`).
6. In `RFID_AND_PIN` mode, a known card does **not** unlock yet: the LCD shows `Card OK` / `Enter PIN`, and the card owner has **15 seconds** to type their PIN (see 9.5). In every other mode the door **unlocks** (method `RFID`).

### 9.5 Keypad Handling
- Each key press gives a short click from the buzzer.
- Digits are collected; the PIN is **submitted automatically on the 4th digit** (or with `#`).
- `*` clears the entry. A half-typed PIN is cleared after **10 seconds of inactivity**.
- The PIN itself is never printed to the serial console — only the number of digits.
- If the access mode disallows the keypad → **denied** (`METHOD_DISABLED`). If the PIN matches a user → **unlock**; otherwise → **denied** (`WRONG_PIN`).
- In `RFID_AND_PIN` mode the PIN is checked against the **tapped card's owner only**: match → **unlock** (method `RFID_PIN`); mismatch → **denied** (method `RFID_PIN`, `WRONG_PIN`); no card tapped first → **denied** (`CARD_FIRST`). Either way the card must be tapped again for the next try. If no PIN arrives within 15 s, the LCD shows `PIN timed out` and the card is forgotten.

### 9.6 Push Button
A press toggles the door: locked → unlocked, unlocked → locked (method `BUTTON`, user `Local`). The button is not affected by the access mode.

### 9.7 Access Mode
| Mode | App label | Card alone | PIN alone | Card + PIN | App / Button |
| :--- | :--- | :---: | :---: | :---: | :---: |
| `BOTH` (default) | RFID or PIN | ✅ | ✅ | — | ✅ |
| `RFID_ONLY` | RFID only | ✅ | ❌ | — | ✅ |
| `KEYPAD_ONLY` | Keypad only | ❌ | ✅ | — | ✅ |
| `RFID_AND_PIN` | RFID + PIN | ❌ | ❌ | ✅ | ✅ |

`BOTH` means *either* credential; the name is kept so existing databases and devices stay valid. In `RFID_AND_PIN` mode a user without a registered card cannot enter with the keypad.

The mode is received on the retained `config` topic and saved to NVS. Flash is only written when the value actually changes.

### 9.8 Fire Safety Logic
1. The flame sensor output goes **LOW** → the interrupt wakes the **fire task**. (The task also polls the pin every 200 ms as a backup in case an edge is missed.)
2. The task waits **50 ms** and checks again to reject electrical glitches.
3. **Fire confirmed:**
   - servo moves to **UNLOCKED** immediately,
   - red LED flashes rapidly (every 250 ms),
   - buzzer plays a 3-pulse burst every second,
   - lock commands and auto-relock are blocked,
   - the main loop publishes `FIRE_ALERT` and `UNLOCKED` (method `FLAME_SENSOR`) as soon as MQTT is available.
4. **Fire cleared** only after the sensor reads "no flame" **continuously for 5 seconds** (a flickering flame does not count):
   - alarm stops, LED turns green (door still open),
   - auto-relock is re-armed and locks the door **10 seconds later**,
   - `FIRE_CLEARED` is published.

MQTT publishing is kept in the main loop because the MQTT library is not thread-safe.

### 9.9 LED and Buzzer Status Table

| System State | RGB LED | Buzzer |
| :--- | :--- | :--- |
| Locked (idle) | Off | Silent |
| Access granted / unlocked | Solid **green** | Short double chime |
| Access denied | **Red** for 2 s | One long buzz (800 ms) |
| Enrollment mode | Solid **blue** | — |
| Wi-Fi / MQTT disconnected | Blinking **yellow** | Silent |
| Fire alert | Rapid blinking **red** | 3-pulse burst every second |

### 9.10 Offline Behaviour
- Users and access mode are cached in NVS, so after a power cut the door accepts registered cards and PINs from the cached list.
- The fire task is independent of the network.
- *Note:* the current firmware's `setup()` waits for Wi-Fi and MQTT before entering the main loop, so after a reboot RFID/keypad input is processed once the connection is established. The fire-safety unlock works throughout.

### 9.11 Hardware Test Firmware
`codebase/src/hw_test.cpp` is a separate bring-up program (no Wi-Fi/MQTT) used to check wiring before running the main firmware. It cycles the RGB LED through red, green, blue, yellow, white and off, checks the RC522 version register, reports keypad presses and column states, and scans the I2C bus and writes a test message to the LCD. Serial commands: `l` (LED test), `r` (re-check RC522), `k` (keypad column check), `s` (RC522 self-test), `d` (I2C scan + LCD test), `b` (buzzer active/passive test), `v` (servo lock/unlock cycle + sweep). Each key press also clicks the buzzer.

---

## 10. Communication Protocol (MQTT)

All topics start with `devices/Capstone-Device`.

| Direction | Topic | Retained | Example Payload | Purpose |
| :--- | :--- | :---: | :--- | :--- |
| ESP32 → App | `.../data` | Yes | `{"state":"UNLOCKED","method":"RFID","user":"Cliff"}` | Lock state change |
| ESP32 → App | `.../alerts` | No | `{"event":"ACCESS_DENIED","method":"KEYPAD","detail":"WRONG_PIN"}` | Denied attempt |
| ESP32 → App | `.../alerts` | No | `{"event":"ACCESS_DENIED","method":"RFID","detail":"UNKNOWN_CARD"}` | Unknown card |
| ESP32 → App | `.../alerts` | No | `{"event":"ACCESS_DENIED","method":"RFID","detail":"METHOD_DISABLED"}` | Method turned off |
| ESP32 → App | `.../alerts` | No | `{"event":"ACCESS_DENIED","method":"KEYPAD","detail":"CARD_FIRST"}` | `RFID_AND_PIN`: PIN without a card |
| ESP32 → App | `.../alerts` | No | `{"event":"ACCESS_DENIED","method":"RFID_PIN","detail":"WRONG_PIN"}` | `RFID_AND_PIN`: PIN not the card owner's |
| ESP32 → App | `.../alerts` | No | `{"event":"FIRE_ALERT","method":"FLAME_SENSOR","detail":"Fire detected — door unlocked for evacuation"}` | Fire detected |
| ESP32 → App | `.../alerts` | No | `{"event":"FIRE_CLEARED","method":"FLAME_SENSOR","detail":"No fire detected — door will auto-relock"}` | Fire cleared |
| ESP32 → App | `.../enroll/result` | No | `{"status":"CAPTURED","uid":"A1B2C3D4"}` | Card captured during enrollment |
| ESP32 → App | `.../enroll/result` | No | `{"status":"TIMEOUT"}` | No card within 30 s |
| App → ESP32 | `.../commands` | No | `{"command":"unlock","source":"APP","actor":"admin@example.com"}` | `lock`, `unlock`, or `enroll` |
| App → ESP32 | `.../users` | **Yes** | `{"users":[{"userId":"uuid","name":"Cliff","pin":"1234","rfidUid":"A1B2C3D4"}]}` | Full authorized-user list |
| App → ESP32 | `.../config` | **Yes** | `{"accessMode":"BOTH"}` | Access mode |

**Method values:** `RFID`, `KEYPAD`, `RFID_PIN` (card + PIN mode), `APP`, `BUTTON`, `FLAME_SENSOR`, `AUTO_RELOCK`, `STARTUP`.

**Quality of service:** the app publishes and subscribes with QoS 1 (at least once). The ESP32 MQTT buffer is set to 2048 bytes to fit the user list.

**Broker ports:**
| Port | Protocol | Used by |
| :---: | :--- | :--- |
| `1883` | MQTT over TCP | ESP32, Android/Windows app |
| `9001` | MQTT over WebSockets | Flutter Web (Chrome), since browsers cannot open raw TCP sockets |

---

## 11. Database Design (Supabase)

Schema file: `supabase/schema.sql` (safe to re-run). Incremental migrations are in `supabase/migrations/`.

### 11.1 Tables

#### `allowed_users` — authorized people
| Column | Type | Notes |
| :--- | :--- | :--- |
| `id` | `uuid` | Primary key, auto-generated |
| `name` | `text` | Required |
| `pin` | `char(4)` | Exactly 4 digits; **unique** |
| `rfid_uid` | `text` | Uppercase hex; **unique when not empty**; empty = no card |
| `created_at` | `timestamptz` | Default `now()` |

#### `device_state` — current lock state (one row per device)
| Column | Type | Notes |
| :--- | :--- | :--- |
| `device_id` | `text` | Primary key (`Capstone-Device`) |
| `state` | `text` | `LOCKED`, `UNLOCKED`, `FIRE_ALERT`, `UNKNOWN` |
| `last_method` | `text` | How it was last changed |
| `last_user` | `text` | Who last changed it |
| `updated_at` | `timestamptz` | |

#### `device_settings` — admin-chosen settings
| Column | Type | Notes |
| :--- | :--- | :--- |
| `device_id` | `text` | Primary key |
| `access_mode` | `text` | `RFID_ONLY`, `KEYPAD_ONLY`, `BOTH` (default, card or PIN), `RFID_AND_PIN` |
| `updated_at` | `timestamptz` | |
| `updated_by` | `text` | Admin email |

#### `access_logs` — full history
| Column | Type | Notes |
| :--- | :--- | :--- |
| `id` | `bigint` | Identity primary key |
| `device_id` | `text` | |
| `event` | `text` | `UNLOCKED`, `LOCKED`, `ACCESS_DENIED`, `FIRE_ALERT`, `FIRE_CLEARED` |
| `method` | `text` | See method values above |
| `user` | `text` | Name, `System`, `Local`, or `Unauthorized` |
| `detail` | `text` | e.g. `WRONG_PIN` |
| `created_at` | `timestamptz` | Indexed (with `device_id`) for fast "latest first" queries |

#### `fire_alerts` — fire incidents
| Column | Type | Notes |
| :--- | :--- | :--- |
| `id` | `bigint` | Identity primary key |
| `device_id` | `text` | |
| `detected_at` | `timestamptz` | |
| `cleared_at` | `timestamptz` | `NULL` = still active |
| `acknowledged_at` | `timestamptz` | `NULL` = not yet acknowledged |
| `acknowledged_by` | `text` | Admin email |

A partial unique index allows **only one active fire alert per device**, so several open app instances cannot create duplicate alerts.

### 11.2 Security and Realtime
- **Row Level Security** is enabled on every table. A policy allows full access only to the `authenticated` role (signed-in admins). Anonymous requests are rejected.
- All five tables are added to the **`supabase_realtime`** publication so the app receives live updates.

### 11.3 Migrations
| File | Change |
| :--- | :--- |
| `001_flame_sensor.sql` | Adds `FIRE_ALERT` state, fire-event index, `fire_alerts` table |
| `002_unique_pin_and_active_fire.sql` | Unique PINs; one active fire alert per device |
| `003_access_mode_and_room_temp.sql` | Adds `device_settings` (plus temperature columns later removed) |
| `004_remove_room_temp.sql` | Removes the temperature/humidity columns (sensor dropped from the project) |
| `005_rfid_and_pin_mode.sql` | Allows the `RFID_AND_PIN` access mode |

New databases only need `schema.sql`; the migrations are for databases created with an earlier version.

---

## 12. Companion Mobile App (Flutter)

Source: `app/lib/`.

### 12.1 Structure
| File | Role |
| :--- | :--- |
| `main.dart` | Initialises Supabase; opens the Dashboard if already signed in, otherwise the Login screen |
| `config/app_config.dart` | Supabase keys, broker host/ports, device name, topic names (all overridable with `--dart-define`) |
| `models/access_user.dart` | `AccessUser` and the shared `normalizeUid()` rule |
| `models/device_settings.dart` | `AccessMode` enum and `DeviceSettings` |
| `models/lock_status.dart` | `LockStatus`, `AccessLog`, `FireAlert` |
| `services/supabase_service.dart` | Sign-in/out, user CRUD, state/log/fire-alert writes, real-time streams |
| `services/mqtt_service.dart` | Connects, subscribes, publishes commands, users and config |
| `services/mqtt_client_factory*.dart` | Chooses TCP (mobile/desktop) or WebSockets (web) automatically |
| `screens/login_screen.dart` | Admin email/password sign-in |
| `screens/dashboard_screen.dart` | Main control screen |
| `screens/add_user_screen.dart` | Add user with card enrollment |

### 12.2 Screens

**Login Screen**
- Email and password fields; signs in with Supabase Auth.
- Shows the error message if the sign-in fails.

**Dashboard Screen**
- **Connection icon** in the top bar: green cloud = connected to the broker, orange = disconnected.
- **Fire banner** (red) when an active fire alert exists, with an **Acknowledge** button that records which admin saw it.
- **Lock card:** large lock icon, current state, last user and method, and **Unlock** / **Lock** buttons (disabled while disconnected).
- **Door Access Method:** segmented button — *RFID*, *Keypad*, *Both* — with a short explanation.
- **Authorized Users:** list of names and card UIDs, each with a delete button.
- **Recent Activity:** the 20 most recent log entries; denied attempts are shown with a red warning icon.
- **Add User** floating button and **Sign Out** button.

**Add User Screen**
- **Full Name** (required), **4-digit PIN** (validated), **RFID Card UID** (optional).
- **Scan Card** button: puts the door in enrollment mode and fills the UID automatically when a card is tapped. Gives up after 35 seconds if the door does not reply.
- **Save & Sync to Door Lock:** saves to the database and pushes the updated list to the door. A duplicate PIN or card shows a clear message: *"That PIN or RFID card is already assigned to another user."*

### 12.3 App as MQTT ↔ Database Bridge
| MQTT event received | Database action |
| :--- | :--- |
| `data` (state change) | Upsert `device_state`, insert into `access_logs` |
| `alerts` → `ACCESS_DENIED` | Insert into `access_logs` (user `Unauthorized`) |
| `alerts` → `FIRE_ALERT` | Insert into `access_logs`, open a `fire_alerts` row |
| `alerts` → `FIRE_CLEARED` | Insert into `access_logs`, set `cleared_at` on the active alert |

| Admin action | Database action | MQTT action |
| :--- | :--- | :--- |
| Add user | Insert into `allowed_users` | Publish full list to `users` (retained) |
| Delete user | Delete from `allowed_users` | Publish full list to `users` (retained) |
| Change access mode | Upsert `device_settings` | Publish to `config` (retained) |
| Lock / Unlock | — | Publish to `commands` |
| Scan Card | — | Publish `enroll` to `commands`, wait on `enroll/result` |

---

## 13. System Procedures (How It Works)

### 13.1 Unlocking with an RFID Card
1. User taps a registered card on the reader.
2. ESP32 reads the UID and checks the access mode.
3. UID found in the cached list → servo turns to 90°, green LED, double chime.
4. ESP32 publishes `UNLOCKED` (method `RFID`, user name) to `data`.
5. App records the event; the dashboard updates in real time.
6. After 10 seconds the door locks itself and publishes `LOCKED` (method `AUTO_RELOCK`).

### 13.2 Unlocking with a PIN
1. User types 4 digits (each key clicks).
2. On the 4th digit the PIN is checked.
3. Match → unlock as above (method `KEYPAD`). No match → red LED, long buzz, `ACCESS_DENIED / WRONG_PIN` alert.

### 13.3 Denied Attempt
1. Unknown card, wrong PIN, or a method turned off by the access mode.
2. Red LED for 2 seconds and an 800 ms buzz.
3. `ACCESS_DENIED` is published with the reason; the app logs it as `Unauthorized` and shows it with a warning icon.

### 13.4 Remote Lock / Unlock from the App
1. Admin taps **Unlock** (or **Lock**).
2. App publishes `{"command":"unlock","source":"APP","actor":"<admin email>"}`.
3. ESP32 moves the servo and publishes the new state with method `APP` and the admin's email as the user.
4. A **Lock** command is ignored while a fire alert is active.

### 13.5 Adding a New User with Card Enrollment
1. Admin opens **Add User** and taps **Scan Card**.
2. App sends the `enroll` command; the door LED turns **blue**.
3. User taps the new card within **30 seconds**.
4. ESP32 publishes `{"status":"CAPTURED","uid":"..."}`; the app fills in the UID field. (If no card is tapped, the ESP32 replies `TIMEOUT` and the app shows a message.)
5. Admin enters the name and a 4-digit PIN and taps **Save & Sync to Door Lock**.
6. App inserts the user into Supabase, re-reads the full list, and publishes it to `users` with retain on.
7. ESP32 replaces its in-memory list and saves it to NVS. The new user can open the door immediately.

### 13.6 Removing a User
1. Admin taps the delete icon next to the user.
2. App deletes the row and publishes the updated list.
3. ESP32 updates its list; the removed card/PIN is now denied.

### 13.7 Changing the Access Mode
1. Admin selects *RFID only*, *Keypad only*, *RFID or PIN*, or *RFID + PIN* under **Door Access Method** on the dashboard.
2. App saves it to `device_settings` and publishes it to `config` (retained).
3. ESP32 applies it immediately and stores it in NVS.

### 13.8 Fire Emergency
1. Flame detected → door unlocks within milliseconds, red LED flashes, alarm sounds.
2. ESP32 publishes `FIRE_ALERT`; the app logs it, opens a `fire_alerts` record, and shows a red banner.
3. Admin taps **Acknowledge** (stored with their email and time).
4. After 5 seconds of no flame, the alarm stops, `FIRE_CLEARED` is published, the alert is closed, and the door re-locks 10 seconds later.

### 13.9 Manual Override (Inside Button)
Pressing the button toggles the door. Useful for leaving the room without a card.

### 13.10 Network Loss and Recovery
1. If MQTT disconnects, the LED blinks yellow while the ESP32 reconnects. Fire protection keeps working.
2. On reconnect, the broker re-delivers the retained `users` and `config` messages. The ESP32 only rewrites flash if they changed.
3. The app reconnects automatically (`autoReconnect`).

---

## 14. Setup and Installation Procedure

### 14.1 Prerequisites
- Windows laptop with **VS Code**, **PlatformIO**, **Flutter SDK**, **Git**
- **Eclipse Mosquitto** installed (Windows installer)
- A **Supabase** account
- An Android phone (USB debugging on) or emulator
- A **2.4 GHz** hotspot or Wi-Fi network

### 14.2 Step 1 — Network
1. Turn on **Windows Mobile Hotspot** on the laptop (Settings → Network & Internet → Mobile hotspot). Set the band to **2.4 GHz**.
2. The laptop's address on this hotspot is always **`192.168.137.1`**.
3. *(If using a phone hotspot instead, connect the laptop to it and find the laptop IP with `ipconfig`. It may change between sessions.)*

### 14.3 Step 2 — MQTT Broker (Mosquitto)
1. Install Mosquitto to `C:\Program Files\mosquitto`.
2. Open **PowerShell as Administrator** and run:
   ```powershell
   powershell -ExecutionPolicy Bypass -File C:\capstone\broker\setup-mosquitto.ps1
   ```
   The script:
   - backs up the original config and installs `broker/mosquitto.conf`,
   - creates `C:\ProgramData\mosquitto\` for retained-message persistence,
   - adds a firewall rule allowing TCP **1883** and **9001** from the **local subnet only**,
   - restarts the Mosquitto service and shows that it listens on `0.0.0.0:1883` and `0.0.0.0:9001`.
3. To block access later (e.g. on public Wi-Fi):
   ```powershell
   Disable-NetFirewallRule -DisplayName 'Mosquitto MQTT (capstone)'
   ```

### 14.4 Step 3 — Supabase
1. Create a new project in the Supabase Dashboard.
2. Open **SQL Editor → New query**, paste the whole of `supabase/schema.sql`, and click **Run**.
3. Go to **Authentication → Users → Add user** and create an admin account (email + password).
4. Go to **Project Settings → API** and copy the **Project URL** and the **publishable / anon key**. *Never use the `service_role` (secret) key in the app.*

### 14.5 Step 4 — Hardware Assembly
1. Wire the components exactly as in [Section 7](#7-wiring-and-pin-assignment).
2. Double-check: RC522 on **3.3 V** (RST tied to 3V3), servo and LCD on the **external 5 V** with **shared GND**, LCD SDA/SCL through the level shifter, 10 kΩ pull-ups on the four keypad columns.
3. *(Recommended)* Flash the hardware test first:
   ```bash
   cd codebase
   pio run -e hwtest -t upload -t monitor
   ```
   Confirm each LED colour, the RC522 version (typically `0x91` or `0x92`), and every keypad key.

### 14.6 Step 5 — Firmware
1. Copy `codebase/secrets.example.h` to `codebase/secrets.h` (this file is git-ignored).
2. Fill in:
   ```cpp
   const char WIFI_SSID[]      = "YourHotspotName";
   const char WIFI_PASSWORD[]  = "YourHotspotPassword";
   const char MOSQUITTO_HOST[] = "192.168.137.1";
   const int  MOSQUITTO_PORT   = 1883;
   #define THING_NAME "Capstone-Device"
   ```
3. Build, upload and open the serial monitor:
   ```bash
   cd codebase
   pio run -t upload -t monitor
   ```
4. Expected output ends with:
   ```
   [WiFi] Connected | IP: 192.168.137.x
   [MQTT] Connected to Mosquitto.
   [LOCK] method=STARTUP user=System
   [READY] System operational.
   ```

### 14.7 Step 6 — Flutter App
1. Install dependencies:
   ```bash
   cd app
   flutter pub get
   ```
2. Copy `app/env.example.json` to `app/env.json` (git-ignored) and fill in the Supabase URL and key:
   ```json
   {
     "SUPABASE_URL": "https://YOUR_PROJECT_REF.supabase.co",
     "SUPABASE_ANON_KEY": "YOUR_PUBLISHABLE_OR_ANON_KEY"
   }
   ```
3. Connect the phone to the **same hotspot**, then run:
   ```bash
   flutter run --dart-define-from-file=env.json
   ```
   - Different laptop IP: add `--dart-define=MOSQUITTO_HOST=192.168.x.x`
   - Android emulator: `--dart-define=MOSQUITTO_HOST=10.0.2.2`
   - Chrome (on the laptop): `flutter run -d chrome --dart-define-from-file=env.json` (uses `localhost:9001`)
4. Sign in with the admin account created in Step 3.

### 14.8 Configuration Reference (`--dart-define`)
| Key | Default | Purpose |
| :--- | :--- | :--- |
| `SUPABASE_URL` | placeholder | Supabase project URL |
| `SUPABASE_ANON_KEY` | placeholder | Supabase publishable/anon key |
| `MOSQUITTO_HOST` | `192.168.137.1` (web: `localhost`) | Broker address |
| `MOSQUITTO_PORT` | `1883` | MQTT TCP port |
| `MOSQUITTO_WS_PORT` | `9001` | MQTT WebSocket port (web) |
| `THING_NAME` | `Capstone-Device` | Device ID; must match firmware |
| `MQTT_CLIENT_ID` | `Capstone-App` | Client ID prefix (a random suffix is added) |

---

## 15. Testing Procedure

### 15.1 Automated Tests
```bash
cd app
flutter analyze
flutter test
```
`app/test/models_test.dart` checks:
- database rows (snake_case) map correctly to the MQTT payload (camelCase),
- `normalizeUid()` produces the same format as the ESP32 (`de ad:be-ef` → `DEADBEEF`),
- access-mode values round-trip, and unknown values fall back to `BOTH`,
- lock status and log parsing.

Firmware build check:
```bash
cd codebase
pio run
```

### 15.2 Functional Test Cases

| # | Test | Steps | Expected Result |
| :---: | :--- | :--- | :--- |
| 1 | Boot | Power on ESP32 | Servo at 0°, yellow blink until connected, `LOCKED` shown in app |
| 2 | Admin login | Sign in with valid / invalid credentials | Valid → Dashboard; invalid → error message |
| 3 | Enroll card | Add User → Scan Card → tap card | LED blue; UID field auto-filled |
| 4 | Enroll timeout | Scan Card, don't tap for 30 s | "No card tapped within 30 s" message |
| 5 | Save user | Enter name + PIN, Save | User appears in list; serial shows `[USERS] Synced` |
| 6 | Duplicate PIN | Add second user with same PIN | "already assigned to another user" |
| 7 | Valid RFID | Tap registered card | Unlock, green LED, chime; log shows `UNLOCKED via RFID` |
| 8 | Unknown RFID | Tap unregistered card | Red LED, long buzz; log shows `ACCESS_DENIED` |
| 9 | Valid PIN | Type correct 4-digit PIN | Unlock |
| 10 | Wrong PIN | Type wrong PIN | Denied (`WRONG_PIN`) |
| 11 | Clear key | Type 2 digits, press `*`, type correct PIN | Unlock (earlier digits discarded) |
| 12 | PIN idle timeout | Type 2 digits, wait 10 s, type correct PIN | Unlock |
| 13 | Auto-relock | Unlock by any method, wait | Locks after 10 s, method `AUTO_RELOCK` |
| 14 | Remote unlock/lock | Tap Unlock, then Lock in app | Servo follows; user shown as admin email |
| 15 | Push button | Press button twice | Unlock, then lock (method `BUTTON`) |
| 16 | RFID-only mode | Set *RFID only*, then try PIN | PIN denied (`METHOD_DISABLED`); card works |
| 17 | Keypad-only mode | Set *Keypad only*, then tap card | Card denied (`METHOD_DISABLED`); PIN works |
| 17a | Card + PIN mode | Set *RFID + PIN*, tap card, type own PIN | LCD `Card OK`, then unlock; log shows `UNLOCKED via RFID_PIN` |
| 17b | Card + PIN: wrong owner | Tap user A's card, type user B's PIN | Denied (`WRONG_PIN`) |
| 17c | Card + PIN: no card | Type a valid PIN without tapping | Denied (`CARD_FIRST`) |
| 17d | Card + PIN: timeout | Tap card, wait 15 s | LCD `PIN timed out`; door stays locked |
| 18 | Delete user | Delete a user, tap their card | Denied |
| 19 | Fire alert | Hold a lighter flame near the sensor | Door unlocks, red flashing, alarm; red banner in app |
| 20 | Lock during fire | Tap Lock while fire active | Door stays open |
| 21 | Fire acknowledge | Tap Acknowledge | Banner shows "Acknowledged by …" |
| 22 | Fire cleared | Remove flame | After 5 s alarm stops, LED green; locks 10 s later |
| 23 | Persistence | Reboot ESP32 | Users and access mode still apply (loaded from NVS) |
| 24 | Broker outage | Stop Mosquitto, then start it | ESP32 blinks yellow, reconnects; app reconnects |
| 25 | Fire with no network | Turn off hotspot, trigger flame | Door still unlocks and alarm sounds |

> ⚠️ **Safety:** Test the flame sensor with a small flame (lighter) held at a safe distance, away from flammable materials, with adult supervision.

---

## 16. Troubleshooting

| Symptom | Likely Cause | Fix |
| :--- | :--- | :--- |
| Serial: `SSID not found` | Wrong name, 5 GHz network, or out of range | Check the visible-networks list printed by the ESP32; switch hotspot to 2.4 GHz |
| Serial: `connect failed` | Wrong password or WPA3-only | Fix password; use WPA2 |
| `[MQTT] code: -2` repeating | Broker unreachable | Check `MOSQUITTO_HOST`, that the Mosquitto service is running, and the firewall rule |
| App icon stays orange | Phone on a different network or wrong host | Put phone on the same hotspot; pass `MOSQUITTO_HOST` |
| Chrome can't connect | WebSocket listener not active | Re-run the setup script; confirm port 9001 is listening |
| ESP32 resets when servo moves | Servo powered from ESP32 | Use external 5 V with shared GND |
| RC522 version `0x00` or `0xFF` | Wiring or power fault | Check SPI wires, 3.3 V, and that RST is tied to 3V3; run `hwtest` |
| `[LCD] Not found` on serial | I2C wiring, power or address | Run `hwtest` and press `d` for an I2C scan; check SDA→21, SCL→22, 5 V and shared GND, level shifter LV/HV sides |
| LCD lights but shows blank boxes / no text | Contrast | Turn the blue contrast potentiometer on the LCD backpack |
| Keypad keys missing or random | Missing column pull-ups | Add 10 kΩ from each column to 3.3 V |
| Fire alert at boot with no flame | Sensor sensitivity too high or wiring | Turn the sensor's potentiometer; check DO wire |
| Users not reaching door | App was disconnected when saving | Reconnect and re-save, or delete/re-add a user to republish |
| Login fails | Wrong Supabase URL/key, or no admin user | Check `env.json`; create the user in Supabase Auth |
| "already assigned" error | PIN or card used by another user | Choose a different PIN / card |
| No logs in dashboard | App was closed when events happened | Logs are written by the running app (see Limitations) |

---

## 17. Security Considerations

### 17.1 Measures in Place
- **Admin authentication** through Supabase Auth; the app requires sign-in.
- **Row Level Security** on all tables — anonymous clients cannot read or write data.
- **Only the publishable/anon key** is used in the app; the secret key is never shipped.
- **Secrets are kept out of version control:** `codebase/secrets.h`, `app/env.json`, and any certificate/key files are git-ignored. Example templates (`secrets.example.h`, `env.example.json`) are committed instead.
- **PIN never logged** on the serial console.
- **Unique PINs and card UIDs** enforced by the database.
- **Firewall rule** limits broker access to the local subnet.
- **Fail-safe fire behaviour:** an unplugged flame sensor reads "no fire" (internal pull-up), and lock commands cannot override an active fire unlock.

### 17.2 Known Risks (Prototype)
- Mosquitto allows **anonymous** connections; anyone on the same hotspot could publish commands. Mitigation for production: enable username/password and ACLs, or TLS.
- PINs are stored **in plain text** in the database and sent in the retained `users` message. Mitigation: store salted hashes and compare hashes on the ESP32.
- Basic MIFARE card UIDs can be cloned. Mitigation: use cards with cryptographic authentication (e.g. MIFARE DESFire) or combine RFID with a PIN.
- Any authenticated Supabase user has full admin rights. Mitigation: add an admin role check in the RLS policies.

---

## 18. Alternative Cloud Broker (Optional)

The project's default and tested setup is the **local Mosquitto broker**. As an **alternative**, the firmware and app can be built to use a managed cloud MQTT service (e.g. *AWS IoT Core*) over TLS on port `8883` with X.509 device certificates, for access outside the local network. The MQTT topics and JSON payloads are **identical**, so nothing else in the system changes:

- Firmware: `pio run -e esp32dev-aws`
- App: `--dart-define=MQTT_BROKER=aws --dart-define=AWS_IOT_ENDPOINT=...`

This option is not part of the main system described in this document. Its setup notes are in `cloud/README.md`.

---

## 19. Future Improvements

1. **Server-side logging** (e.g. a small bridge service or a database function) so events are recorded even when no app is open.
2. **Hashed PINs** and an authenticated, encrypted broker.
3. **Push notifications** for fire alerts and repeated denied attempts.
4. **Lockout** after several wrong PINs in a row.
5. **Time-based access** (schedules per user) and temporary guest PINs.
6. **Door-position sensor** (reed switch) to know whether the door is actually closed.
7. **Real lock hardware** (solenoid / electric strike) with battery backup.
8. **Smoke and temperature sensing** to complement the flame sensor.
9. **Multiple doors**, each with its own device ID, managed from the same app.
10. **Larger graphical display** (e.g. OLED/TFT) with icons in place of the 16×2 text LCD.

---

## 20. Repository Structure

```text
capstone/
├── codebase/                  # ESP32 firmware (PlatformIO)
│   ├── platformio.ini         # Build environments: esp32dev, hwtest
│   ├── secrets.example.h      # Template for Wi-Fi / broker settings
│   └── src/
│       ├── main.cpp           # Door-lock firmware
│       └── hw_test.cpp        # Hardware bring-up test
├── app/                       # Flutter companion app
│   ├── env.example.json       # Template for Supabase URL/key
│   ├── lib/
│   │   ├── main.dart
│   │   ├── config/app_config.dart
│   │   ├── models/
│   │   ├── screens/
│   │   └── services/
│   └── test/models_test.dart
├── broker/                    # Mosquitto configuration
│   ├── mosquitto.conf
│   └── setup-mosquitto.ps1
├── supabase/                  # Database
│   ├── schema.sql
│   └── migrations/
├── docs/
│   ├── ARCHITECTURE.md        # Technical contract (pins, topics, tables)
│   └── DOCUMENTATION.md       # This document
└── README.md
```

---

## 21. Glossary

| Term | Meaning |
| :--- | :--- |
| **ESP32** | Low-cost microcontroller with built-in Wi-Fi and Bluetooth. |
| **GPIO** | General-Purpose Input/Output pin on the microcontroller. |
| **RFID** | Radio-Frequency Identification; reading an ID from a card without contact. |
| **UID** | Unique identifier stored in an RFID card. |
| **SPI** | Serial Peripheral Interface; the bus used by the RC522 reader. |
| **PWM** | Pulse-Width Modulation; the signal used to set the servo angle. |
| **MQTT** | Lightweight publish/subscribe messaging protocol for IoT devices. |
| **Broker** | The MQTT server that receives and forwards messages (Mosquitto). |
| **Topic** | The "address" a message is published to, e.g. `devices/Capstone-Device/data`. |
| **Retained message** | A message the broker keeps and sends to every new subscriber. |
| **QoS** | Quality of Service level for MQTT delivery. |
| **NVS** | Non-Volatile Storage; ESP32 flash memory that survives power loss. |
| **FreeRTOS** | Real-time operating system on the ESP32 that runs multiple tasks. |
| **ISR** | Interrupt Service Routine; code that runs immediately on a hardware event. |
| **Mutex** | Lock that stops two tasks from changing the same thing at once. |
| **Debounce** | Ignoring the rapid on/off noise when a button or key is pressed. |
| **Supabase** | Open-source backend platform built on PostgreSQL. |
| **RLS** | Row Level Security; PostgreSQL rules controlling who can access rows. |
| **Realtime** | Supabase feature that streams database changes to clients. |
| **Flutter** | Google's UI toolkit for building apps for mobile, desktop and web from one codebase. |

---

*Smart Access Control System — Cliff Edward E. Alsonado, Benideck J. Longakit, Tweetie M. Zapanta.*
