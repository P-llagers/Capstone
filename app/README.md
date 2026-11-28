# Flutter Companion App (`app/`) — Member 2

Companion app built with **Flutter**, **Supabase** (PostgreSQL + Auth + Realtime), and **AWS IoT Core** (MQTT over TLS port `8883`).

> [!NOTE]
> Direct X.509 TLS MQTT connections on port `8883` run on **Android, iOS, Windows, and macOS**. They do not work on Flutter Web (`chrome`).

## Setup Instructions

1. From inside `app/`, generate the Flutter platform folders (`android/`, `ios/`):
   ```bash
   flutter create . --project-name smart_lock_app
   ```
   *(Already done: `android/`, `ios/`, `windows/` are generated.)*
2. Install packages:
   ```bash
   flutter pub get
   ```
3. Configure **Supabase**:
   - Run `../supabase/schema.sql` in the Supabase SQL Editor.
   - Set `supabaseUrl` and `supabaseAnonKey` in `lib/config/app_config.dart` (or pass `--dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...` when running).
4. Copy your **AWS IoT Core** certificates into `app/assets/certs/`:
   - `AmazonRootCA1.pem` (copy from `../codebase/src/certificates/AmazonRootCA1.pem`)
   - `app-certificate.pem.crt` (from AWS IoT Core)
   - `app-private.pem.key` (from AWS IoT Core)
5. Choose the MQTT broker (topics and payloads are the same for both):
   - **Local Mosquitto (default, for testing):** plain TCP on port `1883`, no certificates needed.
     ```bash
     flutter run --dart-define=MOSQUITTO_HOST=192.168.x.x   # laptop IP; defaults to 192.168.137.1 (Windows Mobile Hotspot)
     ```
   - **AWS IoT Core:** mutual TLS on port `8883`, uses the certificates from step 4.
     ```bash
     flutter run --dart-define=MQTT_BROKER=aws --dart-define=AWS_IOT_ENDPOINT=xxxx-ats.iot.us-west-2.amazonaws.com
     ```
6. Run on your connected phone/emulator:
   ```bash
   flutter run
   ```
