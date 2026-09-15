import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../test_support/fixtures/fixture_protocol.dart';

/// profile 驱动的外部测试素材下载器。
///
/// 测试用例以 [FixtureSlot] 声明数据需求；profile 决定本次运行的实际文件、
/// SHA-256 与数据期望。本地 HTTP 与自动化远程服务共用该协议。
abstract final class FixtureStore {
  /// 素材基地址，末尾有无斜杠都行。为空表示未配置。
  ///
  /// 本地临时后端的用法：在素材目录起 `python3 -m http.server 8000`，
  /// Android 真机再加一句 `adb reverse tcp:8000 tcp:8000`，
  /// 然后配置 `PATROL_FIXTURE_BASE_URL=http://127.0.0.1:8000`（脚本会转成 dart-define）。
  static const baseUrl = String.fromEnvironment('OMAO_TEST_FIXTURE_BASE_URL');

  /// 当前运行选择的 profile 名称，对应 `profiles/<name>.json`。
  static const profileName = String.fromEnvironment(
    'OMAO_TEST_FIXTURE_PROFILE',
  );

  /// 可选的 profile 内容 SHA-256。CI 应设置它，防止同名 profile 被静默改写。
  static const profileSha256 = String.fromEnvironment(
    'OMAO_TEST_FIXTURE_PROFILE_SHA256',
  );

  /// 未配置基地址时是否跳过相关用例。
  ///
  /// **默认 false，即未配置就失败**：素材缺失是环境没准备好，不该悄悄变绿。
  /// 明知没有素材、只想跑其余用例时，用 `PATROL_ALLOW_MISSING_FIXTURES=1` 显式选择跳过。
  static const allowMissing = bool.fromEnvironment(
    'OMAO_TEST_ALLOW_MISSING_FIXTURES',
  );

  static Future<FixtureProfile>? _profile;

  static bool get isConfigured => baseUrl.isNotEmpty && profileName.isNotEmpty;

  /// 用例声明处的 skip 条件。
  ///
  /// 必须是同步的：`patrolTest` 的 `skip` 在 `main()` 里就要定值，等不到下载。
  /// 因此「未配置」能跳过，而「配置了但拉取失败」只能当场失败——后者是真问题。
  static bool get shouldSkip => !isConfigured && allowMissing;

  /// 取回 [slot] 对应的真实文件与 profile 声明的数据期望。
  static Future<ResolvedFixture> require(PatrolFixtureSlot slot) async {
    if (!isConfigured) {
      throw StateError(
        '需要 fixture 槽 "${slot.name}"，但没有同时配置 '
        'OMAO_TEST_FIXTURE_BASE_URL 与 OMAO_TEST_FIXTURE_PROFILE。\n'
        '给脚本传 PATROL_FIXTURE_BASE_URL=<地址>、PATROL_FIXTURE_PROFILE=<名称>；'
        '或传 PATROL_ALLOW_MISSING_FIXTURES=1 显式跳过依赖素材的用例。',
      );
    }
    final profile = await (_profile ??= _loadProfile());
    final entry = profile.slots[slot.name];
    if (entry == null) {
      throw StateError(
        'fixture profile "${profile.id}" 未提供槽 "${slot.name}"。'
        '该槽要求：${patrolFixtureContracts[slot]!.description}',
      );
    }
    _validateExtension(slot, entry.path);

    final cacheDir = Directory(
      p.join(
        (await getApplicationSupportDirectory()).path,
        'patrol_fixtures',
        'blobs',
      ),
    );
    await cacheDir.create(recursive: true);
    final cached = File(p.join(cacheDir.path, entry.sha256));

    if (await cached.exists() && await _sha256Of(cached) == entry.sha256) {
      return ResolvedFixture(
        path: cached.path,
        sourcePath: entry.path,
        sha256: entry.sha256,
        slot: slot,
        profileId: profile.id,
        expected: entry.expected,
      );
    }

    final bytes = await _download(entry.path, label: '槽 "${slot.name}" 的文件');
    final actual = sha256.convert(bytes).toString();
    if (actual != entry.sha256) {
      throw StateError(
        'fixture 槽 "${slot.name}" 校验失败：期望 ${entry.sha256}，实际 $actual。'
        'profile="${profile.id}"，文件="${entry.path}"。',
      );
    }

    final staging = File('${cached.path}.part');
    await staging.writeAsBytes(bytes, flush: true);
    await staging.rename(cached.path);
    return ResolvedFixture(
      path: cached.path,
      sourcePath: entry.path,
      sha256: entry.sha256,
      slot: slot,
      profileId: profile.id,
      expected: entry.expected,
    );
  }

  /// 一次准备某测试场景需要的全部数据槽。
  ///
  /// 用例应优先调用本方法，以避免将“测试用例 -> 数据槽”的协议散落在测试代码中。
  static Future<ResolvedFixtureScenario> requireScenario(
    PatrolFixtureScenario scenario,
  ) async {
    final fixtures = await Future.wait(scenario.requiredSlots.map(require));
    return ResolvedFixtureScenario(scenario: scenario, fixtures: fixtures);
  }

  static Future<FixtureProfile> _loadProfile() async {
    final bytes = await _download(
      'profiles/${Uri.encodeComponent(profileName)}.json',
      label: 'fixture profile "$profileName"',
    );
    final actual = sha256.convert(bytes).toString();
    if (profileSha256.isNotEmpty && actual != profileSha256) {
      throw StateError(
        'fixture profile "$profileName" 校验失败：期望 $profileSha256，实际 $actual。',
      );
    }
    final profile = FixtureProfile.parse(utf8.decode(bytes));
    if (profile.id != profileName) {
      throw StateError(
        'fixture profile URL 请求 "$profileName"，但内容 id 为 "${profile.id}"。',
      );
    }
    return profile;
  }

  static Future<List<int>> _download(
    String relativePath, {
    required String label,
  }) async {
    final encodedPath = relativePath
        .split('/')
        .map(Uri.encodeComponent)
        .join('/');
    final uri = Uri.parse(
      '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/$encodedPath',
    );
    final client = HttpClient();
    try {
      final response = await client.getUrl(uri).then((req) => req.close());
      if (response.statusCode != HttpStatus.ok) {
        throw StateError('拉取$label失败：HTTP ${response.statusCode}（$uri）');
      }

      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
      }
      return bytes;
    } on SocketException catch (error) {
      throw StateError(
        '连不上素材服务以拉取$label（$uri）：$error\n'
        'Android 真机指向本机时，别忘了 adb reverse tcp:<端口> tcp:<端口>。',
      );
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> _sha256Of(File file) async {
    return sha256.convert(await file.readAsBytes()).toString();
  }

  static void _validateExtension(PatrolFixtureSlot slot, String filePath) {
    final extension = p.extension(filePath).replaceFirst('.', '').toLowerCase();
    final contract = patrolFixtureContracts[slot]!;
    if (!contract.extensions.contains(extension)) {
      throw StateError(
        'fixture 槽 "${slot.name}" 不接受 .$extension 文件；'
        '允许：${contract.extensions.join(', ')}。',
      );
    }
  }
}

/// 已解析、已校验并可由测试交给正式导入链路的 fixture。
class ResolvedFixture {
  const ResolvedFixture({
    required this.path,
    required this.sourcePath,
    required this.sha256,
    required this.slot,
    required this.profileId,
    required this.expected,
  });

  final String path;

  /// profile 中的原始相对路径。缓存按 SHA 命名没有扩展名；把文件交给
  /// 产品侧播放器前必须从这里恢复扩展名，供媒体格式校验与平台解码器识别。
  final String sourcePath;

  /// profile 声明并已校验的内容 SHA-256，用于运行诊断与归档。
  final String sha256;
  final PatrolFixtureSlot slot;
  final String profileId;
  final Map<String, Object?> expected;
}

/// 一个场景所需的、已全部校验完成的 fixture 集合。
class ResolvedFixtureScenario {
  ResolvedFixtureScenario({
    required this.scenario,
    required List<ResolvedFixture> fixtures,
  }) : _fixtures = Map.unmodifiable({
         for (final fixture in fixtures) fixture.slot: fixture,
       });

  final PatrolFixtureScenario scenario;
  final Map<PatrolFixtureSlot, ResolvedFixture> _fixtures;

  ResolvedFixture operator [](PatrolFixtureSlot slot) {
    final fixture = _fixtures[slot];
    if (fixture == null) {
      throw StateError('场景 "${scenario.name}" 未声明槽 "${slot.name}"。');
    }
    return fixture;
  }

  List<ResolvedFixture> get fixtures =>
      _fixtures.values.toList(growable: false);
}
