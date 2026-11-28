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
