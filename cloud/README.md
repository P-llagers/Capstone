# AWS IoT Core Setup (`cloud/`)

This project uses **only AWS IoT Core** on the AWS side (no Lambda, no DynamoDB, no API Gateway, no Cognito).

| Item | Name |
| :--- | :--- |
| Region | `us-west-2` (Oregon) |
| Thing (ESP32) | `Capstone-DoorLock` |
| Device policy | `Capstone-DoorLock-Device-Policy` → [`iot_core/device_policy.json`](iot_core/device_policy.json) |
| App MQTT client ID | `Capstone-DoorLock-App` (the app appends `-NNNN` per session) |
| App policy | `Capstone-DoorLock-App-Policy` → [`iot_core/app_policy.json`](iot_core/app_policy.json) |
| Topic prefix | `devices/Capstone-DoorLock/` |

What each side may do (enforced by the two policies):

| Topic | ESP32 | App |
| :--- | :--- | :--- |
| `.../data`, `.../alerts`, `.../enroll/result`, `.../telemetry` | publish | subscribe |
| `.../commands`, `.../users`, `.../config` | subscribe | publish |

**No Rules are needed.** Messages go directly between the ESP32 and the app; the app writes to Supabase. Do not add a rule that republishes `.../data` to `.../commands`.

---

## 0. Before you start

1. Sign in to the AWS console and switch the region (top right) to **US West (Oregon) us-west-2**.
2. Copy your **12-digit AWS account ID** (top-right account menu).
3. In both JSON files in `iot_core/`, replace every `<YOUR_AWS_ACCOUNT_ID>` with it (keep a copy locally; the account ID is not a secret, but don't commit other people's).
4. Open **IoT Core → Settings** and copy the **Device data endpoint** (looks like `xxxxxxxxxxxxxx-ats.iot.us-west-2.amazonaws.com`). You need it in steps 4 and 5.

## 1. Create the two policies

**IoT Core → Security → Policies → Create policy**

1. Name: `Capstone-DoorLock-Device-Policy`. Switch the policy document to **JSON**, paste `iot_core/device_policy.json` (with your account ID), **Create**.
2. Repeat with name `Capstone-DoorLock-App-Policy` and `iot_core/app_policy.json`.

## 2. Create the Thing + ESP32 certificate

**IoT Core → Manage → All devices → Things → Create things**

1. **Create single thing** → Next.
2. Thing name: `Capstone-DoorLock`. Device Shadow: **No shadow**. Next.
3. Device certificate: **Auto-generate a new certificate (recommended)**. Next.
4. Attach policy: tick **`Capstone-DoorLock-Device-Policy`**. **Create thing**.
5. The download dialog appears **once**. Download all of:
   - Device certificate (`…-certificate.pem.crt`)
   - Private key (`…-private.pem.key`) — **cannot be downloaded again later**
   - Public key (not used, but keep it)
   - Amazon Root CA 1 (`AmazonRootCA1.pem`)
6. **Done**.

## 3. Create the app certificate

**IoT Core → Security → Certificates → Add certificate → Create certificate**

1. **Auto-generate new certificate**, status **Active**. **Create**.
2. Download the device certificate and private key (again, the key is shown only once).
3. Open the new certificate → **Policies** tab → **Attach policies** → tick **`Capstone-DoorLock-App-Policy`** → **Attach**.

The app certificate does not need its own Thing.

## 4. Install the ESP32 credentials

Edit `codebase/secrets.h` (gitignored — never commit it). Start from `codebase/secrets.example.h` if needed:

```cpp
const char AWS_IOT_ENDPOINT[] = "<device data endpoint from step 0>";

#define THING_NAME "Capstone-DoorLock"
#define AWS_IOT_CLIENT_ID THING_NAME
```

Then paste the contents of the three files from step 2 between the raw-string markers:

| Constant | File |
| :--- | :--- |
| `AWS_CERT_CA` | `AmazonRootCA1.pem` |
| `AWS_CERT_CRT` | `…-certificate.pem.crt` |
| `AWS_CERT_PRIVATE` | `…-private.pem.key` |

Optionally keep the downloaded files in `codebase/src/certificates/` (gitignored) as a backup. Build and flash from `codebase/` with `pio run -t upload`.

## 5. Install the app credentials

Copy and rename the files from step 3 into `app/assets/certs/` (gitignored):

| Downloaded file | Save as |
| :--- | :--- |
| `…-certificate.pem.crt` | `app/assets/certs/app-certificate.pem.crt` |
| `…-private.pem.key` | `app/assets/certs/app-private.pem.key` |
| `AmazonRootCA1.pem` | `app/assets/certs/AmazonRootCA1.pem` |

Run the app with your endpoint and Supabase keys:

```sh
flutter run \
  --dart-define=AWS_IOT_ENDPOINT=<device data endpoint> \
  --dart-define=SUPABASE_URL=<your Supabase URL> \
  --dart-define=SUPABASE_ANON_KEY=<your Supabase anon key>
```

`THING_NAME` and `MQTT_CLIENT_ID` already default to `Capstone-DoorLock` / `Capstone-DoorLock-App`.

## 6. Test with the MQTT test client

**IoT Core → Test → MQTT test client** (this uses your console login, not the policies above).

1. **Subscribe** to `devices/Capstone-DoorLock/#`.
2. Power the ESP32. Within a few seconds you should see `.../data` → `{"state":"LOCKED","method":"STARTUP",...}` and, after ~2 s, `.../telemetry`.
3. **Publish** to `devices/Capstone-DoorLock/commands`: `{"command":"unlock","source":"APP","actor":"console"}`. The servo should open and relock 10 s later.
4. **Manage → Retained messages** should list `.../data` and `.../telemetry` (and `.../users` / `.../config` once the app has published them).

If the ESP32 log shows `MQTT code: 5` (not authorized) or the connection drops right after connecting: check that the policy is attached to the certificate, the certificate is **Active**, the account ID in the policy is correct, and `THING_NAME` matches exactly (case-sensitive).

## 7. Clean up the old activity (optional)

The old activity's Thing, certificate, policy, and the `BEC039_Capstone_Rule01_Alsonado` echo rule use different topics and won't interfere, but you can **deactivate** the old certificate and **disable** the old rule so nothing old can connect or republish.
