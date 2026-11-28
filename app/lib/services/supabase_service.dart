import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/app_config.dart';
import '../models/access_user.dart';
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
    await _client.from('allowed_users').insert({
      'name': name,
      'pin': pin,
      'rfid_uid': rfidUid,
    });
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
  }) async {
    await _client.from('access_logs').insert({
      'device_id': AppConfig.thingName,
      'event': event,
      'method': method,
      'user': 'Unauthorized',
      'detail': detail,
    });
  }
}
