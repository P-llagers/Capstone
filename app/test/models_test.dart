import 'package:flutter_test/flutter_test.dart';
import 'package:smart_lock_app/config/app_config.dart';
import 'package:smart_lock_app/models/access_user.dart';
import 'package:smart_lock_app/models/device_settings.dart';
import 'package:smart_lock_app/models/lock_status.dart';

void main() {
  group('AccessUser', () {
    test('maps Supabase snake_case row to MQTT camelCase payload', () {
      final user = AccessUser.fromMap({
        'id': 'abc-123',
        'name': 'Alice',
        'pin': '1234',
        'rfid_uid': 'DE AD BE EF',
      });
      expect(user.toMqttJson(), {
        'userId': 'abc-123',
        'name': 'Alice',
        'pin': '1234',
        'rfidUid': 'DE AD BE EF',
      });
    });

    test('tolerates missing columns', () {
      final user = AccessUser.fromMap({});
      expect(user.userId, '');
      expect(user.rfidUid, '');
    });
  });

  group('AccessMode', () {
    test('round-trips wire values', () {
      for (final mode in AccessMode.values) {
        expect(AccessMode.fromWire(mode.wireValue), mode);
      }
    });

    test('unknown value falls back to BOTH', () {
      expect(AccessMode.fromWire('NOPE'), AccessMode.both);
      expect(AccessMode.fromWire(null), AccessMode.both);
    });

    test('DeviceSettings reads access_mode column', () {
      final s = DeviceSettings.fromMap({'access_mode': 'RFID_ONLY'});
      expect(s.accessMode, AccessMode.rfidOnly);
    });
  });

  group('LockStatus', () {
    test('parses device_state row', () {
      final s = LockStatus.fromMap({
        'state': 'unlocked',
        'last_method': 'RFID',
        'last_user': 'Alice',
        'temperature_c': 27,
        'humidity': 61.5,
        'env_updated_at': '2026-11-28T10:00:00Z',
      });
      expect(s.isUnlocked, isTrue);
      expect(s.temperatureC, 27.0);
      expect(s.humidity, 61.5);
      expect(s.envUpdatedAt, DateTime.utc(2026, 11, 28, 10));
    });

    test('defaults to UNKNOWN and locked', () {
      final s = LockStatus.fromMap({});
      expect(s.state, 'UNKNOWN');
      expect(s.isUnlocked, isFalse);
      expect(s.envUpdatedAt, isNull);
    });
  });

  group('FireAlert', () {
    test('active until cleared, acknowledged once set', () {
      final a = FireAlert.fromMap({
        'id': 7,
        'device_id': 'Capstone-Device',
        'detected_at': '2026-11-28T10:00:00Z',
      });
      expect(a.isActive, isTrue);
      expect(a.isAcknowledged, isFalse);
    });
  });

  group('AppConfig', () {
    test('topics follow devices/<thing>/...', () {
      expect(AppConfig.usersTopic, 'devices/Capstone-Device/users');
      expect(AppConfig.commandsTopic, 'devices/Capstone-Device/commands');
    });

    test('defaults to local Mosquitto on 1883', () {
      expect(AppConfig.useAws, isFalse);
      expect(AppConfig.brokerPort, 1883);
    });
  });
}
