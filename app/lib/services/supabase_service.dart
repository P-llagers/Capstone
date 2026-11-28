import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/app_config.dart';
import '../models/access_user.dart';
import '../models/device_settings.dart';
import '../models/lock_status.dart';

class SupabaseService {
  final SupabaseClient _client = Supabase.instance.client;

  User? get currentUser => _client.auth.currentUser;

  Future<void> signIn(String email, String password) async {
    await _client.auth.signInWithPassword(email: email, password: password);
  }

  Future<void> signOut() async {
    await _client.auth.signOut();
  }

  Stream<List<AccessUser>> watchUsers() {
    return _client
        .from('allowed_users')
        .stream(primaryKey: ['id'])
        .order('name', ascending: true)
        .map((rows) => rows.map(AccessUser.fromMap).toList());
  }

  Future<List<AccessUser>> fetchUsers() async {
    final rows = await _client
        .from('allowed_users')
        .select()
        .order('name', ascending: true);
    return (rows as List<dynamic>)
        .map((r) => AccessUser.fromMap(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  Future<List<AccessUser>> addUser({
    required String name,
    required String pin,
    required String rfidUid,
  }) async {
    try {
      await _client.from('allowed_users').insert({
        'name': name,
        'pin': pin,
        'rfid_uid': rfidUid,
      });
    } on PostgrestException catch (e) {
      // 23505 = unique_violation (allowed_users_pin_idx / allowed_users_rfid_uid_idx)
      if (e.code == '23505') {
        throw Exception(
            'That PIN or RFID card is already assigned to another user.');
      }
      rethrow;
    }
    return fetchUsers();
  }

  Future<List<AccessUser>> deleteUser(String userId) async {
    await _client.from('allowed_users').delete().eq('id', userId);
    return fetchUsers();
  }

  Stream<LockStatus> watchDeviceState() {
    return _client
        .from('device_state')
        .stream(primaryKey: ['device_id'])
        .eq('device_id', AppConfig.thingName)
        .map((rows) => rows.isNotEmpty
            ? LockStatus.fromMap(rows.first)
            : const LockStatus(state: 'UNKNOWN'));
  }

  Stream<List<AccessLog>> watchRecentLogs() {
    return _client
        .from('access_logs')
        .stream(primaryKey: ['id'])
        .order('created_at', ascending: false)
        .limit(20)
        .map((rows) => rows.map(AccessLog.fromMap).toList());
  }

  Future<void> recordDeviceState({
    required String state,
    required String method,
    required String user,
    String detail = '',
  }) async {
    await _client.from('device_state').upsert({
      'device_id': AppConfig.thingName,
      'state': state,
      'last_method': method,
      'last_user': user,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'device_id');

    await _client.from('access_logs').insert({
      'device_id': AppConfig.thingName,
      'event': state,
      'method': method,
      'user': user,
      'detail': detail,
    });
  }

  Future<void> recordAlert({
    required String event,
    required String method,
    required String detail,
    String user = 'Unauthorized',
  }) async {
    await _client.from('access_logs').insert({
      'device_id': AppConfig.thingName,
      'event': event,
      'method': method,
      'user': user,
      'detail': detail,
    });
  }

  // ─── Fire alerts ──────────────────────────────────────────────────────────

  /// Opens a fire_alerts row for this device. If one is already active (e.g.
  /// another app instance recorded the same MQTT alert), this is a no-op.
  Future<void> openFireAlert() async {
    try {
      await _client.from('fire_alerts').insert({
        'device_id': AppConfig.thingName,
        'detected_at': DateTime.now().toUtc().toIso8601String(),
      });
    } on PostgrestException catch (e) {
      // 23505 = fire_alerts_one_active_idx: an active alert already exists
      if (e.code != '23505') rethrow;
    }
  }

  /// Marks this device's active fire alert as cleared.
  Future<void> clearFireAlert() async {
    await _client
        .from('fire_alerts')
        .update({'cleared_at': DateTime.now().toUtc().toIso8601String()})
        .eq('device_id', AppConfig.thingName)
        .isFilter('cleared_at', null);
  }

  /// Records that the signed-in admin has seen the alert.
  Future<void> acknowledgeFireAlert(int alertId) async {
    await _client.from('fire_alerts').update({
      'acknowledged_at': DateTime.now().toUtc().toIso8601String(),
      'acknowledged_by': currentUser?.email,
    }).eq('id', alertId);
  }

  /// Emits the most recent fire alert for this device (null if none).
  Stream<FireAlert?> watchLatestFireAlert() {
    return _client
        .from('fire_alerts')
        .stream(primaryKey: ['id'])
        .eq('device_id', AppConfig.thingName)
        .order('detected_at', ascending: false)
        .limit(1)
        .map((rows) => rows.isEmpty ? null : FireAlert.fromMap(rows.first));
  }

  // ─── Device settings & room temperature ───────────────────────────────────

  Stream<DeviceSettings> watchDeviceSettings() {
    return _client
        .from('device_settings')
        .stream(primaryKey: ['device_id'])
        .eq('device_id', AppConfig.thingName)
        .map((rows) => rows.isNotEmpty
            ? DeviceSettings.fromMap(rows.first)
            : const DeviceSettings(accessMode: AccessMode.both));
  }

  Future<void> setAccessMode(AccessMode mode) async {
    await _client.from('device_settings').upsert({
      'device_id': AppConfig.thingName,
      'access_mode': mode.wireValue,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      'updated_by': currentUser?.email,
    }, onConflict: 'device_id');
  }

  /// Stores the latest DHT reading without touching the lock-state columns.
  Future<void> recordTelemetry({
    required double temperatureC,
    required double humidity,
  }) async {
    // Upsert so the row is created if it doesn't exist yet; on conflict only
    // these columns are updated, so the lock state is left alone.
    await _client.from('device_state').upsert({
      'device_id': AppConfig.thingName,
      'temperature_c': temperatureC,
      'humidity': humidity,
      'env_updated_at': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'device_id');
  }
}
