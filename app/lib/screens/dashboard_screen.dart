import 'dart:async';
import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../models/access_user.dart';
import '../models/device_settings.dart';
import '../models/lock_status.dart';
import '../services/mqtt_service.dart';
import '../services/supabase_service.dart';
import 'add_user_screen.dart';
import 'login_screen.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final _supabase = SupabaseService();
  final _mqtt = MqttService();
  StreamSubscription<MqttEvent>? _mqttSub;
  StreamSubscription<bool>? _connSub;

  bool _mqttConnected = false;
  String? _mqttError;

  @override
  void initState() {
    super.initState();
    _initMqtt();
  }

  Future<void> _initMqtt() async {
    _connSub = _mqtt.connectionState.listen((connected) {
      if (mounted) setState(() => _mqttConnected = connected);
    });
    _mqttSub = _mqtt.events.listen(_handleMqttEvent);
    try {
      await _mqtt.connect();
      if (mounted) {
        setState(() {
          _mqttConnected = _mqtt.isConnected;
          _mqttError = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _mqttError = e.toString());
    }
  }

  Future<void> _handleMqttEvent(MqttEvent event) async {
    final p = event.payload;
    if (event.topic == AppConfig.dataTopic) {
      await _supabase.recordDeviceState(
        state: (p['state'] ?? 'UNKNOWN').toString(),
        method: (p['method'] ?? 'LOCAL').toString(),
        user: (p['user'] ?? 'System').toString(),
        detail: (p['uid'] ?? '').toString(),
      );
    } else if (event.topic == AppConfig.alertsTopic) {
      final alertEvent = (p['event'] ?? 'ACCESS_DENIED').toString();
      final isFireEvent = alertEvent == AppConfig.fireAlertEvent ||
          alertEvent == AppConfig.fireClearedEvent;
      await _supabase.recordAlert(
        event: alertEvent,
        method: (p['method'] ?? 'UNKNOWN').toString(),
        detail: (p['detail'] ?? '').toString(),
        user: isFireEvent ? 'System' : 'Unauthorized',
      );
      if (alertEvent == AppConfig.fireAlertEvent) {
        await _supabase.openFireAlert();
      } else if (alertEvent == AppConfig.fireClearedEvent) {
        await _supabase.clearFireAlert();
      }
    } else if (event.topic == AppConfig.telemetryTopic) {
      final temperature = (p['temperatureC'] as num?)?.toDouble();
      final humidity = (p['humidity'] as num?)?.toDouble();
      if (temperature != null && humidity != null) {
        await _supabase.recordTelemetry(
          temperatureC: temperature,
          humidity: humidity,
        );
      }
    }
  }

  // Same pattern as allowed_users: write Supabase, then publish (retained)
  // so the ESP32 picks it up now and on every reconnect.
  Future<void> _setAccessMode(AccessMode mode) async {
    try {
      await _supabase.setAccessMode(mode);
      _mqtt.publishAccessMode(mode);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not change access mode: $e')),
      );
    }
  }

  void _sendLockCommand(String cmd) {
    try {
      _mqtt.sendCommand(cmd, actor: _supabase.currentUser?.email);
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('MQTT command failed: $e')),
      );
    }
  }

  Future<void> _deleteUser(AccessUser user) async {
    final updatedUsers = await _supabase.deleteUser(user.userId);
    if (_mqtt.isConnected) {
      _mqtt.publishAllowedUsers(updatedUsers);
    }
  }

  Future<void> _signOut() async {
    await _supabase.signOut();
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
    );
  }

  @override
  void dispose() {
    _mqttSub?.cancel();
    _connSub?.cancel();
    _mqtt.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Smart Door Lock'),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Icon(
              _mqttConnected ? Icons.cloud_done : Icons.cloud_off,
              color: _mqttConnected ? Colors.green : Colors.orange,
            ),
          ),
          IconButton(
            onPressed: _signOut,
            icon: const Icon(Icons.logout),
            tooltip: 'Sign Out',
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => AddUserScreen(supabase: _supabase, mqtt: _mqtt),
          ),
        ),
        icon: const Icon(Icons.person_add),
        label: const Text('Add User'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_mqttError != null)
            Card(
              color: Colors.amber.shade100,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text('${AppConfig.brokerLabel} notice: $_mqttError'),
              ),
            ),
          StreamBuilder<FireAlert?>(
            stream: _supabase.watchLatestFireAlert(),
            builder: (context, snapshot) {
              final alert = snapshot.data;
              if (alert == null || !alert.isActive) {
                return const SizedBox.shrink();
              }
              return Card(
                color: Colors.red.shade100,
                child: ListTile(
                  leading: const Icon(Icons.local_fire_department,
                      color: Colors.red, size: 36),
                  title: const Text('FIRE DETECTED — door unlocked'),
                  subtitle: Text(alert.isAcknowledged
                      ? 'Acknowledged by ${alert.acknowledgedBy ?? 'admin'}'
                      : 'Detected at ${alert.detectedAt}'),
                  trailing: alert.isAcknowledged
                      ? null
                      : TextButton(
                          onPressed: () =>
                              _supabase.acknowledgeFireAlert(alert.id),
                          child: const Text('Acknowledge'),
                        ),
                ),
              );
            },
          ),
          StreamBuilder<LockStatus>(
            stream: _supabase.watchDeviceState(),
            builder: (context, snapshot) {
              final status =
                  snapshot.data ?? const LockStatus(state: 'UNKNOWN');
              final unlocked = status.isUnlocked;
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      Icon(
                        unlocked ? Icons.lock_open : Icons.lock,
                        size: 56,
                        color: unlocked ? Colors.green : Colors.red,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        status.state,
                        style: Theme.of(context).textTheme.headlineMedium,
                      ),
                      if (status.lastUser != null)
                        Text(
                          'Last activity: ${status.lastUser} (${status.lastMethod ?? '-'})',
                        ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.thermostat, size: 20),
                          const SizedBox(width: 4),
                          Text(
                            status.temperatureC == null
                                ? 'Room: no reading yet'
                                : 'Room: ${status.temperatureC!.toStringAsFixed(1)} °C'
                                    ' · ${status.humidity?.toStringAsFixed(0) ?? '-'} % RH',
                          ),
                        ],
                      ),
                      if (status.envUpdatedAt != null)
                        Text(
                          'Updated ${TimeOfDay.fromDateTime(status.envUpdatedAt!.toLocal()).format(context)}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          FilledButton.icon(
                            onPressed: _mqttConnected
                                ? () => _sendLockCommand('unlock')
                                : null,
                            icon: const Icon(Icons.lock_open),
                            label: const Text('Unlock'),
                          ),
                          const SizedBox(width: 12),
                          OutlinedButton.icon(
                            onPressed: _mqttConnected
                                ? () => _sendLockCommand('lock')
                                : null,
                            icon: const Icon(Icons.lock),
                            label: const Text('Lock'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 16),
          Text('Door Access Method',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          StreamBuilder<DeviceSettings>(
            stream: _supabase.watchDeviceSettings(),
            builder: (context, snapshot) {
              final mode = snapshot.data?.accessMode ?? AccessMode.both;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SegmentedButton<AccessMode>(
                    segments: [
                      for (final m in AccessMode.values)
                        ButtonSegment(value: m, label: Text(m.label)),
                    ],
                    selected: {mode},
                    onSelectionChanged: _mqttConnected && snapshot.hasData
                        ? (selection) => _setAccessMode(selection.first)
                        : null,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    switch (mode) {
                      AccessMode.rfidOnly => 'Only RFID cards unlock the door.',
                      AccessMode.keypadOnly =>
                        'Only keypad PINs unlock the door.',
                      AccessMode.both =>
                        'RFID cards or keypad PINs unlock the door.',
                    },
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 16),
          Text('Authorized Users',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          StreamBuilder<List<AccessUser>>(
            stream: _supabase.watchUsers(),
            builder: (context, snapshot) {
              final users = snapshot.data ?? [];
              if (users.isEmpty) {
                return const Text('No authorized users yet.');
              }
              return Column(
                children: [
                  for (final user in users)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.badge_outlined),
                        title: Text(user.name),
                        subtitle: Text(
                          'RFID: ${user.rfidUid.isEmpty ? 'None' : user.rfidUid}',
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => _deleteUser(user),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 16),
          Text('Recent Activity',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          StreamBuilder<List<AccessLog>>(
            stream: _supabase.watchRecentLogs(),
            builder: (context, snapshot) {
              final logs = snapshot.data ?? [];
              return Column(
                children: [
                  for (final log in logs)
                    ListTile(
                      dense: true,
                      leading: Icon(
                        log.event == 'ACCESS_DENIED'
                            ? Icons.warning_amber
                            : Icons.history,
                        color:
                            log.event == 'ACCESS_DENIED' ? Colors.red : null,
                      ),
                      title: Text('${log.event} via ${log.method}'),
                      subtitle: Text('${log.user} • ${log.createdAt}'),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
