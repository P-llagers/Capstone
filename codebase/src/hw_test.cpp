// ─────────────────────────────────────────────────────────────────────────────
// Hardware bring-up test — NO Wi-Fi / MQTT. Tests RGB LED, RC522, keypad, LCD.
//
//   Build + flash + monitor:   pio run -e hwtest -t upload -t monitor
//
// Pins MUST match docs/ARCHITECTURE.md §2 and src/main.cpp.
// Serial commands (type in the monitor, then Enter):
//   l = re-run LED test     r = re-check RC522     k = keypad column check
//   s = RC522 chip self-test     d = I2C scan + LCD test     b = buzzer type test
//   v = servo lock/unlock cycle + sweep
// ─────────────────────────────────────────────────────────────────────────────
#include <Arduino.h>
#include <SPI.h>
#include <MFRC522.h>
#include <Wire.h>
#include <LiquidCrystal_I2C.h>
#include <ESP32Servo.h>

// RGB LED (common cathode, HIGH = on)
const int LED_R_PIN = 25;
const int LED_G_PIN = 26;
const int LED_B_PIN = 27;

// Active buzzer (+ → GPIO 17, – → GND)
const int BUZZER_PIN = 17;

// SG90 servo: signal → GPIO 13, red → external 5V, brown → common GND
const int SERVO_PIN      = 13;
const int SERVO_LOCKED   = 0;   // same angles as main.cpp
const int SERVO_UNLOCKED = 90;

// RC522 (VSPI: SCK 18, MISO 19, MOSI 23)
// RC522 RST is tied to 3V3 (soft reset) — GPIO 22 is the LCD's SCL.
const int RFID_SS_PIN  = 5;

// I2C LCD (PCF8574 backpack, 5V from the external supply)
const int LCD_SDA_PIN = 21;
const int LCD_SCL_PIN = 22;

// 4x4 keypad
const int ROW_PINS[4] = {32, 33, 14, 4};   // outputs
const int COL_PINS[4] = {34, 35, 36, 39};  // input-only, external 10k pull-ups
const char KEYS[4][4] = {
    {'1', '2', '3', 'A'},
    {'4', '5', '6', 'B'},
    {'7', '8', '9', 'C'},
    {'*', '0', '#', 'D'},
};

MFRC522 rfid(RFID_SS_PIN, MFRC522::UNUSED_PIN);

// ─── RGB ─────────────────────────────────────────────────────────────────────
void setRgb(bool r, bool g, bool b) {
  digitalWrite(LED_R_PIN, r);
  digitalWrite(LED_G_PIN, g);
  digitalWrite(LED_B_PIN, b);
}

void testLed() {
  Serial.println("\n[LED] RED → GREEN → BLUE → YELLOW → WHITE → OFF (1 s each)");
  struct { const char* name; bool r, g, b; } steps[] = {
      {"RED", 1, 0, 0},    {"GREEN", 0, 1, 0},  {"BLUE", 0, 0, 1},
      {"YELLOW", 1, 1, 0}, {"WHITE", 1, 1, 1},  {"OFF", 0, 0, 0},
  };
  for (auto& s : steps) {
    Serial.printf("[LED]   %s\n", s.name);
    setRgb(s.r, s.g, s.b);
    delay(1000);
  }
  Serial.println("[LED] If a colour was wrong or missing, check that pin's wire/resistor.");
}

// ─── RC522 ───────────────────────────────────────────────────────────────────
bool rfidOk = false;

void checkRfid() {
  byte v = rfid.PCD_ReadRegister(MFRC522::VersionReg);
  Serial.printf("\n[RFID] Version register: 0x%02X → ", v);
  switch (v) {
    case 0x91: Serial.println("MFRC522 v1.0 OK"); rfidOk = true; break;
    case 0x92: Serial.println("MFRC522 v2.0 OK"); rfidOk = true; break;
    case 0x88: Serial.println("FM17522 clone OK"); rfidOk = true; break;
    case 0x12: Serial.println("clone (0x12) OK"); rfidOk = true; break;
    case 0x00:
    case 0xFF:
      Serial.println("NO RESPONSE — check 3.3V/GND, SDA→5, SCK→18, MOSI→23, MISO→19, RST→3V3.");
      rfidOk = false;
      break;
    default:
      Serial.println("unknown chip, may still work — try tapping a card.");
      rfidOk = true;
  }
  if (rfidOk) {
    rfid.PCD_SetAntennaGain(MFRC522::RxGain_max);  // helps weak clones
    Serial.println("[RFID] Antenna gain set to max. Tap a card/tag FLAT on the reader (< 2 cm)...");
  }
}

// Built-in MFRC522 self-test (genuine v1.0/v2.0 chips only). Re-inits after.
void selfTestRfid() {
  Serial.println("\n[RFID] Running chip self-test...");
  bool ok = rfid.PCD_PerformSelfTest();
  Serial.println(ok ? "[RFID] Self-test PASSED — chip is fine; problem is power/antenna/card."
                    : "[RFID] Self-test FAILED — clone chip (normal for 0x88/0x12) or faulty module.");
  rfid.PCD_Init();
  checkRfid();
}

void pollRfid() {
  if (!rfidOk) return;
  if (!rfid.PICC_IsNewCardPresent() || !rfid.PICC_ReadCardSerial()) return;

  // Same format the firmware/app will use for rfid_uid: "DE AD BE EF"
  String uid;
  for (byte i = 0; i < rfid.uid.size; i++) {
    if (i) uid += ' ';
    if (rfid.uid.uidByte[i] < 0x10) uid += '0';
    uid += String(rfid.uid.uidByte[i], HEX);
  }
  uid.toUpperCase();
  Serial.printf("[RFID] Card UID: %s  (type: %s)\n", uid.c_str(),
                rfid.PICC_GetTypeName(rfid.PICC_GetType(rfid.uid.sak)));
  setRgb(0, 0, 1); delay(300); setRgb(0, 0, 0);

  rfid.PICC_HaltA();
  rfid.PCD_StopCrypto1();
}

// ─── Buzzer ──────────────────────────────────────────────────────────────────
// Tells an active buzzer (beeps on plain DC) from a passive one (needs a tone).
void testBuzzer() {
  Serial.println("\n[BUZZER] Test 1: steady HIGH for 1 s");
  Serial.println("[BUZZER]   loud continuous beep → ACTIVE buzzer | single faint click → PASSIVE");
  digitalWrite(BUZZER_PIN, HIGH); delay(1000); digitalWrite(BUZZER_PIN, LOW);
  delay(800);
  Serial.println("[BUZZER] Test 2: 2.7 kHz tone for 1 s");
  Serial.println("[BUZZER]   loud clear beep here (but not in test 1) → PASSIVE buzzer");
  tone(BUZZER_PIN, 2700);
  delay(1000);
  noTone(BUZZER_PIN);
  pinMode(BUZZER_PIN, OUTPUT);  // hand the pin back to digitalWrite
  digitalWrite(BUZZER_PIN, LOW);
  Serial.println("[BUZZER] Done. Tell which test was loud.");
}

// ─── Servo ───────────────────────────────────────────────────────────────────
// Attached only for the test, then detached, so its PWM channel never clashes
// with tone() in the buzzer test and the servo isn't buzzing/holding at rest.
void servoMove(Servo& s, int angle, const char* label) {
  Serial.printf("[SERVO]   %3d°  %s\n", angle, label);
  s.write(angle);
  delay(1200);
}

void testServo() {
  Serial.println("\n[SERVO] Lock/unlock cycle, then a slow 0→180→0 sweep.");
  Serial.println("[SERVO] If the ESP32 resets or the LED flickers: the servo is on the ESP32's power,");
  Serial.println("[SERVO] not the external 5V, or the external supply's GND isn't shared.");
  Servo s;
  s.setPeriodHertz(50);
  s.attach(SERVO_PIN, 500, 2400);  // same pulse range as main.cpp

  // Each step tests one thing; note which step numbers actually move.
  Serial.println("[SERVO] STEP 1: big jumps 45° <-> 135° (away from the end stops)");
  servoMove(s, 45,  "");
  servoMove(s, 135, "");
  servoMove(s, 45,  "");
  servoMove(s, 135, "");

  Serial.println("[SERVO] STEP 2: big jumps 0° <-> 90° (the real LOCKED/UNLOCKED positions)");
  servoMove(s, SERVO_LOCKED,   "LOCKED");
  servoMove(s, SERVO_UNLOCKED, "UNLOCKED");
  servoMove(s, SERVO_LOCKED,   "LOCKED");
  servoMove(s, SERVO_UNLOCKED, "UNLOCKED");

  Serial.println("[SERVO] STEP 3: small 5° steps 90° -> 0° -> 90°");
  for (int a = 90; a >= 0; a -= 5) { s.write(a); delay(40); }
  delay(800);
  for (int a = 0; a <= 90; a += 5) { s.write(a); delay(40); }
  delay(800);

  Serial.println("[SERVO] STEP 4: full sweep 0° -> 180° -> 0°");
  for (int a = 0; a <= 180; a += 5) { s.write(a); delay(40); }
  for (int a = 180; a >= 0; a -= 5) { s.write(a); delay(40); }
  delay(500);

  s.detach();
  Serial.println("[SERVO] Done. Which STEP numbers moved?");
  Serial.println("[SERVO]   only 3 & 4 (small steps)      → 5V supply too weak for big jumps");
  Serial.println("[SERVO]   1 moves, 2 doesn't            → servo ignores the 0° pulse; range needs trimming");
  Serial.println("[SERVO]   all move                      → fine");
}

// ─── I2C LCD ─────────────────────────────────────────────────────────────────
// Lists every I2C device, then writes a test message if an LCD is at 0x27/0x3F.
void testLcd() {
  Serial.println("\n[LCD] I2C scan (SDA 21, SCL 22):");
  uint8_t lcdAddr = 0;
  int found = 0;
  for (uint8_t a = 1; a < 127; a++) {
    Wire.beginTransmission(a);
    if (Wire.endTransmission() != 0) continue;
    found++;
    Serial.printf("[LCD]   device at 0x%02X\n", a);
    if (a == 0x27 || a == 0x3F) lcdAddr = a;
  }
  if (!found) {
    Serial.println("[LCD] Nothing found — check SDA→21, SCL→22, LCD VCC→external 5V, GND shared with ESP32.");
    return;
  }
  if (!lcdAddr) {
    Serial.println("[LCD] No device at 0x27/0x3F — update LCD_ADDRS in main.cpp to the address above.");
    return;
  }
  static LiquidCrystal_I2C* lcd = nullptr;
  if (!lcd) { lcd = new LiquidCrystal_I2C(lcdAddr, 16, 2); lcd->init(); }
  lcd->backlight();
  lcd->clear();
  lcd->setCursor(0, 0); lcd->print("LCD test OK");
  lcd->setCursor(0, 1); lcd->printf("Addr 0x%02X", lcdAddr);
  Serial.printf("[LCD] Wrote test text at 0x%02X. Blank boxes / no text → turn the blue contrast pot.\n",
                lcdAddr);
}

// ─── Keypad ──────────────────────────────────────────────────────────────────
// With no key pressed every column must read HIGH (thanks to the pull-ups).
void checkKeypadColumns() {
  for (int r = 0; r < 4; r++) digitalWrite(ROW_PINS[r], HIGH);
  delayMicroseconds(50);
  Serial.println("\n[KEYPAD] Column check (no key pressed):");
  bool ok = true;
  for (int c = 0; c < 4; c++) {
    int v = digitalRead(COL_PINS[c]);
    Serial.printf("[KEYPAD]   C%d (GPIO %d) = %s\n", c + 1, COL_PINS[c],
                  v ? "HIGH ok" : "LOW  ← missing 10k pull-up to 3.3V or short");
    if (!v) ok = false;
  }
  Serial.println(ok ? "[KEYPAD] Columns OK. Press each key..."
                    : "[KEYPAD] Fix the LOW columns, else you'll get ghost presses.");
}

char scanKeypad() {
  for (int r = 0; r < 4; r++) {
    digitalWrite(ROW_PINS[r], LOW);
    delayMicroseconds(10);
    for (int c = 0; c < 4; c++) {
      if (digitalRead(COL_PINS[c]) == LOW) {
        digitalWrite(ROW_PINS[r], HIGH);
        return KEYS[r][c];
      }
    }
    digitalWrite(ROW_PINS[r], HIGH);
  }
  return 0;
}

// Non-blocking debounce: report a key once when it has been stable for 30 ms.
char     lastRaw      = 0;
char     reportedKey  = 0;
uint32_t rawChangedAt = 0;

void pollKeypad() {
  char k = scanKeypad();
  if (k != lastRaw) { lastRaw = k; rawChangedAt = millis(); }
  if (millis() - rawChangedAt < 30 || k == reportedKey) return;
  reportedKey = k;
  if (k) {
    Serial.printf("[KEYPAD] Key: %c\n", k);
    setRgb(0, 1, 0); digitalWrite(BUZZER_PIN, HIGH);  // green flash + click
    delay(50);
    digitalWrite(BUZZER_PIN, LOW);
    delay(30);
    setRgb(0, 0, 0);
  }
}

// ─── Setup / Loop ────────────────────────────────────────────────────────────
void setup() {
  Serial.begin(115200);
  delay(500);
  Serial.println("\n==========================================");
  Serial.println("   HARDWARE TEST (no Wi-Fi) — LED/RFID/KEYPAD/LCD");
  Serial.println("==========================================");

  pinMode(LED_R_PIN, OUTPUT);
  pinMode(LED_G_PIN, OUTPUT);
  pinMode(LED_B_PIN, OUTPUT);
  setRgb(0, 0, 0);
  pinMode(BUZZER_PIN, OUTPUT);
  digitalWrite(BUZZER_PIN, LOW);

  for (int r = 0; r < 4; r++) { pinMode(ROW_PINS[r], OUTPUT); digitalWrite(ROW_PINS[r], HIGH); }
  for (int c = 0; c < 4; c++) pinMode(COL_PINS[c], INPUT);

  SPI.begin();  // VSPI default pins: SCK 18, MISO 19, MOSI 23
  rfid.PCD_Init();
  delay(50);

  Wire.begin(LCD_SDA_PIN, LCD_SCL_PIN);

  testLed();
  checkRfid();
  checkKeypadColumns();
  testLcd();
  Serial.println("\n[READY] Commands: l = LED, r = RC522 check, s = RC522 self-test, k = keypad, d = LCD, b = buzzer, v = servo\n");
}

void loop() {
  if (Serial.available()) {
    char c = Serial.read();
    if (c == 'l') testLed();
    if (c == 'r') checkRfid();
    if (c == 'k') checkKeypadColumns();
    if (c == 's') selfTestRfid();
    if (c == 'd') testLcd();
    if (c == 'b') testBuzzer();
    if (c == 'v') testServo();
  }
  pollKeypad();
  pollRfid();
}
