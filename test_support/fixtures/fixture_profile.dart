import 'dart:convert';

/// 外部 fixture profile 的已解析内容。
class FixtureProfile {
  FixtureProfile({
    required this.id,
    required this.schemaVersion,
    required Map<String, FixtureProfileEntry> slots,
  }) : slots = Map.unmodifiable(slots);

  final String id;
  final int schemaVersion;

  /// 槽名由各运行器自己的注册表解释；协议层不拥有 Patrol 或 Flutter 的槽枚举。
  final Map<String, FixtureProfileEntry> slots;

  factory FixtureProfile.parse(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('fixture profile 根节点必须是 JSON object。');
    }

    final id = decoded['id'];
    final schemaVersion = decoded['schemaVersion'];
    final rawSlots = decoded['slots'];
    if (id is! String || id.isEmpty) {
      throw const FormatException('fixture profile 缺少非空 id。');
    }
    if (schemaVersion is! int || schemaVersion != 1) {
      throw FormatException(
        '不支持的 fixture profile schemaVersion: $schemaVersion。',
      );
    }
    if (rawSlots is! Map<String, dynamic>) {
      throw const FormatException('fixture profile.slots 必须是 JSON object。');
    }

    final slots = <String, FixtureProfileEntry>{};
    for (final item in rawSlots.entries) {
      slots[item.key] = FixtureProfileEntry.parse(item.key, item.value);
    }
    return FixtureProfile(id: id, schemaVersion: schemaVersion, slots: slots);
  }
}

/// profile 为一个槽选择的文件与本次数据期望。
class FixtureProfileEntry {
  FixtureProfileEntry({
    required this.path,
    required this.sha256,
    required Map<String, Object?> expected,
  }) : expected = Map.unmodifiable(expected);

  final String path;
  final String sha256;
  final Map<String, Object?> expected;

  factory FixtureProfileEntry.parse(String slot, Object? source) {
    if (source is! Map<String, dynamic>) {
      throw FormatException('fixture profile 的槽 "$slot" 必须是 JSON object。');
    }
    final path = source['path'];
    final sha256 = source['sha256'];
    final expected = source['expected'] ?? const <String, Object?>{};
    if (path is! String || !_isSafeRelativePath(path)) {
      throw FormatException('fixture profile 的槽 "$slot" path 必须是安全相对路径。');
    }
    if (sha256 is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256)) {
      throw FormatException(
        'fixture profile 的槽 "$slot" sha256 必须是 64 位小写十六进制。',
      );
    }
    if (expected is! Map<String, dynamic>) {
      throw FormatException(
        'fixture profile 的槽 "$slot" expected 必须是 JSON object。',
      );
    }
    return FixtureProfileEntry(
      path: path,
      sha256: sha256,
      expected: expected.map((key, value) => MapEntry(key, value)),
    );
  }

  static bool _isSafeRelativePath(String value) {
    if (value.isEmpty || value.startsWith('/') || value.startsWith('\\')) {
      return false;
    }
    return value
        .split('/')
        .every(
          (segment) => segment.isNotEmpty && segment != '.' && segment != '..',
        );
  }
}
