// ─────────────────────────────────────────────────────────────────────────────
// Hardware bring-up test — NO Wi-Fi / MQTT. Tests RGB LED, RC522, keypad.
//
//   Build + flash + monitor:   pio run -e hwtest -t upload -t monitor
//
// Pins MUST match docs/ARCHITECTURE.md §2 and src/main.cpp.
// Serial commands (type in the monitor, then Enter):
//   l = re-run LED test     r = re-check RC522     k = keypad column check
//   s = RC522 chip self-test
// ─────────────────────────────────────────────────────────────────────────────
#include <Arduino.h>
#include <SPI.h>
#include <MFRC522.h>

// RGB LED (common cathode, HIGH = on)
const int LED_R_PIN = 25;
const int LED_G_PIN = 26;
const int LED_B_PIN = 27;

// RC522 (VSPI: SCK 18, MISO 19, MOSI 23)
const int RFID_SS_PIN  = 5;
const int RFID_RST_PIN = 22;

// 4x4 keypad
const int ROW_PINS[4] = {32, 33, 14, 4};   // outputs
const int COL_PINS[4] = {34, 35, 36, 39};  // input-only, external 10k pull-ups
const char KEYS[4][4] = {
    {'1', '2', '3', 'A'},
    {'4', '5', '6', 'B'},
    {'7', '8', '9', 'C'},
    {'*', '0', '#', 'D'},
};

MFRC522 rfid(RFID_SS_PIN, RFID_RST_PIN);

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
      Serial.println("NO RESPONSE — check 3.3V/GND, SDA→5, SCK→18, MOSI→23, MISO→19, RST→22.");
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
    setRgb(0, 1, 0); delay(80); setRgb(0, 0, 0);
  }
}

// ─── Setup / Loop ────────────────────────────────────────────────────────────
void setup() {
  Serial.begin(115200);
  delay(500);
  Serial.println("\n==========================================");
  Serial.println("   HARDWARE TEST (no Wi-Fi) — LED/RFID/KEYPAD");
  Serial.println("==========================================");

  pinMode(LED_R_PIN, OUTPUT);
  pinMode(LED_G_PIN, OUTPUT);
  pinMode(LED_B_PIN, OUTPUT);
  setRgb(0, 0, 0);

  for (int r = 0; r < 4; r++) { pinMode(ROW_PINS[r], OUTPUT); digitalWrite(ROW_PINS[r], HIGH); }
  for (int c = 0; c < 4; c++) pinMode(COL_PINS[c], INPUT);

  SPI.begin();  // VSPI default pins: SCK 18, MISO 19, MOSI 23
  rfid.PCD_Init();
  delay(50);

  testLed();
  checkRfid();
  checkKeypadColumns();
  Serial.println("\n[READY] Commands: l = LED, r = RC522 check, s = RC522 self-test, k = keypad\n");
}

void loop() {
  if (Serial.available()) {
    char c = Serial.read();
    if (c == 'l') testLed();
    if (c == 'r') checkRfid();
    if (c == 'k') checkKeypadColumns();
    if (c == 's') selfTestRfid();
  }
  pollKeypad();
  pollRfid();
}
