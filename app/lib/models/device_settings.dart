/// Which credentials may open the door. [wireValue] matches the
/// `device_settings.access_mode` column and the `.../config` MQTT payload.
///
/// `BOTH` means *either* a card or a PIN. The wire value predates
/// [rfidAndPin] and is kept so existing databases and devices stay valid.
enum AccessMode {
  rfidOnly('RFID_ONLY', 'RFID only', 'Only RFID cards unlock the door.'),
  keypadOnly('KEYPAD_ONLY', 'Keypad only', 'Only keypad PINs unlock the door.'),
  both('BOTH', 'RFID or PIN', 'A card or a PIN unlocks the door.'),
  rfidAndPin('RFID_AND_PIN', 'RFID + PIN',
      'Tap a card, then type that user\'s PIN within 15 s.');

  const AccessMode(this.wireValue, this.label, this.description);

  final String wireValue;
  final String label;
  final String description;

  static AccessMode fromWire(String? value) => AccessMode.values.firstWhere(
        (m) => m.wireValue == value,
        orElse: () => AccessMode.both,
      );
}

class DeviceSettings {
  final AccessMode accessMode;
  final String? updatedBy;

  const DeviceSettings({required this.accessMode, this.updatedBy});

  factory DeviceSettings.fromMap(Map<String, dynamic> map) {
    return DeviceSettings(
      accessMode: AccessMode.fromWire(map['access_mode']?.toString()),
      updatedBy: map['updated_by']?.toString(),
    );
  }
}
