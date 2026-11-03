/// 用户的设备连接历史记录（单条）。
///
/// 来自 GET /userDevices/me。剧情入场闸门只关心“是否曾经连接过”，
/// 因此这里只反序列化基本字段，不暴露给 UI 太多细节。
class DeviceHistoryRecord {
  const DeviceHistoryRecord({
    required this.id,
    required this.deviceSn,
    this.logicalDeviceId,
    this.platformDeviceId,
    this.deviceModel,
    this.brand,
    this.firstConnectionAt,
    this.lastConnectionAt,
    this.connectionCount = 0,
  });

  final int id;

  /// Historical backend identity: confirmed serial, or a platform fallback.
  final String deviceSn;

  /// Optional Registry identity returned by newer backend deployments.
  final String? logicalDeviceId;

  /// Optional platform BLE identity returned by newer backend deployments.
  final String? platformDeviceId;
  final String? deviceModel;
  final String? brand;
  final DateTime? firstConnectionAt;
  final DateTime? lastConnectionAt;
  final int connectionCount;

  /// 是否曾经成功建立过 GATT 连接（具备进剧情资格的核心指标）。
  ///
  /// 后端在首次连接成功时写入 firstConnectionAt + connectionCount=1，
  /// 因此满足任一条件即视为“连接过”。
  bool get hasEverConnected =>
      firstConnectionAt != null ||
      lastConnectionAt != null ||
      connectionCount > 0;

  factory DeviceHistoryRecord.fromJson(Map<String, dynamic> json) {
    return DeviceHistoryRecord(
      id: _readInt(json, const ['id']) ?? 0,
      deviceSn: _readString(json, const ['deviceSn', 'device_sn']) ?? '',
      logicalDeviceId: _readString(json, const [
        'logicalDeviceId',
        'logical_device_id',
      ]),
      platformDeviceId: _readString(json, const [
        'platformDeviceId',
        'platform_device_id',
      ]),
      deviceModel: _readString(json, const ['deviceModel', 'device_model']),
      brand: _readString(json, const ['brand']),
      firstConnectionAt: _readDateTime(json, const [
        'firstConnectionAt',
        'first_connection_at',
      ]),
      lastConnectionAt: _readDateTime(json, const [
        'lastConnectionAt',
        'last_connection_at',
      ]),
      connectionCount:
          _readInt(json, const ['connectionCount', 'connection_count']) ?? 0,
    );
  }

  static String? _readString(Map<String, dynamic> json, List<String> keys) {
    for (final key in keys) {
      final value = json[key];
      if (value == null) continue;
      final s = value.toString().trim();
      if (s.isNotEmpty && s != 'null') return s;
    }
    return null;
  }

  static int? _readInt(Map<String, dynamic> json, List<String> keys) {
    for (final key in keys) {
      final value = json[key];
      if (value == null) continue;
      if (value is int) return value;
      if (value is num) return value.toInt();
      final parsed = int.tryParse(value.toString().trim());
      if (parsed != null) return parsed;
    }
    return null;
  }

  static DateTime? _readDateTime(Map<String, dynamic> json, List<String> keys) {
    final raw = _readString(json, keys);
    if (raw == null) return null;
    // 兼容后端 yyyy-MM-dd HH:mm:ss 与 ISO 8601。
    final normalized = raw.contains('T') ? raw : raw.replaceFirst(' ', 'T');
    return DateTime.tryParse(normalized);
  }
}
