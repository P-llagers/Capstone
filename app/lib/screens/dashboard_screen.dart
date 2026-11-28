import 'dart:async';
import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../models/access_user.dart';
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
      await _supabase.recordAlert(
        event: (p['event'] ?? 'ACCESS_DENIED').toString(),
        method: (p['method'] ?? 'UNKNOWN').toString(),
        detail: (p['detail'] ?? '').toString(),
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
                child: Text('AWS IoT Core notice: $_mqttError'),
              ),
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
