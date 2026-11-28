/// Which credentials may open the door. [wireValue] matches the
/// `device_settings.access_mode` column and the `.../config` MQTT payload.
enum AccessMode {
  rfidOnly('RFID_ONLY', 'RFID'),
  keypadOnly('KEYPAD_ONLY', 'Keypad'),
  both('BOTH', 'Both');

  const AccessMode(this.wireValue, this.label);

  final String wireValue;
  final String label;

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
