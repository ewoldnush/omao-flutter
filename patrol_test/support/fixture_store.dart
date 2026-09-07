import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 外部测试素材的取回与校验。
///
/// 用于**生成不出来**的素材：带 ID3 标签的音频（要覆盖内嵌封面/元数据/歌词的
/// 原生抽取）、视频（音轨提取要真的走 MediaCodec）。能现场拼出来的静音 WAV
/// 与最小 PNG 仍走 [MediaFixtures]，不必经过这里。
///
/// **素材不进仓库**，仓库里只有下面这张「文件名 → sha256」的清单。
/// 具体从哪儿取由 `--dart-define=OMAO_TEST_FIXTURE_BASE_URL` 决定，
/// 于是本地 HTTP 服务、公网对象存储、内网端点之间切换只改一个参数，清单不动。
///
/// **由设备自己拉取而不是宿主机推送**：`adb push` 只有 Android 有，iOS 上没有
/// 像样的对应物；这里是纯 Dart，两个平台同一份代码。应用已全局允许明文
/// （见 `network_security_config.xml`），所以走 HTTP 无需任何额外配置。
///
/// 取回后按 sha256 校验并缓存在应用沙盒里，**第二次跑就不再联网**——这既是
/// 提速，也是避免把网络抖动误报成回归。
abstract final class FixtureStore {
  /// 素材基地址，末尾有无斜杠都行。为空表示未配置。
  ///
  /// 本地临时后端的用法：在素材目录起 `python3 -m http.server 8000`，
  /// Android 真机再加一句 `adb reverse tcp:8000 tcp:8000`，
  /// 然后传 `FIXTURE_BASE_URL=http://127.0.0.1:8000`（脚本会转成 dart-define）。
  static const baseUrl = String.fromEnvironment('OMAO_TEST_FIXTURE_BASE_URL');

  /// 未配置基地址时是否跳过相关用例。
  ///
  /// **默认 false，即未配置就失败**：素材缺失是环境没准备好，不该悄悄变绿。
  /// 明知没有素材、只想跑其余用例时，用 `ALLOW_MISSING_FIXTURES=1` 显式选择跳过。
  static const allowMissing = bool.fromEnvironment(
    'OMAO_TEST_ALLOW_MISSING_FIXTURES',
  );

  /// 带 ID3 标签的音频。用于导入时的元数据与内嵌封面抽取。
  ///
  /// 规格：MP3，≥30 秒，**必须**写有 TIT2(标题)、TPE1(艺术家) 与 APIC(内嵌封面)。
  /// 标题要与文件名不同，否则断言「读到的是标签而非文件名」就失去意义。
  static const taggedAudio = 'patrol_tagged.mp3';

  /// 带音轨的短视频。用于视频导入时的音频提取（走原生 MediaCodec）。
  ///
  /// 规格：MP4(H.264 + AAC)，≤10 秒，**必须**有音轨——没音轨提取会走失败分支，
  /// 测不到正常路径。控制在 10 秒内是因为转码在真机上是同步等待。
  static const sampleVideo = 'patrol_sample.mp4';

  /// 素材名 → 该放一份什么样的文件。
  ///
  /// 与 [manifest] 分开：这张表在**素材还不存在时**就要能读——它回答的是
  /// 「我该准备什么」，而 sha256 得等文件到手才算得出来。
  /// `scripts/fixture_server.sh` 会拿它列出目录里还缺哪些素材。
  static const specs = <String, String>{
    taggedAudio: 'MP3，≥30s，带 TIT2/TPE1/APIC 标签，标题与文件名不同',
    sampleVideo: 'MP4(H.264+AAC)，≤10s，必须有音轨',
  };

  /// 文件名 → sha256（小写十六进制）。
  ///
  /// 只登记标识与校验和，**不含 URL**：预签名地址会过期、内网端点换环境就变，
  /// 写进来就没法「只改一个参数」了。下载地址由基地址拼出来：
  /// `$OMAO_TEST_FIXTURE_BASE_URL/<文件名>`，所以素材服务只要按原名平铺即可。
  /// sha256 是唯一的事实来源——不管文件从本地目录、公网还是内网来，
  /// 校验通过就说明是同一份，测试结果才可比。
  ///
  /// 新增素材：文件放进素材目录，跑 `bash scripts/fixture_server.sh manifest`
  /// 把它打印的字面量整段粘过来，不用手敲 sha256。
  static const manifest = <String, String>{
    // taggedAudio: '<sha256>',
    // sampleVideo: '<sha256>',
  };

  static bool get isConfigured => baseUrl.isNotEmpty;

  /// 用例声明处的 skip 条件。
  ///
  /// 必须是同步的：`patrolTest` 的 `skip` 在 `main()` 里就要定值，等不到下载。
  /// 因此「未配置」能跳过，而「配置了但拉取失败」只能当场失败——后者是真问题。
  static bool get shouldSkip => !isConfigured && allowMissing;

  /// 取回 [name] 并返回其本地绝对路径。
  ///
  /// 命中缓存直接返回；否则下载、校验 sha256、落盘。
  /// 任何一步出问题都抛出**说明白原因**的异常，避免伪装成断言失败。
  static Future<String> require(String name) async {
    final expected = manifest[name];
    if (expected == null) {
      throw StateError(
        '素材 "$name" 不在 FixtureStore.manifest 里。'
        '把文件放进素材目录后跑 `bash scripts/fixture_server.sh manifest`，'
        '将它打印的清单粘进 manifest 再引用。'
        '${specs[name] == null ? '' : '该素材的规格：${specs[name]}'}',
      );
    }

    if (!isConfigured) {
      throw StateError(
        '需要素材 "$name"，但没有配置 OMAO_TEST_FIXTURE_BASE_URL。\n'
        '给脚本传 FIXTURE_BASE_URL=<地址> 指向素材服务；'
        '或传 ALLOW_MISSING_FIXTURES=1 显式跳过依赖素材的用例。',
      );
    }

    // 以 sha256 为主的内容寻址：素材内容变了校验和就变，自然落到新文件上，
    // 不会读到上一版的陈旧缓存。
    final cacheDir = Directory(
      p.join((await getApplicationSupportDirectory()).path, 'patrol_fixtures'),
    );
    await cacheDir.create(recursive: true);
    final cached = File(p.join(cacheDir.path, '${expected}_$name'));

    if (await cached.exists() && await _sha256Of(cached) == expected) {
      return cached.path;
    }

    final bytes = await _download(name);
    final actual = sha256.convert(bytes).toString();
    if (actual != expected) {
      throw StateError(
        '素材 "$name" 校验失败：期望 $expected，实际 $actual。'
        '要么服务上的文件不是登记的那一份，要么 manifest 该更新了。',
      );
    }

    // 先写临时文件再改名：下载中途失败不会在缓存里留下半个文件，
    // 而半个文件恰好能通过「存在」检查、却过不了校验，徒增困惑。
    final staging = File('${cached.path}.part');
    await staging.writeAsBytes(bytes, flush: true);
    await staging.rename(cached.path);

    return cached.path;
  }

  static Future<List<int>> _download(String name) async {
    final uri = Uri.parse('${baseUrl.replaceAll(RegExp(r'/+$'), '')}/$name');
    final client = HttpClient();
    try {
      final response = await client.getUrl(uri).then((req) => req.close());
      if (response.statusCode != HttpStatus.ok) {
        throw StateError('拉取素材 "$name" 失败：HTTP ${response.statusCode}（$uri）');
      }

      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
      }
      return bytes;
    } on SocketException catch (error) {
      throw StateError(
        '连不上素材服务（$uri）：$error\n'
        'Android 真机指向本机时，别忘了 adb reverse tcp:<端口> tcp:<端口>。',
      );
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> _sha256Of(File file) async {
    return sha256.convert(await file.readAsBytes()).toString();
  }
}
