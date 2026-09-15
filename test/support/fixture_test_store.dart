import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../test_support/fixtures/flutter_fixture_protocol.dart';

/// 普通 Flutter 测试读取主机侧 fixture 缓存的配置。
///
/// 缓存由 `scripts/fixture_fetch.sh` 预先准备；本对象和 [FixtureTestStore]
/// 不发网络请求，也不依赖 Patrol 或设备侧目录。
class FixtureTestStoreConfig {
  FixtureTestStoreConfig({
    required this.cacheDirectoryPath,
    required this.profileName,
  }) {
    if (profileName.isEmpty ||
        !RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(profileName)) {
      throw ArgumentError.value(
        profileName,
        'profileName',
        'fixture profile 只能包含字母、数字、点、下划线和连字符。',
      );
    }
  }

  /// 默认读取 shell 环境变量，而非 Dart define，供 `flutter test` 使用。
  factory FixtureTestStoreConfig.fromEnvironment({
    Map<String, String>? environment,
  }) {
    final values = environment ?? Platform.environment;
    final profileName =
        values['FLUTTER_FIXTURE_PROFILE']?.trim() ??
        values['FIXTURE_PROFILE']?.trim() ??
        '';
    if (profileName.isEmpty) {
      throw StateError(
        '需要 FLUTTER_FIXTURE_PROFILE 才能读取真实 fixture；先运行 '
        '`scripts/flutter_fixture_test.sh`，再设置 '
        'FLUTTER_FIXTURE_PROFILE=<profile>。',
      );
    }
    return FixtureTestStoreConfig(
      cacheDirectoryPath:
          values['FIXTURE_CACHE_DIR']?.trim().isNotEmpty == true
              ? values['FIXTURE_CACHE_DIR']!.trim()
              : 'build/test-fixtures',
      profileName: profileName,
    );
  }

  final String cacheDirectoryPath;
  final String profileName;
}

/// 从 `fixture_fetch.sh` 生成的主机缓存解析、校验真实 fixture。
///
/// 一个实例只缓存已解析的 profile；每次 [require] 都重新检查目标文件的
/// SHA-256，因此测试运行期间缓存文件被篡改仍会失败。
class FixtureTestStore {
  FixtureTestStore(this.config);

  final FixtureTestStoreConfig config;

  Future<FixtureProfile>? _profile;

  Future<ResolvedFlutterFixture> require(FlutterFixtureSlot slot) async {
    final profile = await (_profile ??= _loadProfile());
    final entry = profile.slots[slot.name];
    if (entry == null) {
      throw StateError(
        'fixture profile "${profile.id}" 未提供槽 "${slot.name}"。'
        '该槽要求：${flutterFixtureContracts[slot]!.description}',
      );
    }

    _validateExtension(slot, entry.path);
    final file = await _resolveFile(slot, entry);
    final actualSha256 = await _sha256Of(file);
    if (actualSha256 != entry.sha256) {
      throw StateError(
        'fixture 槽 "${slot.name}" 的 SHA-256 不匹配：'
        '期望 ${entry.sha256}，实际 $actualSha256。'
        'profile="${profile.id}"，缓存文件="${file.path}"。',
      );
    }

    return ResolvedFlutterFixture(
      file: file,
      sourcePath: entry.path,
      sha256: entry.sha256,
      slot: slot,
      profileId: profile.id,
      expected: entry.expected,
    );
  }

  Future<ResolvedFlutterFixtureScenario> requireScenario(
    FlutterFixtureScenario scenario,
  ) async {
    final fixtures = await Future.wait(scenario.requiredSlots.map(require));
    return ResolvedFlutterFixtureScenario(
      scenario: scenario,
      fixtures: fixtures,
    );
  }

  Future<FixtureProfile> _loadProfile() async {
    final profileFile = File(
      p.join(
        config.cacheDirectoryPath,
        'profiles',
        '${config.profileName}.json',
      ),
    );
    if (!await profileFile.exists()) {
      throw StateError(
        '找不到 fixture profile 缓存：${profileFile.path}。'
        '请先运行 `bash scripts/fixture_fetch.sh`。',
      );
    }

    final profile = FixtureProfile.parse(await profileFile.readAsString());
    if (profile.id != config.profileName) {
      throw StateError(
        'fixture profile 名称不匹配：期望 "${config.profileName}"，'
        '实际 "${profile.id}"（${profileFile.path}）。',
      );
    }
    return profile;
  }

  Future<File> _resolveFile(
    FlutterFixtureSlot slot,
    FixtureProfileEntry entry,
  ) async {
    final filesRoot = Directory(p.join(config.cacheDirectoryPath, 'blobs'));
    final candidate = File(p.join(filesRoot.path, entry.sha256));
    if (!await candidate.exists()) {
      throw StateError(
        'fixture 槽 "${slot.name}" 的共享缓存文件不存在：${candidate.path}。'
        '请先运行 `bash scripts/fixture_fetch.sh`。',
      );
    }

    final rootPath = await filesRoot.resolveSymbolicLinks();
    final candidatePath = await candidate.resolveSymbolicLinks();
    if (!_isWithin(rootPath, candidatePath)) {
      throw StateError(
        'fixture 槽 "${slot.name}" 的缓存文件通过符号链接逃出 files 目录：'
        '"${entry.path}"。',
      );
    }
    return File(candidatePath);
  }

  static bool _isWithin(String root, String child) {
    final normalizedRoot = p.normalize(p.absolute(root));
    final normalizedChild = p.normalize(p.absolute(child));
    return p.equals(normalizedRoot, normalizedChild) ||
        p.isWithin(normalizedRoot, normalizedChild);
  }

  static Future<String> _sha256Of(File file) async {
    return (await sha256.bind(file.openRead()).first).toString();
  }

  static void _validateExtension(FlutterFixtureSlot slot, String sourcePath) {
    final extension =
        p.extension(sourcePath).replaceFirst('.', '').toLowerCase();
    final contract = flutterFixtureContracts[slot]!;
    if (!contract.extensions.contains(extension)) {
      throw StateError(
        'fixture 槽 "${slot.name}" 不接受 .$extension 文件；'
        '允许：${contract.extensions.join(', ')}。',
      );
    }
  }
}

/// 已从主机缓存定位且已完成 SHA 校验的 fixture。
class ResolvedFlutterFixture {
  ResolvedFlutterFixture({
    required this.file,
    required this.sourcePath,
    required this.sha256,
    required this.slot,
    required this.profileId,
    required Map<String, Object?> expected,
  }) : expected = Map.unmodifiable(expected);

  final File file;

  /// profile 中的原始相对路径，用于保留正式导入链路所需的扩展名。
  final String sourcePath;
  final String sha256;
  final FlutterFixtureSlot slot;
  final String profileId;
  final Map<String, Object?> expected;
}

/// 一个 [FlutterFixtureScenario] 的全部已校验 fixture。
class ResolvedFlutterFixtureScenario {
  ResolvedFlutterFixtureScenario({
    required this.scenario,
    required List<ResolvedFlutterFixture> fixtures,
  }) : _fixtures = Map.unmodifiable({
         for (final fixture in fixtures) fixture.slot: fixture,
       });

  final FlutterFixtureScenario scenario;
  final Map<FlutterFixtureSlot, ResolvedFlutterFixture> _fixtures;

  ResolvedFlutterFixture operator [](FlutterFixtureSlot slot) {
    final fixture = _fixtures[slot];
    if (fixture == null) {
      throw StateError('场景 "${scenario.name}" 未声明槽 "${slot.name}"。');
    }
    return fixture;
  }

  Map<FlutterFixtureSlot, ResolvedFlutterFixture> get fixtures => _fixtures;
}
