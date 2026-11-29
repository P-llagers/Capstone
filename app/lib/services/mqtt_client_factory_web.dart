import 'package:mqtt_client/mqtt_browser_client.dart';
import 'package:mqtt_client/mqtt_client.dart';

import '../config/app_config.dart';

Future<MqttClient> createMqttClient(String clientId) async {
  if (AppConfig.useAws) {
    // AWS IoT Core needs X.509 client certificates, which browsers can't
    // present from app code. Use a mobile/desktop build for AWS.
    throw UnsupportedError(
      'AWS IoT Core is not supported on Flutter Web. '
      'Use Mosquitto (default) or run on Android/Windows.',
    );
  }
  final client = MqttBrowserClient.withPort(
    'ws://${AppConfig.brokerHost}',
    clientId,
    AppConfig.mosquittoWsPort,
  );
  client.websocketProtocols = MqttClientConstants.protocolsSingleDefault;
  return client;
}
