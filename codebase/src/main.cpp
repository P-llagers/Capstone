#include <Arduino.h>

#include <WiFi.h>
#include <PubSubClient.h>
#include <ESP32Servo.h>
#include <ArduinoJson.h>
#include <Preferences.h>
#include <SPI.h>
#include <MFRC522.h>
#include <Wire.h>
#include <LiquidCrystal_I2C.h>
#include <vector>
#include "secrets.h"

// ─── MQTT Broker Selection ────────────────────────────────────────────────────
// USE_AWS_IOT=0 (default, env:esp32dev):     local Mosquitto, plain TCP 1883.
// USE_AWS_IOT=1 (env:esp32dev-aws):          AWS IoT Core, mutual TLS 8883.
// Topics and payloads are identical either way.
#ifndef USE_AWS_IOT
#define USE_AWS_IOT 0
#endif

#if USE_AWS_IOT
#include <WiFiClientSecure.h>
#define BROKER_HOST  AWS_IOT_ENDPOINT
#define BROKER_PORT  8883
#define BROKER_LABEL "AWS IoT Core"
#else
#include <WiFiClient.h>
#define BROKER_HOST  MOSQUITTO_HOST
#define BROKER_PORT  MOSQUITTO_PORT
#define BROKER_LABEL "Mosquitto"
#endif

// ─── MQTT Topics ──────────────────────────────────────────────────────────────
// All topics are devices/<THING_NAME>/... — set THING_NAME once in secrets.h.
// Older secrets.h files without THING_NAME fall back to AWS_IOT_CLIENT_ID.
#ifndef THING_NAME
#define THING_NAME AWS_IOT_CLIENT_ID
#endif
#ifndef MQTT_CLIENT_ID
#define MQTT_CLIENT_ID THING_NAME
#endif
#define TOPIC_PREFIX    "devices/" THING_NAME
#define TOPIC_DATA      TOPIC_PREFIX "/data"
#define TOPIC_ALERTS    TOPIC_PREFIX "/alerts"
#define TOPIC_COMMANDS  TOPIC_PREFIX "/commands"
#define TOPIC_USERS     TOPIC_PREFIX "/users"
#define TOPIC_ENROLL    TOPIC_PREFIX "/enroll/result"
#define TOPIC_CONFIG    TOPIC_PREFIX "/config"

// ─── Hardware Pins ────────────────────────────────────────────────────────────
// (refer to docs/ARCHITECTURE.md for full pinout)
const int SERVO_PIN   = 13;  // SG90 PWM signal (powered by external 5V)
const int BUTTON_PIN  = 16;  // Push button — local override (INPUT_PULLUP)
const int BUZZER_PIN  = 17;  // Buzzer (+ → GPIO 17 / TX2, – → GND)

// Passive buzzer (needs a tone, can play melodies) = 1; active buzzer (beeps
// by itself on plain HIGH, fixed pitch) = 0. With 0 the unlock melody still
// plays, but only as a rhythm of identical beeps.
#ifndef BUZZER_PASSIVE
#define BUZZER_PASSIVE 1
#endif
// LEDC channel for the passive buzzer. Channel 14 is in the low-speed group
// (own timer), so it never shares a timer with the servo's 50 Hz PWM.
const int BUZZER_LEDC_CH = 14;
const int LED_R_PIN   = 25;  // RGB LED — Red
const int LED_G_PIN   = 26;  // RGB LED — Green
const int LED_B_PIN   = 27;  // RGB LED — Blue
const int FLAME_PIN   = 15;  // Flame sensor DO (active-LOW, HIGH = no fire) — interrupt
const int RFID_SS_PIN  = 5;  // RC522 SDA/SS (VSPI: SCK 18, MISO 19, MOSI 23)
                             // RC522 RST is tied to 3V3 (soft reset), freeing GPIO 22 for I2C
const int LCD_SDA_PIN  = 21; // I2C LCD SDA (default ESP32 I2C pins)
const int LCD_SCL_PIN  = 22; // I2C LCD SCL

// I2C character LCD (PCF8574 backpack). Address is auto-detected at boot.
const uint8_t LCD_COLS = 16;
const uint8_t LCD_ROWS = 2;
const uint8_t LCD_ADDRS[] = {0x27, 0x3F};  // PCF8574 / PCF8574A defaults

// 4x4 membrane keypad. Columns are input-only pins with external 10 kΩ pull-ups.
const int KEYPAD_ROW_PINS[4] = {32, 33, 14, 4};
const int KEYPAD_COL_PINS[4] = {34, 35, 36, 39};
const char KEYPAD_KEYS[4][4] = {
    {'1', '2', '3', 'A'},
    {'4', '5', '6', 'B'},
    {'7', '8', '9', 'C'},
    {'*', '0', '#', 'D'},
};

// ─── Servo Positions ──────────────────────────────────────────────────────────
const int SERVO_LOCKED   = 0;
const int SERVO_UNLOCKED = 90;
// The servo is ramped in small steps instead of jumping 90° at once: a jump
// draws a current spike that sags a weak 5V supply, stalling the servo and
// garbling the LCD on the same rail. 5° / 40 ms → 90° in ~0.7 s.
const int           SERVO_STEP_DEG = 5;
const unsigned long SERVO_STEP_MS  = 40;

// ─── Timing Constants ─────────────────────────────────────────────────────────
const unsigned long DEBOUNCE_MS      = 50;
const unsigned long AUTO_RELOCK_MS   = 10000UL;  // 10 s auto-relock
const unsigned long FIRE_CONFIRM_MS  = 50;       // flame must still read LOW after this (rejects glitches)
const unsigned long FIRE_CLEAR_MS    = 5000UL;   // flame must be gone this long before the alert clears
const unsigned long FIRE_POLL_MS     = 200;      // backup poll in case an interrupt edge was missed
const unsigned long FIRE_TICK_MS     = 20;       // fire LED/buzzer pattern resolution
const unsigned long ENROLL_TIMEOUT_MS = 30000UL; // enrollment mode waits 30 s for a card
const unsigned long RFID_REPEAT_MS   = 2000UL;   // ignore the same card held on the reader
const unsigned long KEYPAD_DEBOUNCE_MS = 30;
const unsigned long PIN_IDLE_MS      = 10000UL;  // clear a half-typed PIN after 10 s idle
const unsigned long CARD_PIN_WAIT_MS = 15000UL;  // RFID_AND_PIN: time to type the PIN after the card
const size_t        PIN_LENGTH       = 4;        // app enforces 4-digit PINs
const unsigned long LCD_REFRESH_MS   = 100;      // max LCD redraw rate
const unsigned long LCD_MSG_MS       = 2500UL;   // how long "Access granted" etc. stays up

// ─── State ────────────────────────────────────────────────────────────────────
enum LockState { LOCKED, UNLOCKED };
volatile LockState     currentLockState = LOCKED;
volatile unsigned long unlockTime       = 0;      // millis() when last unlocked (for auto-relock)

// Only servoTask writes to the servo; everyone else just sets the target angle.
volatile int  servoTarget    = SERVO_LOCKED;
volatile bool lcdNeedsReinit = false;  // set by servoTask after a move (5V dip may garble the LCD)

// Fire state is owned by fireTask; loop() only reads it and publishes pending events.
volatile bool fireAlertActive          = false;
volatile bool pendingFireAlertPublish  = false;
volatile bool pendingFireClearPublish  = false;

// Which credentials may open the door. Set from the app via the retained
// .../config message and cached in NVS so it survives reboots and offline boots.
//   ACCESS_BOTH         card OR PIN (wire value "BOTH", kept for compatibility)
//   ACCESS_RFID_AND_PIN card, then that same user's PIN (two-factor)
enum AccessMode { ACCESS_BOTH, ACCESS_RFID_ONLY, ACCESS_KEYPAD_ONLY, ACCESS_RFID_AND_PIN };
AccessMode accessMode = ACCESS_BOTH;

// RFID_AND_PIN: the accepted card that is waiting for its owner's PIN. Kept as
// the UID, not a pointer, because a users sync replaces allowedUsers.
String        cardPendingUid;
unsigned long cardPendingUntil = 0;

// Allowed users, synced from the app via the retained .../users message and
// cached in NVS, so RFID/keypad still work after a reboot without the broker.
struct AllowedUser {
  String name;
  String pin;
  String rfidUid;  // normalised: uppercase hex, no spaces/colons
};
std::vector<AllowedUser> allowedUsers;

// Enrollment mode (app "Scan Card"): next card tap is reported, not checked.
bool          enrollActive = false;
unsigned long enrollUntil  = 0;

// PIN digits typed so far (the LCD shows one '*' per digit, never the digits).
String pinEntry;

// ─── Globals ──────────────────────────────────────────────────────────────────
#if USE_AWS_IOT
WiFiClientSecure  net;   // the single TLS connection (AWS IoT Core)
#else
WiFiClient        net;   // plain TCP to local Mosquitto
#endif
PubSubClient      client(net);
Servo             smartLockServo;
Preferences       prefs;
MFRC522           rfid(RFID_SS_PIN, MFRC522::UNUSED_PIN);  // RST tied to 3V3
LiquidCrystal_I2C* lcd           = nullptr;  // null if no LCD answered on I2C
SemaphoreHandle_t lockMutex      = nullptr;  // guards servo + currentLockState
TaskHandle_t      fireTaskHandle = nullptr;

// ─── Forward Declarations ─────────────────────────────────────────────────────
void connectToMqtt();
void messageHandler(char* topic, byte* payload, unsigned int length);
void keyClick();

// ─── RGB LED Helpers ──────────────────────────────────────────────────────────
// setRgbRaw is used by fireTask; everything else goes through setRgb, which is
// ignored during a fire so the alarm pattern is never overwritten.
void setRgbRaw(bool r, bool g, bool b) {
  digitalWrite(LED_R_PIN, r ? HIGH : LOW);
  digitalWrite(LED_G_PIN, g ? HIGH : LOW);
  digitalWrite(LED_B_PIN, b ? HIGH : LOW);
}
void setRgb(bool r, bool g, bool b) {
  if (fireAlertActive) return;
  setRgbRaw(r, g, b);
}
void ledRed()     { setRgb(true,  false, false); }
void ledGreen()   { setRgb(false, true,  false); }
void ledBlue()    { setRgb(false, false, true);  }
void ledYellow()  { setRgb(true,  true,  false); }
void ledOff()     { setRgb(false, false, false); }

// ─── Buzzer Helpers ───────────────────────────────────────────────────────────
// Every sound goes through buzzerTone(): freq in Hz, 0 = silent.
// Small piezo buzzers are loudest around 2–3 kHz, so tones sit in that range.
const uint16_t TONE_BEEP  = 2700;  // key click, chime
const uint16_t TONE_LOW   = 1200;  // access denied
const uint16_t TONE_ALARM = 3000;  // fire alarm

void buzzerInit() {
#if BUZZER_PASSIVE
  ledcSetup(BUZZER_LEDC_CH, TONE_BEEP, 10);
  ledcAttachPin(BUZZER_PIN, BUZZER_LEDC_CH);
  ledcWrite(BUZZER_LEDC_CH, 0);
#else
  pinMode(BUZZER_PIN, OUTPUT);
  digitalWrite(BUZZER_PIN, LOW);
#endif
}

void buzzerTone(uint16_t freq) {
#if BUZZER_PASSIVE
  ledcWriteTone(BUZZER_LEDC_CH, freq);  // 0 Hz → duty 0 → silent
#else
  digitalWrite(BUZZER_PIN, freq ? HIGH : LOW);
#endif
}

// ── Non-blocking melody player (stepped from loop() by melodyUpdate()) ──
struct Note { uint16_t freq; uint16_t ms; };  // freq 0 = rest

// Unlock jingle: opening riff of "Megalovania" (Toby Fox), two bars.
// Transposed up two octaves (D6 instead of D4) where a piezo is loudest.
const uint16_t N_B5 = 988,  N_C6 = 1047, N_D6 = 1175, N_F6 = 1397, N_G6 = 1568;
const uint16_t N_GS6 = 1661, N_A6 = 1760, N_D7 = 2349;
const uint16_t S16 = 115;  // one 16th note (~130 BPM)
const Note UNLOCK_MELODY[] = {
  // D D D' A  G# G F  D F G
  {N_D6, S16}, {N_D6, S16}, {N_D7, 2 * S16}, {N_A6, 3 * S16},
  {N_GS6, 2 * S16}, {N_G6, 2 * S16}, {N_F6, 2 * S16},
  {N_D6, S16}, {N_F6, S16}, {N_G6, S16},
  // C C D' A  G# G F  D F G
  {N_C6, S16}, {N_C6, S16}, {N_D7, 2 * S16}, {N_A6, 3 * S16},
  {N_GS6, 2 * S16}, {N_G6, 2 * S16}, {N_F6, 2 * S16},
  {N_D6, S16}, {N_F6, S16}, {N_G6, S16},
};
const uint16_t NOTE_GAP_MS = 18;  // short silence at the end of each note, so repeated notes are distinct

const Note*   melody      = nullptr;
size_t        melodyLen   = 0;
size_t        melodyIdx   = 0;
bool          melodyInGap = false;
unsigned long melodyAt    = 0;    // when the current note/gap ends

void melodyStop() {
  if (!melody) return;
  melody = nullptr;
  if (!fireAlertActive) buzzerTone(0);  // during a fire, fireTask owns the buzzer
}

void melodyPlayNote() {
  const Note& n = melody[melodyIdx];
  buzzerTone(n.freq);
  melodyInGap = false;
  melodyAt    = millis() + (n.ms > NOTE_GAP_MS ? n.ms - NOTE_GAP_MS : n.ms);
}

void melodyStart(const Note* m, size_t len) {
  if (fireAlertActive) return;
  melody = m; melodyLen = len; melodyIdx = 0;
  melodyPlayNote();
}

void melodyUpdate() {
  if (!melody) return;
  if (fireAlertActive) { melody = nullptr; return; }  // fire alarm takes over
  if ((long)(millis() - melodyAt) < 0) return;
  if (!melodyInGap) {                     // note finished → short gap
    buzzerTone(0);
    melodyInGap = true;
    melodyAt    = millis() + NOTE_GAP_MS;
    return;
  }
  if (++melodyIdx >= melodyLen) { melody = nullptr; return; }  // done
  melodyPlayNote();
}

// ACCESS GRANTED
void buzzerUnlockSong() {
  melodyStart(UNLOCK_MELODY, sizeof(UNLOCK_MELODY) / sizeof(UNLOCK_MELODY[0]));
}
// Short double-chime (card captured during enrollment)
void buzzerChime() {
  if (fireAlertActive) return;
  melodyStop();
  buzzerTone(TONE_BEEP); delay(100);
  buzzerTone(0);         delay(80);
  buzzerTone(TONE_BEEP); delay(100);
  buzzerTone(0);
}
// Long low buzz: ACCESS DENIED
void buzzerDeny() {
  if (fireAlertActive) return;
  melodyStop();
  buzzerTone(TONE_LOW); delay(800);
  buzzerTone(0);
}

// ─── I2C LCD (status display) ─────────────────────────────────────────────────
// Only loop()'s task touches the LCD (fireTask never does), so I2C needs no lock.
// lcdUpdate() works out what the screen should say from the current state and
// only rewrites a row when its text changes, so calling it often is cheap.
String        lcdShown[2];
String        lcdMsg[2];           // short-lived message ("Access granted", ...)
unsigned long lcdMsgUntil  = 0;
const char*   lcdNetStatus = nullptr;  // "Wi-Fi" / "MQTT broker" while connecting

void lcdInit() {
  Wire.begin(LCD_SDA_PIN, LCD_SCL_PIN);
  for (uint8_t addr : LCD_ADDRS) {
    Wire.beginTransmission(addr);
    if (Wire.endTransmission() != 0) continue;
    lcd = new LiquidCrystal_I2C(addr, LCD_COLS, LCD_ROWS);
    lcd->init();
    lcd->backlight();
    Serial.printf("[LCD] Found at 0x%02X\n", addr);
    return;
  }
  Serial.println("[LCD] Not found at 0x27/0x3F — check SDA 21 / SCL 22 / 5V. Running without display.");
}

void lcdWriteRow(uint8_t row, String text) {
  if (text.length() > LCD_COLS) text = text.substring(0, LCD_COLS);
  if (text == lcdShown[row]) return;
  lcdShown[row] = text;
  lcd->setCursor(0, row);
  lcd->print(text);
  for (size_t i = text.length(); i < LCD_COLS; i++) lcd->print(' ');  // clear the rest
}

void lcdUpdate(bool force = false) {
  static unsigned long lastAt = 0;
  if (!lcd) return;
  if (lcdNeedsReinit) {
    // A 5V dip while the servo moved can knock the LCD out of sync (garbage
    // characters). Re-initialising it and redrawing both rows clears that.
    lcdNeedsReinit = false;
    lcd->init();
    lcd->backlight();
    lcdShown[0] = lcdShown[1] = "\x01";  // force both rows to be rewritten
    force = true;
  }
  if (!force && millis() - lastAt < LCD_REFRESH_MS) return;
  lastAt = millis();

  String top, bottom;
  if (fireAlertActive) {
    top = "!! FIRE ALERT !!";  bottom = "Door unlocked";
  } else if (lcdMsgUntil && (long)(millis() - lcdMsgUntil) < 0) {
    top = lcdMsg[0];  bottom = lcdMsg[1];
  } else if (lcdNetStatus) {
    top = "Connecting...";  bottom = lcdNetStatus;
  } else if (enrollActive) {
    long left = (long)(enrollUntil - millis()) / 1000 + 1;
    top = "Enroll: tap card";  bottom = String(left < 0 ? 0 : left) + "s left";
  } else if (pinEntry.length()) {
    top = "PIN: ";
    for (size_t i = 0; i < pinEntry.length(); i++) top += '*';
    bottom = "#=OK  *=Clear";
  } else if (cardPendingUid.length()) {
    long left = (long)(cardPendingUntil - millis()) / 1000 + 1;
    top = "Card OK";  bottom = "Enter PIN " + String(left < 0 ? 0 : left) + "s";
  } else if (currentLockState == UNLOCKED) {
    long left = (long)(AUTO_RELOCK_MS - (millis() - unlockTime)) / 1000 + 1;
    top = "UNLOCKED";  bottom = "Relock in " + String(left < 0 ? 0 : left) + "s";
  } else {
    top = "LOCKED";
    switch (accessMode) {
      case ACCESS_RFID_ONLY:   bottom = "Tap your card";  break;
      case ACCESS_KEYPAD_ONLY:  bottom = "Enter your PIN"; break;
      case ACCESS_RFID_AND_PIN: bottom = "Card, then PIN"; break;
      default:                  bottom = "Card or PIN";    break;
    }
  }
  lcdWriteRow(0, top);
  lcdWriteRow(1, bottom);
}

// Shows a message for `ms`, then the screen returns to the normal status.
void lcdShowMessage(const String& top, const String& bottom, unsigned long ms = LCD_MSG_MS) {
  lcdMsg[0] = top;
  lcdMsg[1] = bottom;
  lcdMsgUntil = millis() + ms;
  if (!lcdMsgUntil) lcdMsgUntil = 1;  // 0 means "no message"
  lcdUpdate(/*force=*/true);
}

// ─── MQTT Publish Helpers ─────────────────────────────────────────────────────
void publishState(const char* state, const char* method, const char* user) {
  JsonDocument doc;
  doc["state"]  = state;
  doc["method"] = method;
  doc["user"]   = user;
  char buf[192];
  serializeJson(doc, buf);
  client.publish(TOPIC_DATA, buf, /*retain=*/true);
}

void publishAlert(const char* event, const char* method, const char* detail) {
  JsonDocument doc;
  doc["event"]  = event;
  doc["method"] = method;
  doc["detail"] = detail;
  char buf[192];
  serializeJson(doc, buf);
  client.publish(TOPIC_ALERTS, buf);
}

// ─── Lock / Unlock ────────────────────────────────────────────────────────────
// Moves the servo under the mutex. Locking is refused while a fire alert is
// active; the check happens under the same mutex fireTask uses, so a fire that
// starts mid-call can never be overridden by a lock.
bool applyLockState(LockState target) {
  xSemaphoreTake(lockMutex, portMAX_DELAY);
  if (target == LOCKED && fireAlertActive) {
    xSemaphoreGive(lockMutex);
    return false;
  }
  servoTarget      = (target == LOCKED) ? SERVO_LOCKED : SERVO_UNLOCKED;  // servoTask ramps there
  currentLockState = target;
  if (target == UNLOCKED) unlockTime = millis();
  xSemaphoreGive(lockMutex);
  return true;
}

void unlock(const char* method, const char* user) {
  applyLockState(UNLOCKED);
  ledGreen();
  if (strcmp(method, "APP") == 0)         lcdShowMessage("Access granted", "Opened from app");
  else if (strcmp(method, "BUTTON") == 0) lcdShowMessage("Door unlocked", "Inside button");
  else                                    lcdShowMessage("Access granted", String("Welcome ") + user);
  buzzerUnlockSong();  // non-blocking; plays out from loop()
  publishState("UNLOCKED", method, user);
  Serial.printf("[UNLOCK] method=%s user=%s\n", method, user);
}

bool lock(const char* method, const char* user) {
  if (!applyLockState(LOCKED)) {
    Serial.printf("[LOCK] refused (fire alert active) method=%s\n", method);
    return false;
  }
  ledOff();
  melodyStop();     // locking cuts the unlock song short
  lcdMsgUntil = 0;  // drop any "Access granted" so LOCKED shows right away
  lcdUpdate(/*force=*/true);
  publishState("LOCKED", method, user);
  Serial.printf("[LOCK] method=%s user=%s\n", method, user);
  return true;
}

void publishAccessDenied(const char* method, const char* detail) {
  ledRed();
  const bool isRfid = strcmp(method, "RFID") == 0;
  const char* why = strcmp(detail, "UNKNOWN_CARD") == 0 ? "Unknown card"
                  : strcmp(detail, "WRONG_PIN") == 0    ? "Wrong PIN"
                  : strcmp(detail, "CARD_FIRST") == 0   ? "Tap card first"
                  : strcmp(detail, "METHOD_DISABLED") == 0
                        ? (isRfid ? "Cards disabled" : "Keypad disabled")
                        : detail;
  lcdShowMessage("ACCESS DENIED", why, 2000);
  buzzerDeny();
  publishAlert("ACCESS_DENIED", method, detail);
  Serial.printf("[DENIED] method=%s detail=%s\n", method, detail);
  delay(2000);
  // Restore indicator to match current lock state
  if (currentLockState == UNLOCKED) ledGreen(); else ledOff();
}

// ─── Access Mode (RFID / Keypad / either / card + PIN) ───────────────────────
const char* accessModeName(AccessMode m) {
  switch (m) {
    case ACCESS_RFID_ONLY:    return "RFID_ONLY";
    case ACCESS_KEYPAD_ONLY:  return "KEYPAD_ONLY";
    case ACCESS_RFID_AND_PIN: return "RFID_AND_PIN";
    default:                  return "BOTH";
  }
}

bool parseAccessMode(const char* s, AccessMode& out) {
  if (strcmp(s, "BOTH") == 0)         { out = ACCESS_BOTH;         return true; }
  if (strcmp(s, "RFID_ONLY") == 0)    { out = ACCESS_RFID_ONLY;    return true; }
  if (strcmp(s, "KEYPAD_ONLY") == 0)  { out = ACCESS_KEYPAD_ONLY;  return true; }
  if (strcmp(s, "RFID_AND_PIN") == 0) { out = ACCESS_RFID_AND_PIN; return true; }
  return false;
}

void loadAccessMode() {
  prefs.begin("doorlock", /*readOnly=*/true);
  String saved = prefs.getString("accessMode", "BOTH");
  prefs.end();
  if (!parseAccessMode(saved.c_str(), accessMode)) accessMode = ACCESS_BOTH;
  Serial.printf("[CONFIG] Access mode (NVS): %s\n", accessModeName(accessMode));
}

void saveAccessMode() {
  prefs.begin("doorlock", /*readOnly=*/false);
  prefs.putString("accessMode", accessModeName(accessMode));
  prefs.end();
}

// method is "RFID" or "KEYPAD".
bool isAccessMethodEnabled(const char* method) {
  if (strcmp(method, "RFID") == 0)   return accessMode != ACCESS_KEYPAD_ONLY;
  if (strcmp(method, "KEYPAD") == 0) return accessMode != ACCESS_RFID_ONLY;
  return true;  // APP / BUTTON are never restricted by access mode
}

// Call this FIRST in the RFID and keypad handlers (Member 3), before checking
// the card / PIN against the allowed users list:
//   if (!requireAccessMethod("RFID")) return;
// Denies and publishes ACCESS_DENIED / METHOD_DISABLED when the method is off.
bool requireAccessMethod(const char* method) {
  if (isAccessMethodEnabled(method)) return true;
  publishAccessDenied(method, "METHOD_DISABLED");
  return false;
}

// ─── Servo ramp task ──────────────────────────────────────────────────────────
// Steps the servo toward servoTarget. Runs in its own task (priority 2, above
// loop()) so the door still moves while loop() is blocked, e.g. during a fire
// while Wi-Fi/MQTT reconnects.
void servoTask(void*) {
  int current = servoTarget;
  for (;;) {
    const int target = servoTarget;
    if (current != target) {
      const int step = min(SERVO_STEP_DEG, abs(target - current));
      current += (target > current) ? step : -step;
      smartLockServo.write(current);
      if (current == target) lcdNeedsReinit = true;  // move finished
    }
    vTaskDelay(pdMS_TO_TICKS(SERVO_STEP_MS));
  }
}

// ─── Flame Sensor (interrupt + dedicated task) ────────────────────────────────
// The ISR only wakes fireTask. fireTask opens the door, drives the alarm, and
// waits for the flame to clear. It runs independently of loop(), so the door
// still opens while loop() is blocked (Wi-Fi/MQTT reconnect, buzzer delays).
// MQTT publishing is left to loop() because PubSubClient is not thread-safe.
void IRAM_ATTR onFlameFalling() {
  BaseType_t woken = pdFALSE;
  vTaskNotifyGiveFromISR(fireTaskHandle, &woken);
  portYIELD_FROM_ISR(woken);
}

void enterFireAlert() {
  xSemaphoreTake(lockMutex, portMAX_DELAY);
  fireAlertActive = true;
  servoTarget      = SERVO_UNLOCKED;
  currentLockState = UNLOCKED;
  unlockTime       = millis();
  xSemaphoreGive(lockMutex);
  pendingFireAlertPublish = true;
  Serial.println("[FIRE] Flame detected! Door unlocked for evacuation.");
}

void exitFireAlert() {
  buzzerTone(0);
  xSemaphoreTake(lockMutex, portMAX_DELAY);
  unlockTime      = millis();  // auto-relock counts 10 s from the clear, not from the fire
  fireAlertActive = false;
  xSemaphoreGive(lockMutex);
  ledGreen();                   // door still unlocked
  pendingFireClearPublish = true;
  Serial.println("[FIRE] Flame cleared. Auto-relock in 10 s.");
}

void fireTask(void*) {
  for (;;) {
    // Wake on the interrupt, or every FIRE_POLL_MS as a backup.
    ulTaskNotifyTake(pdTRUE, pdMS_TO_TICKS(FIRE_POLL_MS));
    if (digitalRead(FLAME_PIN) != LOW) continue;
    vTaskDelay(pdMS_TO_TICKS(FIRE_CONFIRM_MS));
    if (digitalRead(FLAME_PIN) != LOW) continue;  // glitch, not a flame

    enterFireAlert();

    // Alarm: red LED toggles every 250 ms, 3-pulse buzzer burst every second.
    const unsigned long start = millis();
    bool          clearing     = false;
    unsigned long clearSince   = 0;
    bool          buzzing      = false;
    buzzerTone(0);  // cut off any unlock melody that was playing
    for (;;) {
      const unsigned long t     = millis() - start;
      const unsigned long phase = t % 1000;
      setRgbRaw((t / 250) % 2 == 0, false, false);
      const bool buzz = phase < 100 || (phase >= 180 && phase < 280) ||
                        (phase >= 360 && phase < 460);
      if (buzz != buzzing) {  // only touch the buzzer on a change (no re-tuning every tick)
        buzzing = buzz;
        buzzerTone(buzz ? TONE_ALARM : 0);
      }

      // A flickering flame toggles DO, so only clear after FIRE_CLEAR_MS of
      // continuous "no fire"; otherwise auto-relock could re-arm mid-fire.
      if (digitalRead(FLAME_PIN) == HIGH) {
        if (!clearing) { clearing = true; clearSince = millis(); }
        if (millis() - clearSince >= FIRE_CLEAR_MS) break;
      } else {
        clearing = false;
      }
      vTaskDelay(pdMS_TO_TICKS(FIRE_TICK_MS));
    }

    exitFireAlert();
    ulTaskNotifyTake(pdTRUE, 0);  // drop edges that queued up during the alert
  }
}

// Called from loop(): sends fire events once MQTT is available.
void publishPendingFireEvents() {
  if (pendingFireAlertPublish) {
    pendingFireAlertPublish = false;
    publishState("UNLOCKED", "FLAME_SENSOR", "System");
    publishAlert("FIRE_ALERT", "FLAME_SENSOR",
                 "Fire detected — door unlocked for evacuation");
  }
  if (pendingFireClearPublish) {
    pendingFireClearPublish = false;
    publishAlert("FIRE_CLEARED", "FLAME_SENSOR",
                 "No fire detected — door will auto-relock");
  }
}

// ─── Button (Local Override) ──────────────────────────────────────────────────
void readButton() {
  static int           lastRaw    = HIGH;
  static int           stableState = HIGH;
  static unsigned long changeAt   = 0;

  int raw = digitalRead(BUTTON_PIN);
  if (raw != lastRaw) changeAt = millis();
  lastRaw = raw;

  if ((millis() - changeAt) > DEBOUNCE_MS && raw != stableState) {
    stableState = raw;
    if (stableState == LOW) {
      // Toggle lock state
      if (currentLockState == LOCKED) unlock("BUTTON", "Local");
      else                             lock("BUTTON",  "Local");
    }
  }
}

// ─── Allowed Users (.../users sync + NVS cache) ───────────────────────────────
// "a1 b2:c3-d4" → "A1B2C3D4", so app-typed and card-read UIDs compare equal.
String normalizeUid(const char* raw) {
  String out;
  for (const char* p = raw; p && *p; p++) {
    if (isxdigit((unsigned char)*p)) out += (char)toupper((unsigned char)*p);
  }
  return out;
}

// Parses {"users":[{"name","pin","rfidUid"},...]} into allowedUsers.
bool parseUsersJson(const char* json, size_t len) {
  JsonDocument doc;
  if (deserializeJson(doc, json, len)) return false;
  JsonArray arr = doc["users"].as<JsonArray>();
  if (arr.isNull()) return false;

  allowedUsers.clear();
  for (JsonObject u : arr) {
    AllowedUser user;
    user.name    = (const char*)(u["name"] | "User");
    user.pin     = (const char*)(u["pin"] | "");
    user.rfidUid = normalizeUid(u["rfidUid"] | "");
    allowedUsers.push_back(user);
  }
  return true;
}

void loadAllowedUsers() {
  prefs.begin("users", /*readOnly=*/true);
  String json = prefs.getString("json", "");
  prefs.end();
  if (json.length() && parseUsersJson(json.c_str(), json.length())) {
    Serial.printf("[USERS] Loaded %u user(s) from NVS.\n", (unsigned)allowedUsers.size());
  } else {
    Serial.println("[USERS] No cached users yet — add users from the app.");
  }
}

void handleUsersMessage(const byte* payload, unsigned int length) {
  if (!parseUsersJson((const char*)payload, length)) {
    Serial.println("[USERS] Ignored — invalid users JSON.");
    return;
  }
  // Retained message arrives on every reconnect: only write flash if changed.
  String json((const char*)payload, length);
  prefs.begin("users", /*readOnly=*/false);
  if (prefs.getString("json", "") != json) prefs.putString("json", json);
  prefs.end();
  Serial.printf("[USERS] Synced %u user(s).\n", (unsigned)allowedUsers.size());
}

const AllowedUser* findUserByUid(const String& uid) {
  for (auto& u : allowedUsers) if (u.rfidUid.length() && u.rfidUid == uid) return &u;
  return nullptr;
}

const AllowedUser* findUserByPin(const String& pin) {
  for (auto& u : allowedUsers) if (u.pin.length() && u.pin == pin) return &u;
  return nullptr;
}

// ─── Enrollment Mode (app "Scan Card") ───────────────────────────────────────
void publishEnrollResult(const char* status, const String& uid) {
  JsonDocument doc;
  doc["status"] = status;
  if (uid.length()) doc["uid"] = uid;
  char buf[96];
  serializeJson(doc, buf);
  client.publish(TOPIC_ENROLL, buf);
}

void startEnrollment() {
  enrollActive = true;
  enrollUntil  = millis() + ENROLL_TIMEOUT_MS;
  ledBlue();
  Serial.println("[ENROLL] Enrollment mode — tap a card within 30 s.");
}

void endEnrollment() {
  enrollActive = false;
  if (currentLockState == UNLOCKED) ledGreen(); else ledOff();
}

void checkEnrollmentTimeout() {
  if (enrollActive && (long)(millis() - enrollUntil) >= 0) {
    publishEnrollResult("TIMEOUT", "");
    Serial.println("[ENROLL] Timed out — no card tapped.");
    lcdShowMessage("Enroll timed out", "No card tapped");
    endEnrollment();
  }
}

// ─── RFID (RC522) ────────────────────────────────────────────────────────────
void readRfid() {
  static String        lastUid;
  static unsigned long lastAt = 0;

  if (!rfid.PICC_IsNewCardPresent() || !rfid.PICC_ReadCardSerial()) return;

  char hex[3];
  String uid;
  for (byte i = 0; i < rfid.uid.size; i++) {
    snprintf(hex, sizeof(hex), "%02X", rfid.uid.uidByte[i]);
    uid += hex;
  }
  rfid.PICC_HaltA();
  rfid.PCD_StopCrypto1();

  // Same card still on the reader → ignore until it's been away a moment
  if (uid == lastUid && millis() - lastAt < RFID_REPEAT_MS) { lastAt = millis(); return; }
  lastUid = uid;
  lastAt  = millis();
  Serial.printf("[RFID] Card UID: %s\n", uid.c_str());

  if (enrollActive) {
    publishEnrollResult("CAPTURED", uid);
    Serial.printf("[ENROLL] Captured %s — sent to app.\n", uid.c_str());
    endEnrollment();
    lcdShowMessage("Card captured", uid);
    buzzerChime();
    return;
  }

  if (!requireAccessMethod("RFID")) return;
  const AllowedUser* user = findUserByUid(uid);
  if (!user) { publishAccessDenied("RFID", "UNKNOWN_CARD"); return; }

  if (accessMode == ACCESS_RFID_AND_PIN) {
    // First factor OK. The door opens only after this card's owner types their PIN.
    cardPendingUid   = uid;
    cardPendingUntil = millis() + CARD_PIN_WAIT_MS;
    pinEntry = "";  // a half-typed PIN from before the tap must not count
    keyClick();
    lcdUpdate(/*force=*/true);
    Serial.printf("[RFID] Card OK (%s) — waiting for PIN.\n", user->name.c_str());
    return;
  }
  unlock("RFID", user->name.c_str());
}

// RFID_AND_PIN: forget a tapped card whose PIN never came.
void checkCardPinTimeout() {
  if (!cardPendingUid.length() || (long)(millis() - cardPendingUntil) < 0) return;
  cardPendingUid = "";
  pinEntry = "";
  Serial.println("[RFID+PIN] No PIN in time — card must be tapped again.");
  lcdShowMessage("PIN timed out", "Tap card again");
}

// ─── Keypad (4x4) ────────────────────────────────────────────────────────────
// Type the 4-digit PIN (it submits automatically, or press #). * clears.
char scanKeypad() {
  for (int r = 0; r < 4; r++) {
    digitalWrite(KEYPAD_ROW_PINS[r], LOW);
    delayMicroseconds(10);
    for (int c = 0; c < 4; c++) {
      if (digitalRead(KEYPAD_COL_PINS[c]) == LOW) {
        digitalWrite(KEYPAD_ROW_PINS[r], HIGH);
        return KEYPAD_KEYS[r][c];
      }
    }
    digitalWrite(KEYPAD_ROW_PINS[r], HIGH);
  }
  return 0;
}

void keyClick() {
  melodyStop();
  buzzerTone(TONE_BEEP); delay(50); buzzerTone(0);
}

void submitPin() {
  String pin = pinEntry;
  pinEntry = "";
  if (!requireAccessMethod("KEYPAD")) return;

  if (accessMode == ACCESS_RFID_AND_PIN) {
    if (!cardPendingUid.length()) { publishAccessDenied("KEYPAD", "CARD_FIRST"); return; }
    // The PIN must belong to the card's owner, not just to any user.
    const AllowedUser* owner = findUserByUid(cardPendingUid);  // null if deleted meanwhile
    cardPendingUid = "";
    if (owner && owner->pin == pin) unlock("RFID_PIN", owner->name.c_str());
    else                            publishAccessDenied("RFID_PIN", "WRONG_PIN");
    return;
  }

  const AllowedUser* user = findUserByPin(pin);
  if (user) unlock("KEYPAD", user->name.c_str());
  else      publishAccessDenied("KEYPAD", "WRONG_PIN");
}

void readKeypad() {
  static char          lastRaw     = 0;
  static char          reportedKey = 0;
  static unsigned long rawChangedAt = 0;
  static unsigned long lastKeyAt   = 0;

  if (pinEntry.length() && millis() - lastKeyAt > PIN_IDLE_MS) {
    pinEntry = "";
    Serial.println("[KEYPAD] PIN entry timed out — cleared.");
  }

  char k = scanKeypad();
  if (k != lastRaw) { lastRaw = k; rawChangedAt = millis(); }
  if (millis() - rawChangedAt < KEYPAD_DEBOUNCE_MS || k == reportedKey) return;
  reportedKey = k;
  if (!k) return;  // key released

  lastKeyAt = millis();
  keyClick();
  if (k == '*') {
    pinEntry = "";
    Serial.println("[KEYPAD] Cleared.");
  } else if (k == '#') {
    if (pinEntry.length()) submitPin();
  } else if (isdigit((unsigned char)k)) {
    pinEntry += k;
    Serial.printf("[KEYPAD] %u digit(s) entered\n", (unsigned)pinEntry.length());  // never log the PIN
    if (pinEntry.length() >= PIN_LENGTH) submitPin();
  }
  // A–D are unused
}

// ─── Auto-relock ─────────────────────────────────────────────────────────────
void checkAutoRelock() {
  if (fireAlertActive)              return;  // never relock during a fire
  if (currentLockState != UNLOCKED) return;
  if (millis() - unlockTime >= AUTO_RELOCK_MS) {
    if (lock("AUTO_RELOCK", "System")) {
      Serial.println("[AUTO-RELOCK] 10 s elapsed — door locked.");
    }
  }
}

// ─── MQTT Message Handler ─────────────────────────────────────────────────────
void messageHandler(char* topic, byte* payload, unsigned int length) {
  Serial.printf("[MQTT RX] topic=%s\n", topic);

  // ── Users list sync (.../users) ──────────────────────────────────
  if (strcmp(topic, TOPIC_USERS) == 0) {
    handleUsersMessage(payload, length);
    return;
  }

  JsonDocument doc;
  if (deserializeJson(doc, payload, length)) return;

  // ── Device config (.../config, retained) ─────────────────────────
  if (strcmp(topic, TOPIC_CONFIG) == 0) {
    AccessMode mode;
    if (!parseAccessMode(doc["accessMode"] | "", mode)) {
      Serial.println("[CONFIG] Ignored — unknown accessMode.");
      return;
    }
    if (mode != accessMode) {  // retained msg arrives on every reconnect; avoid needless flash writes
      accessMode = mode;
      saveAccessMode();
      cardPendingUid = "";     // a card tapped under the old mode no longer counts
    }
    Serial.printf("[CONFIG] Access mode: %s\n", accessModeName(accessMode));
    return;
  }

  // ── Commands (.../commands) ──────────────────────────────────────
  const char* cmd = doc["command"] | "";

  if (strcmp(cmd, "lock") == 0) {
    lock("APP", doc["actor"] | "admin");  // refused while fire alert is active

  } else if (strcmp(cmd, "unlock") == 0) {
    unlock("APP", doc["actor"] | "admin");

  } else if (strcmp(cmd, "enroll") == 0) {
    startEnrollment();

  } else {
    Serial.printf("[WARNING] Unknown command: %s\n", cmd);
  }
}

// ─── Wi-Fi / MQTT ────────────────────────────────────────────────────────────
const char* wifiStatusName(wl_status_t s) {
  switch (s) {
    case WL_NO_SSID_AVAIL:  return "SSID not found (wrong name, 5 GHz, or out of range)";
    case WL_CONNECT_FAILED: return "connect failed (wrong password or security type)";
    case WL_DISCONNECTED:   return "disconnected (still trying / rejected)";
    case WL_IDLE_STATUS:    return "idle";
    default:                return "unknown";
  }
}

// Why the access point dropped / refused us (ESP-IDF wifi_err_reason_t).
const char* wifiReasonName(uint8_t r) {
  switch (r) {
    case 1:   return "UNSPECIFIED";
    case 2:   return "AUTH_EXPIRE (auth timed out)";
    case 3:   return "AUTH_LEAVE";
    case 4:   return "ASSOC_EXPIRE";
    case 5:   return "ASSOC_TOOMANY (hotspot FULL: too many devices connected)";
    case 6:   return "NOT_AUTHED";
    case 7:   return "NOT_ASSOCED";
    case 8:   return "ASSOC_LEAVE";
    case 15:  return "4WAY_HANDSHAKE_TIMEOUT (usually WRONG PASSWORD)";
    case 23:  return "802_1X_AUTH_FAILED";
    case 200: return "BEACON_TIMEOUT (signal lost)";
    case 201: return "NO_AP_FOUND (SSID not visible / wrong band)";
    case 202: return "AUTH_FAIL (wrong password or unsupported security, e.g. WPA3-only)";
    case 203: return "ASSOC_FAIL (AP refused, e.g. full or MAC filter)";
    case 204: return "HANDSHAKE_TIMEOUT (usually WRONG PASSWORD)";
    case 205: return "CONNECTION_FAIL";
    default:  return "other";
  }
}

const char* wifiAuthName(wifi_auth_mode_t a) {
  switch (a) {
    case WIFI_AUTH_OPEN:            return "open";
    case WIFI_AUTH_WEP:             return "WEP";
    case WIFI_AUTH_WPA_PSK:         return "WPA";
    case WIFI_AUTH_WPA2_PSK:        return "WPA2";
    case WIFI_AUTH_WPA_WPA2_PSK:    return "WPA/WPA2";
    case WIFI_AUTH_WPA2_ENTERPRISE: return "WPA2-Enterprise";
    case WIFI_AUTH_WPA3_PSK:        return "WPA3-only (unsupported?)";
    case WIFI_AUTH_WPA2_WPA3_PSK:   return "WPA2/WPA3";
    default:                        return "?";
  }
}

// Logs each disconnect reason once (the driver retries ~10x/s, so de-duplicate).
void onWiFiDisconnected(WiFiEvent_t, WiFiEventInfo_t info) {
  static uint8_t       lastReason = 0;
  static unsigned long lastAt     = 0;
  const uint8_t r = info.wifi_sta_disconnected.reason;
  if (r == lastReason && millis() - lastAt < 5000) return;
  lastReason = r;
  lastAt     = millis();
  Serial.printf("\n[WiFi] Rejected: reason %u = %s\n", r, wifiReasonName(r));
}

// Lists the 2.4 GHz networks the ESP32 can actually see, to spot SSID typos.
void printVisibleNetworks() {
  WiFi.disconnect();
  delay(100);
  int n = WiFi.scanNetworks();
  Serial.printf("[WiFi] %d network(s) visible:\n", n);
  for (int i = 0; i < n; i++) {
    Serial.printf("[WiFi]   \"%s\"  RSSI %d dBm  ch %d  %s\n",
                  WiFi.SSID(i).c_str(), WiFi.RSSI(i), WiFi.channel(i),
                  wifiAuthName(WiFi.encryptionType(i)));
  }
  WiFi.scanDelete();
}

void connectToWiFi() {
  Serial.printf("[WiFi] Connecting to \"%s\"", WIFI_SSID);
  lcdNetStatus = "Wi-Fi";
  static bool reasonLoggerAdded = false;
  if (!reasonLoggerAdded) {
    WiFi.onEvent(onWiFiDisconnected, ARDUINO_EVENT_WIFI_STA_DISCONNECTED);
    reasonLoggerAdded = true;
  }
  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);  // no hardcoded channel — real hardware
  unsigned long started = millis();
  while (WiFi.status() != WL_CONNECTED) {
    lcdUpdate();  // also shows FIRE ALERT if a fire starts while connecting
    ledYellow();  delay(250);
    ledOff();     delay(250);
    Serial.print(".");
    if (millis() - started > 20000UL) {  // every 20 s: explain and retry
      Serial.printf("\n[WiFi] Not connected: %s\n", wifiStatusName(WiFi.status()));
      printVisibleNetworks();
      Serial.printf("[WiFi] Retrying \"%s\"", WIFI_SSID);
      WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
      started = millis();
    }
  }
  Serial.printf("\n[WiFi] Connected | IP: %s\n", WiFi.localIP().toString().c_str());
  lcdNetStatus = nullptr;
}

void connectToMqtt() {
#if USE_AWS_IOT
  net.setCACert(AWS_CERT_CA);
  net.setCertificate(AWS_CERT_CRT);
  net.setPrivateKey(AWS_CERT_PRIVATE);
#endif

  client.setServer(BROKER_HOST, BROKER_PORT);
  client.setCallback(messageHandler);
  client.setBufferSize(2048);  // larger buffer for AllowedUsers JSON

  Serial.printf("[MQTT] Connecting to %s at %s:%d...\n",
                BROKER_LABEL, BROKER_HOST, BROKER_PORT);
  lcdNetStatus = "MQTT broker";
  lcdUpdate(/*force=*/true);
  while (!client.connect(MQTT_CLIENT_ID)) {
    Serial.printf("[MQTT] code: %d | Retry in 2 s...\n", client.state());
    ledYellow(); delay(1000); lcdUpdate();
    ledOff();    delay(1000); lcdUpdate();
  }

  client.subscribe(TOPIC_COMMANDS);
  client.subscribe(TOPIC_USERS);
  client.subscribe(TOPIC_CONFIG);
  Serial.printf("[MQTT] Connected to %s.\n", BROKER_LABEL);
  lcdNetStatus = nullptr;
}

// ─── Setup ───────────────────────────────────────────────────────────────────
void setup() {
  Serial.begin(115200);
  Serial.println("\n========================================");
  Serial.println("       ESP32 SMART DOOR LOCK v2");
  Serial.println("========================================\n");

  // GPIO init
  pinMode(BUTTON_PIN, INPUT_PULLUP);
  // Internal pull-up as well as the module's own: an unplugged sensor then
  // reads HIGH (= no fire) instead of floating LOW and faking a fire alert.
  pinMode(FLAME_PIN,  INPUT_PULLUP);    // flame sensor DO (active-LOW)
  pinMode(LED_R_PIN,  OUTPUT);
  pinMode(LED_G_PIN,  OUTPUT);
  pinMode(LED_B_PIN,  OUTPUT);
  ledOff();

  // LCD (I2C, 5V from the external supply). Startup text until Wi-Fi begins.
  lcdInit();
  if (lcd) { lcdWriteRow(0, "Smart Door Lock"); lcdWriteRow(1, "Starting..."); }

  lockMutex = xSemaphoreCreateMutex();

  // Servo init. Position at power-up is unknown, so this first move is a
  // direct write; every later move is ramped by servoTask.
  smartLockServo.setPeriodHertz(50);
  smartLockServo.attach(SERVO_PIN, 500, 2400);
  smartLockServo.write(SERVO_LOCKED);
  applyLockState(LOCKED);
  xTaskCreatePinnedToCore(servoTask, "servoTask", 2048, nullptr, 2,
                          nullptr, 1);
  Serial.println("[STARTUP] Servo: LOCKED (0 deg)");

  // Buzzer after the servo, so the servo's PWM channel is already taken
  buzzerInit();

  // Fire protection starts BEFORE Wi-Fi so a fire during boot / no network
  // still opens the door. Priority 3 > loop() (1), same core as loop().
  xTaskCreatePinnedToCore(fireTask, "fireTask", 3072, nullptr, 3,
                          &fireTaskHandle, 1);
  attachInterrupt(digitalPinToInterrupt(FLAME_PIN), onFlameFalling, FALLING);

  // Keypad: rows idle HIGH, columns read (external pull-ups)
  for (int r = 0; r < 4; r++) {
    pinMode(KEYPAD_ROW_PINS[r], OUTPUT);
    digitalWrite(KEYPAD_ROW_PINS[r], HIGH);
  }
  for (int c = 0; c < 4; c++) pinMode(KEYPAD_COL_PINS[c], INPUT);

  // RFID
  SPI.begin();  // VSPI: SCK 18, MISO 19, MOSI 23
  rfid.PCD_Init();
  rfid.PCD_SetAntennaGain(MFRC522::RxGain_max);
  Serial.printf("[RFID] RC522 version: 0x%02X\n",
                rfid.PCD_ReadRegister(MFRC522::VersionReg));

  loadAccessMode();
  loadAllowedUsers();

  connectToWiFi();
  connectToMqtt();

  // Publish initial locked state (retained), unless a fire already opened the door
  if (!fireAlertActive) lock("STARTUP", "System");
  Serial.println("\n[READY] System operational.");
  Serial.println("----------------------------------------");
}

// ─── Loop ────────────────────────────────────────────────────────────────────
void loop() {
  // Reconnect MQTT if disconnected (fireTask keeps working meanwhile)
  if (!client.connected()) {
    Serial.println("[MQTT] Disconnected — reconnecting...");
    ledYellow();
    connectToMqtt();
  }

  client.loop();
  publishPendingFireEvents();

  if (!fireAlertActive) {
    readButton();
    readRfid();
    readKeypad();
    checkEnrollmentTimeout();
    checkCardPinTimeout();
    checkAutoRelock();
  }
  melodyUpdate();
  lcdUpdate();
}
