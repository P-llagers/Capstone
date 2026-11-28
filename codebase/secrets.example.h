#pragma once
#include <pgmspace.h>

// Copy this file to secrets.h and fill in your real credentials.
// NOTE: ESP32 only supports 2.4 GHz Wi-Fi networks.
const char WIFI_SSID[] = "YOUR_24GHZ_WIFI_SSID";
const char WIFI_PASSWORD[] = "YOUR_WIFI_PASSWORD";

const char AWS_IOT_ENDPOINT[] = "YOUR_ENDPOINT-ats.iot.us-west-2.amazonaws.com";

// Must match the Thing name in AWS IoT Core. Used as the MQTT client ID and
// in every topic (devices/<THING_NAME>/...).
#define THING_NAME "Capstone-DoorLock"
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
