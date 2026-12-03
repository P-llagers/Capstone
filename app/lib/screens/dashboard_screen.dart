import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../models/access_user.dart';
import '../models/device_settings.dart';
import '../models/lock_status.dart';
import '../services/mqtt_service.dart';
import '../services/supabase_service.dart';
import '../theme/cyber.dart';
import '../utils/format.dart';
import '../widgets/cyber_background.dart';
import '../widgets/hud_widgets.dart';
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
    const gap = SizedBox(height: 16);
    const sectionGap = SizedBox(height: 28);
    const labelGap = SizedBox(height: 12);

    return Scaffold(
      appBar: AppBar(
        title: const Text('SMART DOOR LOCK'),
        actions: [
          _ConnectionBadge(connected: _mqttConnected),
          IconButton(
            onPressed: _signOut,
            icon: const Icon(Icons.logout_rounded),
            tooltip: 'Sign out',
          ),
          const SizedBox(width: 4),
        ],
      ),
      floatingActionButton: NeonButton(
        label: 'Add user',
        icon: Icons.person_add_alt_1_rounded,
        color: Cyber.magenta,
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => AddUserScreen(supabase: _supabase, mqtt: _mqtt),
          ),
        ),
      ),
      body: Stack(
        children: [
          const Positioned.fill(child: CyberBackground(rain: false)),
          LayoutBuilder(
            builder: (context, constraints) {
              // Keep a readable column on wide screens (Chrome on a laptop).
              final side = math.max(16.0, (constraints.maxWidth - 720) / 2);
              return ListView(
                padding: EdgeInsets.fromLTRB(side, 20, side, 120),
                children: [
                  if (_mqttError != null) ...[
                    HudNotice(
                      color: Cyber.yellow,
                      icon: Icons.wifi_off_rounded,
                      message: '${AppConfig.brokerLabel}: $_mqttError',
                    ),
                    gap,
                  ],
                  StreamBuilder<FireAlert?>(
                    stream: _supabase.watchLatestFireAlert(),
                    builder: (context, snapshot) {
                      final alert = snapshot.data;
                      if (alert == null || !alert.isActive) {
                        return const SizedBox.shrink();
                      }
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: _FireBanner(
                          alert: alert,
                          onAcknowledge: () =>
                              _supabase.acknowledgeFireAlert(alert.id),
                        ),
                      );
                    },
                  ),
                  StreamBuilder<LockStatus>(
                    stream: _supabase.watchDeviceState(),
                    builder: (context, snapshot) => _LockCard(
                      status:
                          snapshot.data ?? const LockStatus(state: 'UNKNOWN'),
                      connected: _mqttConnected,
                      onUnlock: () => _sendLockCommand('unlock'),
                      onLock: () => _sendLockCommand('lock'),
                    ),
                  ),
                  sectionGap,
                  const SectionLabel('Door access method'),
                  labelGap,
                  StreamBuilder<DeviceSettings>(
                    stream: _supabase.watchDeviceSettings(),
                    builder: (context, snapshot) => _AccessModePicker(
                      mode: snapshot.data?.accessMode ?? AccessMode.both,
                      enabled: _mqttConnected && snapshot.hasData,
                      onChanged: _setAccessMode,
                    ),
                  ),
                  sectionGap,
                  const SectionLabel('Authorized users'),
                  labelGap,
                  StreamBuilder<List<AccessUser>>(
                    stream: _supabase.watchUsers(),
                    builder: (context, snapshot) => _UserList(
                      users: snapshot.data ?? const [],
                      onDelete: _deleteUser,
                    ),
                  ),
                  sectionGap,
                  const SectionLabel('Recent activity'),
                  labelGap,
                  StreamBuilder<List<AccessLog>>(
                    stream: _supabase.watchRecentLogs(),
                    builder: (context, snapshot) =>
                        _ActivityList(logs: snapshot.data ?? const []),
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

class _ConnectionBadge extends StatelessWidget {
  const _ConnectionBadge({required this.connected});

  final bool connected;

  @override
  Widget build(BuildContext context) {
    final color = connected ? Cyber.green : Cyber.yellow;
    return Tooltip(
      message: connected
          ? 'Connected to ${AppConfig.brokerLabel}'
          : 'Not connected to ${AppConfig.brokerLabel}',
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 14),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: ShapeDecoration(
          color: Color.alphaBlend(color.withValues(alpha: 0.1), Cyber.black),
          shape: Cyber.chamfer(5, side: BorderSide(color: color, width: 1.2)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(color: color.withValues(alpha: 0.8), blurRadius: 8),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              connected ? 'ONLINE' : 'OFFLINE',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.5,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FireBanner extends StatelessWidget {
  const _FireBanner({required this.alert, required this.onAcknowledge});

  final FireAlert alert;
  final VoidCallback onAcknowledge;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return HudCard(
      accent: Cyber.red,
      glow: true,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const HazardStripe(),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const HudIconBox(
                      icon: Icons.local_fire_department_rounded,
                      color: Cyber.red,
                      size: 52,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'FIRE DETECTED',
                            style: text.titleLarge?.copyWith(
                              color: Cyber.red,
                              shadows: Cyber.glow(Cyber.red),
                            ),
                          ),
                          Text(
                            'Door unlocked for evacuation',
                            style: text.bodyMedium?.copyWith(
                              color: Cyber.textBright,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            alert.isAcknowledged
                                ? 'Acknowledged by '
                                    '${alert.acknowledgedBy ?? 'admin'}'
                                : 'Detected '
                                    '${formatTimestamp(alert.detectedAt)}',
                            style: text.bodySmall
                                ?.copyWith(color: Cyber.textMuted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (!alert.isAcknowledged) ...[
                  const SizedBox(height: 14),
                  NeonButton(
                    label: 'Acknowledge',
                    icon: Icons.check_rounded,
                    color: Cyber.yellow,
                    compact: true,
                    onPressed: onAcknowledge,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LockCard extends StatelessWidget {
  const _LockCard({
    required this.status,
    required this.connected,
    required this.onUnlock,
    required this.onLock,
  });

  final LockStatus status;
  final bool connected;
  final VoidCallback onUnlock;
  final VoidCallback onLock;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final state = status.state.toUpperCase();
    final (accent, icon) = switch (state) {
      'UNLOCKED' => (Cyber.green, Icons.lock_open_rounded),
      'LOCKED' => (Cyber.cyan, Icons.lock_rounded),
      'FIRE_ALERT' => (Cyber.red, Icons.local_fire_department_rounded),
      _ => (Cyber.textMuted, Icons.help_outline_rounded),
    };

    return HudCard(
      accent: accent,
      glow: true,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              HudIconBox(icon: icon, color: accent, size: 64),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '// DOOR STATUS',
                      style: text.labelMedium?.copyWith(
                        color: Cyber.textMuted,
                        letterSpacing: 1.5,
                      ),
                    ),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        state.replaceAll('_', ' '),
                        style: text.headlineMedium?.copyWith(
                          color: accent,
                          shadows: Cyber.glow(accent, blur: 30),
                        ),
                      ),
                    ),
                    if (status.lastUser != null)
                      Text(
                        '${status.lastUser} · ${status.lastMethod ?? '-'}',
                        style: text.bodyMedium?.copyWith(color: Cyber.text),
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: NeonButton(
                  label: 'Unlock',
                  icon: Icons.lock_open_rounded,
                  expand: true,
                  onPressed: connected ? onUnlock : null,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: NeonButton(
                  label: 'Lock',
                  icon: Icons.lock_rounded,
                  color: Cyber.cyan,
                  ghost: true,
                  expand: true,
                  onPressed: connected ? onLock : null,
                ),
              ),
            ],
          ),
          if (!connected) ...[
            const SizedBox(height: 12),
            Text(
              'Connect to the broker to control the door.',
              style: text.bodySmall?.copyWith(color: Cyber.textMuted),
            ),
          ],
        ],
      ),
    );
  }
}

class _AccessModePicker extends StatelessWidget {
  const _AccessModePicker({
    required this.mode,
    required this.enabled,
    required this.onChanged,
  });

  final AccessMode mode;
  final bool enabled;
  final ValueChanged<AccessMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final m in AccessMode.values)
              NeonButton(
                label: m.label,
                icon: m == mode ? Icons.check_rounded : null,
                ghost: m != mode,
                compact: true,
                onPressed: enabled
                    ? () {
                        if (m != mode) onChanged(m);
                      }
                    : null,
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text.rich(
          TextSpan(children: [
            const TextSpan(text: '> ', style: TextStyle(color: Cyber.green)),
            TextSpan(text: mode.description),
          ]),
          semanticsLabel: mode.description,
          style: text.bodyMedium,
        ),
        if (!enabled)
          Text(
            'Connect to the broker to change this.',
            style: text.bodySmall?.copyWith(color: Cyber.textMuted),
          ),
      ],
    );
  }
}

class _UserList extends StatelessWidget {
  const _UserList({required this.users, required this.onDelete});

  final List<AccessUser> users;
  final ValueChanged<AccessUser> onDelete;

  static const _accents = [Cyber.green, Cyber.cyan, Cyber.magenta, Cyber.yellow];

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    if (users.isEmpty) {
      return HudCard(
        child: Text(
          'No authorized users yet. Tap ADD USER to register one.',
          style: text.bodyMedium?.copyWith(color: Cyber.textMuted),
        ),
      );
    }
    return Column(
      children: [
        for (final (i, user) in users.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: HudCard(
              padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
              child: Row(
                children: [
                  HudIconBox(
                    label: user.name.isEmpty ? '?' : user.name[0].toUpperCase(),
                    color: _accents[i % _accents.length],
                    size: 44,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          user.name,
                          style: text.titleMedium
                              ?.copyWith(color: Cyber.textBright),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          user.rfidUid.isEmpty
                              ? 'PIN only · no card'
                              : 'Card ${user.rfidUid}',
                          style:
                              text.bodySmall?.copyWith(color: Cyber.textMuted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline_rounded),
                    tooltip: 'Remove ${user.name}',
                    style: IconButton.styleFrom(foregroundColor: Cyber.red),
                    onPressed: () => onDelete(user),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _ActivityList extends StatelessWidget {
  const _ActivityList({required this.logs});

  final List<AccessLog> logs;

  @override
  Widget build(BuildContext context) {
    if (logs.isEmpty) {
      return HudCard(
        child: Text(
          'No activity yet.',
          style: Theme.of(context)
              .textTheme
              .bodyMedium
              ?.copyWith(color: Cyber.textMuted),
        ),
      );
    }
    return HudCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (final (i, log) in logs.indexed) ...[
            if (i > 0) const Divider(),
            _LogRow(log: log),
          ],
        ],
      ),
    );
  }
}

class _LogRow extends StatelessWidget {
  const _LogRow({required this.log});

  final AccessLog log;

  static (Color, IconData) _styleFor(String event) => switch (event) {
        'UNLOCKED' => (Cyber.green, Icons.lock_open_rounded),
        'LOCKED' => (Cyber.cyan, Icons.lock_rounded),
        'ACCESS_DENIED' => (Cyber.magenta, Icons.block_rounded),
        'FIRE_ALERT' => (Cyber.red, Icons.local_fire_department_rounded),
        'FIRE_CLEARED' => (Cyber.yellow, Icons.check_circle_outline_rounded),
        _ => (Cyber.textMuted, Icons.history_rounded),
      };

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final (accent, icon) = _styleFor(log.event);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          HudIconBox(icon: icon, color: accent, size: 34),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(children: [
                    TextSpan(
                      text: log.event,
                      style: TextStyle(
                          color: accent, fontWeight: FontWeight.w800),
                    ),
                    TextSpan(
                      text: ' via ${log.method}',
                      style: const TextStyle(color: Cyber.textBright),
                    ),
                  ]),
                  style: text.bodyMedium,
                ),
                Text(
                  '[${formatTimestamp(log.createdAt)}] ${log.user}',
                  style: text.bodySmall?.copyWith(color: Cyber.textMuted),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
