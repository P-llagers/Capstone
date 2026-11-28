/// Supabase and AWS IoT Core configuration for the Flutter companion app.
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

  // AWS IoT Core (replace or pass via --dart-define)
  static const String awsIotEndpoint = String.fromEnvironment(
    'AWS_IOT_ENDPOINT',
    defaultValue: 'YOUR_ENDPOINT-ats.iot.us-west-2.amazonaws.com',
  );
  static const int awsIotPort = 8883;
  static const String mqttClientId = String.fromEnvironment(
    'MQTT_CLIENT_ID',
    defaultValue: 'Capstone-DoorLock-App',
  );
  // Must match the ESP32's THING_NAME (codebase/secrets.h). Also used as
  // device_id in Supabase.
  static const String thingName = String.fromEnvironment(
    'THING_NAME',
    defaultValue: 'Capstone-DoorLock',
  );

  static const String topicPrefix = 'devices/$thingName';
  static const String dataTopic = '$topicPrefix/data';
  static const String alertsTopic = '$topicPrefix/alerts';
  static const String enrollResultTopic = '$topicPrefix/enroll/result';
  static const String commandsTopic = '$topicPrefix/commands';
  static const String usersTopic = '$topicPrefix/users';
  static const String configTopic = '$topicPrefix/config';
  static const String telemetryTopic = '$topicPrefix/telemetry';

  // Fire alert events (arrive on alertsTopic, event field = "FIRE_ALERT" or "FIRE_CLEARED")
  static const String fireAlertEvent   = 'FIRE_ALERT';
  static const String fireClearedEvent = 'FIRE_CLEARED';

  static const String rootCaAsset    = 'assets/certs/AmazonRootCA1.pem';
  static const String clientCertAsset = 'assets/certs/app-certificate.pem.crt';
  static const String privateKeyAsset = 'assets/certs/app-private.pem.key';
}
