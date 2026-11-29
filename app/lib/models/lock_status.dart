class AccessLog {
  final String createdAt;
  final String event;
  final String method;
  final String user;
  final String detail;

  const AccessLog({
    required this.createdAt,
    required this.event,
    required this.method,
    required this.user,
    required this.detail,
  });

  factory AccessLog.fromMap(Map<String, dynamic> map) {
    return AccessLog(
      createdAt: (map['created_at'] ?? '').toString(),
      event: (map['event'] ?? '').toString(),
      method: (map['method'] ?? '').toString(),
      user: (map['user'] ?? '').toString(),
      detail: (map['detail'] ?? '').toString(),
    );
  }
}

class LockStatus {
  final String state;
  final String? lastMethod;
  final String? lastUser;

  const LockStatus({
    required this.state,
    this.lastMethod,
    this.lastUser,
  });

  bool get isUnlocked => state.toUpperCase() == 'UNLOCKED';

  factory LockStatus.fromMap(Map<String, dynamic> map) {
    return LockStatus(
      state: (map['state'] ?? 'UNKNOWN').toString(),
      lastMethod: map['last_method']?.toString(),
      lastUser: map['last_user']?.toString(),
    );
  }
}

class FireAlert {
  final int id;
  final String deviceId;
  final String detectedAt;
  final String? clearedAt;
  final String? acknowledgedAt;
  final String? acknowledgedBy;

  const FireAlert({
    required this.id,
    required this.deviceId,
    required this.detectedAt,
    this.clearedAt,
    this.acknowledgedAt,
    this.acknowledgedBy,
  });

  bool get isActive => clearedAt == null;
  bool get isAcknowledged => acknowledgedAt != null;

  factory FireAlert.fromMap(Map<String, dynamic> map) {
    return FireAlert(
      id: (map['id'] as num).toInt(),
      deviceId: (map['device_id'] ?? '').toString(),
      detectedAt: (map['detected_at'] ?? '').toString(),
      clearedAt: map['cleared_at']?.toString(),
      acknowledgedAt: map['acknowledged_at']?.toString(),
      acknowledgedBy: map['acknowledged_by']?.toString(),
    );
  }
}
