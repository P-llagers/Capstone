#pragma once
#include <pgmspace.h>

// Copy this file to secrets.h and fill in your real credentials.
// NOTE: ESP32 only supports 2.4 GHz Wi-Fi networks.
const char WIFI_SSID[] = "YOUR_24GHZ_WIFI_SSID";
const char WIFI_PASSWORD[] = "YOUR_WIFI_PASSWORD";

// ─── Local Mosquitto broker (default build: env:esp32dev) ────────────────────
// IP of the laptop running Mosquitto. If the laptop hosts the Windows Mobile
// Hotspot, it is always 192.168.137.1. On a phone hotspot, use the laptop's
// IP from `ipconfig` (it can change between sessions).
const char MOSQUITTO_HOST[] = "192.168.137.1";
const int  MOSQUITTO_PORT   = 1883;

// ─── AWS IoT Core (optional build: env:esp32dev-aws) ────────────────────────
const char AWS_IOT_ENDPOINT[] = "YOUR_ENDPOINT-ats.iot.us-west-2.amazonaws.com";

// Must match the Thing name in AWS IoT Core. Used as the MQTT client ID and
// in every topic (devices/<THING_NAME>/...).
#define THING_NAME "Capstone-Device"
#define AWS_IOT_CLIENT_ID THING_NAME

// Amazon Root CA 1
static const char AWS_CERT_CA[] PROGMEM = R"EOF(
-----BEGIN CERTIFICATE-----
PASTE_AMAZON_ROOT_CA_1_HERE
-----END CERTIFICATE-----
)EOF";

// Device Certificate (from AWS IoT Core)
static const char AWS_CERT_CRT[] PROGMEM = R"KEY(
-----BEGIN CERTIFICATE-----
PASTE_DEVICE_CERTIFICATE_HERE
-----END CERTIFICATE-----
)KEY";

// Device Private Key (from AWS IoT Core - NEVER commit to Git)
static const char AWS_CERT_PRIVATE[] PROGMEM = R"KEY(
-----BEGIN RSA PRIVATE KEY-----
PASTE_PRIVATE_KEY_HERE
-----END RSA PRIVATE KEY-----
)KEY";
