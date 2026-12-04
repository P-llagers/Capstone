import 'package:flutter/foundation.dart' show kIsWeb;

/// Supabase and MQTT broker configuration for the Flutter companion app.
class AppConfig {
  // Supabase (replace or pass via --dart-define)
  static const String supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://YOUR_PROJECT_REF.supabase.co',
  );
  static const String supabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: 'YOUR_SUPABASE_ANON_KEY',
  );

  /// False when the app was started without env.json, so the placeholder
  /// values above are still in use and every Supabase request would fail.
  static bool get isSupabaseConfigured =>
      !supabaseUrl.contains('YOUR_PROJECT_REF') &&
      !supabaseAnonKey.startsWith('YOUR_');

  // MQTT broker selection: 'mosquitto' (local dev, plain TCP 1883) or 'aws'
  // (AWS IoT Core, mutual TLS 8883). Topics and payloads are identical.
  // Pass --dart-define=MQTT_BROKER=aws to switch.
  static const String mqttBroker = String.fromEnvironment(
    'MQTT_BROKER',
    defaultValue: 'mosquitto',
  );
  static bool get useAws => mqttBroker == 'aws';

  // Local Mosquitto on the laptop. Default host:
  //  - Chrome (Flutter Web) on the same laptop → localhost
  //  - phone/desktop → 192.168.137.1 (laptop running Windows Mobile Hotspot)
  // Override with --dart-define=MOSQUITTO_HOST=<laptop IP> (phone hotspot or
  // home Wi-Fi). Android emulator → 10.0.2.2 reaches the host machine.
  static const String _mosquittoHostOverride =
      String.fromEnvironment('MOSQUITTO_HOST');
  static String get mosquittoHost => _mosquittoHostOverride.isNotEmpty
      ? _mosquittoHostOverride
      : (kIsWeb ? 'localhost' : '192.168.137.1');
  static const int mosquittoPort =
      int.fromEnvironment('MOSQUITTO_PORT', defaultValue: 1883);
  // MQTT over WebSockets, used by Flutter Web (browsers can't do raw TCP).
  static const int mosquittoWsPort =
      int.fromEnvironment('MOSQUITTO_WS_PORT', defaultValue: 9001);

  static String get brokerHost => useAws ? awsIotEndpoint : mosquittoHost;
  static int get brokerPort => useAws
      ? awsIotPort
      : (kIsWeb ? mosquittoWsPort : mosquittoPort);
  static String get brokerLabel => useAws ? 'AWS IoT Core' : 'Mosquitto';

  // AWS IoT Core (replace or pass via --dart-define)
  static const String awsIotEndpoint = String.fromEnvironment(
    'AWS_IOT_ENDPOINT',
    defaultValue: 'YOUR_ENDPOINT-ats.iot.us-west-2.amazonaws.com',
  );
  static const int awsIotPort = 8883;
  static const String mqttClientId = String.fromEnvironment(
    'MQTT_CLIENT_ID',
    defaultValue: 'Capstone-App',
  );
  // Must match the ESP32's THING_NAME (codebase/secrets.h). Also used as
  // device_id in Supabase.
  static const String thingName = String.fromEnvironment(
    'THING_NAME',
    defaultValue: 'Capstone-Device',
  );

  static const String topicPrefix = 'devices/$thingName';
  static const String dataTopic = '$topicPrefix/data';
  static const String alertsTopic = '$topicPrefix/alerts';
  static const String enrollResultTopic = '$topicPrefix/enroll/result';
  static const String commandsTopic = '$topicPrefix/commands';
  static const String usersTopic = '$topicPrefix/users';
  static const String configTopic = '$topicPrefix/config';

  // Fire alert events (arrive on alertsTopic, event field = "FIRE_ALERT" or "FIRE_CLEARED")
  static const String fireAlertEvent   = 'FIRE_ALERT';
  static const String fireClearedEvent = 'FIRE_CLEARED';

  static const String rootCaAsset    = 'assets/certs/AmazonRootCA1.pem';
  static const String clientCertAsset = 'assets/certs/app-certificate.pem.crt';
  static const String privateKeyAsset = 'assets/certs/app-private.pem.key';
}
