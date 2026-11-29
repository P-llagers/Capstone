/// "a1 b2:c3-d4" → "A1B2C3D4". Same rule as the ESP32's normalizeUid(), so a
/// typed UID matches what the card reader reports.
String normalizeUid(String raw) =>
    raw.toUpperCase().replaceAll(RegExp(r'[^0-9A-F]'), '');

class AccessUser {
  final String userId;
  final String name;
  final String pin;
  final String rfidUid;

  const AccessUser({
    required this.userId,
    required this.name,
    required this.pin,
    required this.rfidUid,
  });

  factory AccessUser.fromMap(Map<String, dynamic> map) {
    return AccessUser(
      userId: (map['id'] ?? '').toString(),
      name: (map['name'] ?? '').toString(),
      pin: (map['pin'] ?? '').toString(),
      rfidUid: (map['rfid_uid'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toMqttJson() => {
        'userId': userId,
        'name': name,
        'pin': pin,
        'rfidUid': rfidUid,
      };
}
