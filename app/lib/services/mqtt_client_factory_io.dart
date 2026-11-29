import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

import '../config/app_config.dart';

Future<MqttClient> createMqttClient(String clientId) async {
  final client = MqttServerClient.withPort(
    AppConfig.brokerHost,
    clientId,
    AppConfig.brokerPort,
  );

  if (AppConfig.useAws) {
    final caBytes = await rootBundle.load(AppConfig.rootCaAsset);
    final certBytes = await rootBundle.load(AppConfig.clientCertAsset);
    final keyBytes = await rootBundle.load(AppConfig.privateKeyAsset);

    final ctx = SecurityContext(withTrustedRoots: false);
    ctx.setTrustedCertificatesBytes(caBytes.buffer.asUint8List());
    ctx.useCertificateChainBytes(certBytes.buffer.asUint8List());
    ctx.usePrivateKeyBytes(keyBytes.buffer.asUint8List());
    client.secure = true;
    client.securityContext = ctx;
  } else {
    client.secure = false;
  }
  return client;
}
