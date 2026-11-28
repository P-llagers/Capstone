import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

import '../config/app_config.dart';
import '../models/access_user.dart';
import '../models/device_settings.dart';

class MqttEvent {
  final String topic;
  final Map<String, dynamic> payload;
  const MqttEvent(this.topic, this.payload);
}

class MqttService {
  MqttServerClient? _client;
  final _eventsController = StreamController<MqttEvent>.broadcast();
  final _connectionController = StreamController<bool>.broadcast();

  Stream<MqttEvent> get events => _eventsController.stream;
  Stream<bool> get connectionState => _connectionController.stream;
  bool get isConnected =>
      _client?.connectionStatus?.state == MqttConnectionState.connected;

  Future<void> connect() async {
    if (isConnected) return;

    final clientId =
        '${AppConfig.mqttClientId}-${DateTime.now().millisecondsSinceEpoch % 10000}';
    final client = MqttServerClient.withPort(
      AppConfig.brokerHost,
      clientId,
      AppConfig.brokerPort,
    );

    client.keepAlivePeriod = 30;
    client.autoReconnect = true;
    client.onConnected = () => _connectionController.add(true);
    client.onDisconnected = () => _connectionController.add(false);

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

    client.connectionMessage = MqttConnectMessage()
        .withClientIdentifier(clientId)
        .startClean()
        .withWillQos(MqttQos.atLeastOnce);

    await client.connect();
    _client = client;

    client.subscribe(AppConfig.dataTopic, MqttQos.atLeastOnce);
    client.subscribe(AppConfig.alertsTopic, MqttQos.atLeastOnce);
    client.subscribe(AppConfig.enrollResultTopic, MqttQos.atLeastOnce);
    client.subscribe(AppConfig.telemetryTopic, MqttQos.atLeastOnce);

    client.updates?.listen((messages) {
      for (final msg in messages) {
        final rec = msg.payload as MqttPublishMessage;
        final text =
            MqttPublishPayload.bytesToStringAsString(rec.payload.message);
        try {
          final decoded = jsonDecode(text);
          if (decoded is Map<String, dynamic>) {
            _eventsController.add(MqttEvent(msg.topic, decoded));
          }
        } catch (_) {
          // Ignore malformed JSON payloads
        }
      }
    });
  }

  void sendCommand(String command, {String? actor}) {
    _publishJson(
      AppConfig.commandsTopic,
      {
        'command': command,
        'source': 'APP',
        if (actor != null) 'actor': actor,
      },
      retain: false,
    );
  }

  void publishAllowedUsers(List<AccessUser> users) {
    _publishJson(
      AppConfig.usersTopic,
      {'users': users.map((u) => u.toMqttJson()).toList()},
      retain: true,
    );
  }

  /// Retained so the ESP32 receives the current mode on every boot/reconnect.
  void publishAccessMode(AccessMode mode) {
    _publishJson(
      AppConfig.configTopic,
      {'accessMode': mode.wireValue},
      retain: true,
    );
  }

  void _publishJson(
    String topic,
    Map<String, dynamic> body, {
    required bool retain,
  }) {
    if (!isConnected) {
      throw StateError('Not connected to ${AppConfig.brokerLabel}');
    }
    final builder = MqttClientPayloadBuilder()..addString(jsonEncode(body));
    _client!.publishMessage(
      topic,
      MqttQos.atLeastOnce,
      builder.payload!,
      retain: retain,
    );
  }

  void dispose() {
    _client?.disconnect();
    _eventsController.close();
    _connectionController.close();
  }
}
