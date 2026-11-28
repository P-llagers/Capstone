#include <Arduino.h>

#include <WiFi.h>
#include <PubSubClient.h>
#include <ESP32Servo.h>
#include <ArduinoJson.h>
#include <Preferences.h>
#include <DHT.h>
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
#define TOPIC_TELEMETRY TOPIC_PREFIX "/telemetry"

// ─── Hardware Pins ────────────────────────────────────────────────────────────
// (refer to docs/ARCHITECTURE.md for full pinout)
const int SERVO_PIN   = 13;  // SG90 PWM signal (powered by external 5V)
const int BUTTON_PIN  = 16;  // Push button — local override (INPUT_PULLUP)
const int BUZZER_PIN  = 17;  // Active buzzer
const int LED_R_PIN   = 25;  // RGB LED — Red
const int LED_G_PIN   = 26;  // RGB LED — Green
const int LED_B_PIN   = 27;  // RGB LED — Blue
const int FLAME_PIN   = 15;  // Flame sensor DO (active-LOW, HIGH = no fire) — interrupt
const int DHT_PIN     = 21;  // DHT data (10 kΩ pull-up to 3.3V if using a bare sensor)

#define DHT_TYPE DHT11       // change to DHT22 if using a DHT22 / AM2302

// ─── Servo Positions ──────────────────────────────────────────────────────────
const int SERVO_LOCKED   = 0;
const int SERVO_UNLOCKED = 90;

// ─── Timing Constants ─────────────────────────────────────────────────────────
const unsigned long DEBOUNCE_MS      = 50;
const unsigned long AUTO_RELOCK_MS   = 10000UL;  // 10 s auto-relock
const unsigned long FIRE_CONFIRM_MS  = 50;       // flame must still read LOW after this (rejects glitches)
const unsigned long FIRE_CLEAR_MS    = 5000UL;   // flame must be gone this long before the alert clears
const unsigned long FIRE_POLL_MS     = 200;      // backup poll in case an interrupt edge was missed
const unsigned long FIRE_TICK_MS     = 20;       // fire LED/buzzer pattern resolution
const unsigned long DHT_INTERVAL_MS  = 30000UL;  // publish room temperature every 30 s
const unsigned long DHT_RETRY_MS     = 5000UL;   // retry sooner after a failed read

// ─── State ────────────────────────────────────────────────────────────────────
enum LockState { LOCKED, UNLOCKED };
volatile LockState     currentLockState = LOCKED;
volatile unsigned long unlockTime       = 0;      // millis() when last unlocked (for auto-relock)

// Fire state is owned by fireTask; loop() only reads it and publishes pending events.
volatile bool fireAlertActive          = false;
volatile bool pendingFireAlertPublish  = false;
volatile bool pendingFireClearPublish  = false;

// Which credentials may open the door. Set from the app via the retained
// .../config message and cached in NVS so it survives reboots and offline boots.
enum AccessMode { ACCESS_BOTH, ACCESS_RFID_ONLY, ACCESS_KEYPAD_ONLY };
AccessMode accessMode = ACCESS_BOTH;

// ─── Globals ──────────────────────────────────────────────────────────────────
#if USE_AWS_IOT
WiFiClientSecure  net;   // the single TLS connection (AWS IoT Core)
#else
WiFiClient        net;   // plain TCP to local Mosquitto
#endif
PubSubClient      client(net);
Servo             smartLockServo;
Preferences       prefs;
DHT               dht(DHT_PIN, DHT_TYPE);
SemaphoreHandle_t lockMutex      = nullptr;  // guards servo + currentLockState
TaskHandle_t      fireTaskHandle = nullptr;

// ─── Forward Declarations ─────────────────────────────────────────────────────
void connectToMqtt();
void messageHandler(char* topic, byte* payload, unsigned int length);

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
// Short double-chime: ACCESS GRANTED
void buzzerChime() {
  if (fireAlertActive) return;
  digitalWrite(BUZZER_PIN, HIGH); delay(100);
  digitalWrite(BUZZER_PIN, LOW);  delay(80);
  digitalWrite(BUZZER_PIN, HIGH); delay(100);
  digitalWrite(BUZZER_PIN, LOW);
}
// Long single buzz: ACCESS DENIED
void buzzerDeny() {
  if (fireAlertActive) return;
  digitalWrite(BUZZER_PIN, HIGH); delay(800);
  digitalWrite(BUZZER_PIN, LOW);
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
  smartLockServo.write(target == LOCKED ? SERVO_LOCKED : SERVO_UNLOCKED);
  currentLockState = target;
  if (target == UNLOCKED) unlockTime = millis();
  xSemaphoreGive(lockMutex);
  return true;
}

void unlock(const char* method, const char* user) {
  applyLockState(UNLOCKED);
  ledGreen();
  buzzerChime();
  publishState("UNLOCKED", method, user);
  Serial.printf("[UNLOCK] method=%s user=%s\n", method, user);
}

bool lock(const char* method, const char* user) {
  if (!applyLockState(LOCKED)) {
    Serial.printf("[LOCK] refused (fire alert active) method=%s\n", method);
    return false;
  }
  ledOff();
  publishState("LOCKED", method, user);
  Serial.printf("[LOCK] method=%s user=%s\n", method, user);
  return true;
}

void publishAccessDenied(const char* method, const char* detail) {
  ledRed();
  buzzerDeny();
  publishAlert("ACCESS_DENIED", method, detail);
  Serial.printf("[DENIED] method=%s detail=%s\n", method, detail);
  delay(2000);
  // Restore indicator to match current lock state
  if (currentLockState == UNLOCKED) ledGreen(); else ledOff();
}

// ─── Access Mode (RFID / Keypad / Both) ───────────────────────────────────────
const char* accessModeName(AccessMode m) {
  switch (m) {
    case ACCESS_RFID_ONLY:   return "RFID_ONLY";
    case ACCESS_KEYPAD_ONLY: return "KEYPAD_ONLY";
    default:                 return "BOTH";
  }
}

bool parseAccessMode(const char* s, AccessMode& out) {
  if (strcmp(s, "BOTH") == 0)        { out = ACCESS_BOTH;        return true; }
  if (strcmp(s, "RFID_ONLY") == 0)   { out = ACCESS_RFID_ONLY;   return true; }
  if (strcmp(s, "KEYPAD_ONLY") == 0) { out = ACCESS_KEYPAD_ONLY; return true; }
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
  smartLockServo.write(SERVO_UNLOCKED);
  currentLockState = UNLOCKED;
  unlockTime       = millis();
  xSemaphoreGive(lockMutex);
  pendingFireAlertPublish = true;
  Serial.println("[FIRE] Flame detected! Door unlocked for evacuation.");
}

void exitFireAlert() {
  digitalWrite(BUZZER_PIN, LOW);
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
    for (;;) {
      const unsigned long t     = millis() - start;
      const unsigned long phase = t % 1000;
      setRgbRaw((t / 250) % 2 == 0, false, false);
      const bool buzz = phase < 100 || (phase >= 180 && phase < 280) ||
                        (phase >= 360 && phase < 460);
      digitalWrite(BUZZER_PIN, buzz ? HIGH : LOW);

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

// ─── Room Temperature (DHT) ───────────────────────────────────────────────────
void readAndPublishDht() {
  static unsigned long nextAt = 2000;  // DHT needs ~2 s after power-up
  if ((long)(millis() - nextAt) < 0) return;

  const float humidity    = dht.readHumidity();
  const float temperature = dht.readTemperature();  // °C
  if (isnan(humidity) || isnan(temperature)) {
    Serial.println("[DHT] Read failed — check wiring / DHT_TYPE.");
    nextAt = millis() + DHT_RETRY_MS;
    return;
  }
  nextAt = millis() + DHT_INTERVAL_MS;

  JsonDocument doc;
  doc["temperatureC"] = serialized(String(temperature, 1));
  doc["humidity"]     = serialized(String(humidity, 1));
  char buf[96];
  serializeJson(doc, buf);
  client.publish(TOPIC_TELEMETRY, buf, /*retain=*/true);
  Serial.printf("[DHT] %.1f C  %.1f %%RH\n", temperature, humidity);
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
    // TODO(Member 3): parse and persist to Preferences (NVS)
    Serial.println("[USERS] Received updated AllowedUsers list.");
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
    // TODO(Member 3): enter enrollment mode (Blue LED, wait for RFID tap)
    ledBlue();
    Serial.println("[ENROLL] Enrollment mode started — tap card.");

  } else {
    Serial.printf("[WARNING] Unknown command: %s\n", cmd);
  }
}

// ─── Wi-Fi / MQTT ────────────────────────────────────────────────────────────
void connectToWiFi() {
  Serial.print("[WiFi] Connecting");
  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);  // no hardcoded channel — real hardware
  while (WiFi.status() != WL_CONNECTED) {
    ledYellow();  delay(250);
    ledOff();     delay(250);
    Serial.print(".");
  }
  Serial.printf("\n[WiFi] Connected | IP: %s\n", WiFi.localIP().toString().c_str());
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
  while (!client.connect(MQTT_CLIENT_ID)) {
    Serial.printf("[MQTT] code: %d | Retry in 2 s...\n", client.state());
    ledYellow(); delay(1000); ledOff(); delay(1000);
  }

  client.subscribe(TOPIC_COMMANDS);
  client.subscribe(TOPIC_USERS);
  client.subscribe(TOPIC_CONFIG);
  Serial.printf("[MQTT] Connected to %s.\n", BROKER_LABEL);
}

// ─── Setup ───────────────────────────────────────────────────────────────────
void setup() {
  Serial.begin(115200);
  Serial.println("\n========================================");
  Serial.println("       ESP32 SMART DOOR LOCK v2");
  Serial.println("========================================\n");

  // GPIO init
  pinMode(BUTTON_PIN, INPUT_PULLUP);
  pinMode(FLAME_PIN,  INPUT);           // flame sensor DO (module has its own pull-up)
  pinMode(LED_R_PIN,  OUTPUT);
  pinMode(LED_G_PIN,  OUTPUT);
  pinMode(LED_B_PIN,  OUTPUT);
  pinMode(BUZZER_PIN, OUTPUT);
  ledOff();
  digitalWrite(BUZZER_PIN, LOW);

  lockMutex = xSemaphoreCreateMutex();

  // Servo init
  smartLockServo.setPeriodHertz(50);
  smartLockServo.attach(SERVO_PIN, 500, 2400);
  applyLockState(LOCKED);
  Serial.println("[STARTUP] Servo: LOCKED (0 deg)");

  // Fire protection starts BEFORE Wi-Fi so a fire during boot / no network
  // still opens the door. Priority 3 > loop() (1), same core as loop().
  xTaskCreatePinnedToCore(fireTask, "fireTask", 3072, nullptr, 3,
                          &fireTaskHandle, 1);
  attachInterrupt(digitalPinToInterrupt(FLAME_PIN), onFlameFalling, FALLING);

  dht.begin();
  loadAccessMode();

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
    checkAutoRelock();
  }

  readAndPublishDht();
}
