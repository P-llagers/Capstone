#include <Arduino.h>

#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <PubSubClient.h>
#include <ESP32Servo.h>
#include <ArduinoJson.h>
#include "secrets.h"

#define AWS_IOT_PUBLISH_TOPIC "devices/BEC039-Capstone-Thing-Alsonado/data"
#define AWS_IOT_SUBSCRIBE_TOPIC "devices/BEC039-Capstone-Thing-Alsonado/commands"

WiFiClientSecure net;
PubSubClient client(net);
Servo smartLockServo;

const int SERVO_PIN = 13;
const int BUTTON_PIN = 16;
const int LED_PIN = 2;

const int SERVO_POS_LOCKED = 0;
const int SERVO_POS_UNLOCKED = 90;

enum LockState { LOCKED, UNLOCKED };
LockState currentLockState = LOCKED;

void messageHandler(char* topic, byte* payload, unsigned int length);

void connectToWiFi() {
  Serial.print("[WiFi] Connecting");
  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD, 6);
  while (WiFi.status() != WL_CONNECTED) {
    delay(250);
    Serial.print(".");
  }
  Serial.println();
  Serial.print("[WiFi] Connected | IP: ");
  Serial.println(WiFi.localIP());
}

void connectToAWS() {

  net.setCACert(AWS_CERT_CA);
  net.setCertificate(AWS_CERT_CRT);
  net.setPrivateKey(AWS_CERT_PRIVATE);

  client.setServer(AWS_IOT_ENDPOINT, 8883);
  client.setCallback(messageHandler);

  Serial.println("[AWS] Connecting to IoT Core...");
  while (!client.connect(AWS_IOT_CLIENT_ID)) {
    Serial.print("[AWS] Connection failed | MQTT code: ");
    Serial.print(client.state());
    Serial.println(" | Retrying in 2 seconds...");
    delay(2000);
  }

  if (!client.connected()) {
    Serial.println("[AWS] Connection timed out.");
    return;
  }

  client.subscribe(AWS_IOT_SUBSCRIBE_TOPIC);
  Serial.println("[AWS] Connected to IoT Core");
  Serial.print("[MQTT] Command topic: ");
  Serial.println(AWS_IOT_SUBSCRIBE_TOPIC);
  Serial.print("[MQTT] Status topic:  ");
  Serial.println(AWS_IOT_PUBLISH_TOPIC);
  Serial.println();
}

void publishMessage()
{
  JsonDocument doc;

  doc["status"] = (currentLockState == UNLOCKED) ? "HIGH" : "LOW";

  char jsonBuffer[64];
  serializeJson(doc, jsonBuffer);

  if (client.publish(AWS_IOT_PUBLISH_TOPIC, jsonBuffer)) {
    Serial.print("[MQTT TX] Topic: ");
    Serial.println(AWS_IOT_PUBLISH_TOPIC);
    Serial.print("[MQTT TX] Status sent: ");
    Serial.println(jsonBuffer);
  } else {
    Serial.println("[MQTT TX] Status could not be sent.");
  }
}

void readSensorData() {
  static int lastReading = HIGH;
  static int stableState = HIGH;
  static unsigned long lastChangeTime = 0;
  const unsigned long DEBOUNCE_MS = 50;

  int reading = digitalRead(BUTTON_PIN);

  if (reading != lastReading) {
    lastChangeTime = millis();
  }

  if ((millis() - lastChangeTime) > DEBOUNCE_MS && reading != stableState) {
    stableState = reading;
    if (stableState == LOW) {
      currentLockState = (currentLockState == LOCKED) ? UNLOCKED : LOCKED;
      digitalWrite(LED_PIN, currentLockState == UNLOCKED ? HIGH : LOW);
      Serial.println();
      Serial.print("[BUTTON] Pressed | Requested state: ");
      Serial.println(currentLockState == UNLOCKED ? "UNLOCKED | LED: ON" : "LOCKED | LED: OFF");
      publishMessage();
    }
  }

  lastReading = reading;
}

void messageHandler(char* topic, byte* payload, unsigned int length) {
  Serial.println();
  Serial.print("[MQTT RX] Topic: ");
  Serial.println(topic);
  Serial.print("[MQTT RX] Command received: ");
  Serial.write(payload, length);
  Serial.println();

  JsonDocument doc;
  DeserializationError error = deserializeJson(doc, payload, length);
  if (error) {
    Serial.print("[WARNING] Command ignored | Invalid JSON: ");
    Serial.println(error.c_str());
    return;
  }

  if (!doc["command"].is<const char*>()) {
    Serial.println("[WARNING] Command ignored | Expected a string in \"command\".");
    return;
  }

  const char* command = doc["command"];

  if (strcmp(command, "lock") == 0) {
    smartLockServo.write(SERVO_POS_LOCKED);
    currentLockState = LOCKED;
  } else if (strcmp(command, "unlock") == 0) {
    smartLockServo.write(SERVO_POS_UNLOCKED);
    currentLockState = UNLOCKED;
  } else {
    Serial.print("[WARNING] Command ignored | Unknown command: ");
    Serial.println(command);
    return;
  }

  digitalWrite(LED_PIN, currentLockState == UNLOCKED ? HIGH : LOW);
  Serial.print("[SERVO] Position set: ");
  Serial.println(currentLockState == UNLOCKED ? "90 deg | State: UNLOCKED | LED: ON" : "0 deg | State: LOCKED | LED: OFF");
}

void setup() {
  Serial.begin(115200);
  Serial.println();
  Serial.println("========================================");
  Serial.println("           ESP32 SMART DOOR LOCK");
  Serial.println("========================================");
  Serial.println();

  pinMode(BUTTON_PIN, INPUT_PULLUP);
  pinMode(LED_PIN, OUTPUT);
  digitalWrite(LED_PIN, LOW);

  smartLockServo.setPeriodHertz(50);
  smartLockServo.attach(SERVO_PIN, 500, 2400);
  smartLockServo.write(SERVO_POS_LOCKED);
  Serial.println("[STARTUP] State: LOCKED | Servo: 0 deg | LED: OFF");
  Serial.println();

  connectToWiFi();
  connectToAWS();
  publishMessage();
  Serial.println();
  Serial.println("[READY] Press the button or send an MQTT command.");
  Serial.println("----------------------------------------");
}

void loop() {
  if (!client.connected()) {
    Serial.println();
    Serial.println("[MQTT] Connection lost. Reconnecting...");
    connectToAWS();
  }
  client.loop();
  readSensorData();
  delay(10);
}
