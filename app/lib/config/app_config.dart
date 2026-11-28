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

  // AWS IoT Core
  static const String awsIotEndpoint =
      'a1vzvyrus3qan7-ats.iot.us-west-2.amazonaws.com';
  static const int awsIotPort = 8883;
  static const String mqttClientId = 'BEC039-Capstone-App-Client';
  static const String thingName = 'BEC039-Capstone-Thing-Alsonado';

  static const String topicPrefix = 'devices/$thingName';
  static const String dataTopic = '$topicPrefix/data';
  static const String alertsTopic = '$topicPrefix/alerts';
  static const String enrollResultTopic = '$topicPrefix/enroll/result';
  static const String commandsTopic = '$topicPrefix/commands';
  static const String usersTopic = '$topicPrefix/users';

  static const String rootCaAsset = 'assets/certs/AmazonRootCA1.pem';
  static const String clientCertAsset = 'assets/certs/app-certificate.pem.crt';
  static const String privateKeyAsset = 'assets/certs/app-private.pem.key';
}
