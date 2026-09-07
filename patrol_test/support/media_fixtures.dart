import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/file_manager.dart';
import 'package:omao_app/features/resonance/application/providers/import_providers.dart';
import 'package:omao_app/features/resonance/application/services/import_service.dart';
import 'package:path/path.dart' as p;

/// 导入用例的素材文件。
///
/// **不往仓库里放二进制**：这里的 WAV 与 PNG 都是运行时按字节拼出来的。
/// 好处是尺寸、时长、采样率想改就改，也不用 review 一坨看不懂的二进制 diff。
///
/// 之所以敢这么干，是因为 WAV 本质上就是「44 字节头 + 裸 PCM」，没有压缩、
/// 不需要编码器。MP3、视频就没这个待遇，真要测只能提交真文件。
abstract final class MediaFixtures {
  /// 建一个本轮用例独占的临时目录，用例结束自动删。
  static Future<Directory> createDir() async {
    final dir = await Directory.systemTemp.createTemp('omao_patrol_fixture_');
    addTearDown(() async {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    });
    return dir;
  }

  /// 写一个静音 WAV，返回绝对路径。
  ///
  /// 必须是**真能解码**的文件：导入流程的时长探测会起一个真的 just_audio
  /// 播放器去 `setFilePath`，随机字节改个 .wav 后缀是过不了的。选 8kHz 单声道
  /// 是因为它在 Android MediaExtractor 与 iOS AVFoundation 上都不需要编解码器。
  static Future<String> writeWav(
    Directory dir, {
    required String name,
    int sampleRate = 8000,
    Duration duration = const Duration(milliseconds: 200),
  }) async {
    final file = File(p.join(dir.path, '$name.wav'));
    await file.writeAsBytes(
      silentWavBytes(sampleRate: sampleRate, duration: duration),
      flush: true,
    );
    return file.path;
  }

  /// 写一个 1x1 的 PNG，返回绝对路径。
  ///
  /// 封面只走文件复制与 `Image.file` 渲染，不做解码校验，所以最小合法 PNG 足够。
  static Future<String> writePng(Directory dir, {required String name}) async {
    final file = File(p.join(dir.path, '$name.png'));
    await file.writeAsBytes(_tinyPng, flush: true);
    return file.path;
  }

  /// 单声道 16-bit PCM 的静音 WAV 字节。
  static Uint8List silentWavBytes({
    int sampleRate = 8000,
    Duration duration = const Duration(milliseconds: 200),
  }) {
    const channels = 1;
    const bitsPerSample = 16;
    const bytesPerSample = bitsPerSample ~/ 8;

    final frames =
        (sampleRate * duration.inMilliseconds / Duration.millisecondsPerSecond)
            .round();
    final dataBytes = frames * channels * bytesPerSample;

    // 44 字节标准头；采样区保持全 0，即静音。
    final bytes = Uint8List(44 + dataBytes);
    final view = ByteData.view(bytes.buffer);

    void ascii(int offset, String tag) {
      for (var i = 0; i < tag.length; i++) {
        bytes[offset + i] = tag.codeUnitAt(i);
      }
    }

    // WAV 的多字节字段一律小端序。
    ascii(0, 'RIFF');
    view.setUint32(4, 36 + dataBytes, Endian.little); // 后续全部字节数
    ascii(8, 'WAVE');

    ascii(12, 'fmt ');
    view.setUint32(16, 16, Endian.little); // fmt 块长度
    view.setUint16(20, 1, Endian.little); // 1 = PCM，无压缩
    view.setUint16(22, channels, Endian.little);
    view.setUint32(24, sampleRate, Endian.little);
    view.setUint32(
      28,
      sampleRate * channels * bytesPerSample,
      Endian.little,
    ); // 字节率
    view.setUint16(32, channels * bytesPerSample, Endian.little); // 块对齐
    view.setUint16(34, bitsPerSample, Endian.little);

    ascii(36, 'data');
    view.setUint32(40, dataBytes, Endian.little);

    return bytes;
  }

  /// 1x1 全透明 PNG，67 字节。
  static final Uint8List _tinyPng = Uint8List.fromList(const [
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // 签名
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, // IHDR
    0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, // 1x1
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89,
    0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54, // IDAT
    0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, 0x05, 0x00, 0x01,
    0x0D, 0x0A, 0x2D, 0xB4,
    0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, // IEND
    0xAE, 0x42, 0x60, 0x82,
  ]);
}

/// 把系统文件选择器换成固定返回值的假实现。
///
/// 继承而非实现：`ImportService` 是具体类，没有抽象接口，但真正碰 FilePicker 的
/// 只有下面这两个方法，其余全是纯文件 I/O。只覆盖这两个，等于**只把原生弹窗
/// 摘掉，其余导入逻辑全是真的**——预览分析、时长探测、复制落盘一个都没绕过。
class FakeImportService extends ImportService {
  FakeImportService({
    required super.importDirectory,
    required this.pickedFiles,
    this.pickedZip,
  });

  /// `pickFiles()` 的返回值。为 null 模拟用户取消。
  final List<String>? pickedFiles;

  /// `pickZipFile()` 的返回值。
  final String? pickedZip;

  @override
  Future<List<String>?> pickFiles() async => pickedFiles;

  @override
  Future<String?> pickZipFile() async => pickedZip;
}

/// 覆盖 [importServiceProvider]，让「选文件」直接返回 [files]。
///
/// 导入目录仍按真实逻辑从 [fileManagerProvider] 取，落盘位置与线上一致。
Override fakeImportOverride({List<String>? files, String? zip}) {
  return importServiceProvider.overrideWith((ref) async {
    final fileManager = ref.read(fileManagerProvider);
    return FakeImportService(
      importDirectory: fileManager.getImportDirectory(),
      pickedFiles: files,
      pickedZip: zip,
    );
  });
}
