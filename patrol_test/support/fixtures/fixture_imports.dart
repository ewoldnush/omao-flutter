import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/core/storage/file_manager.dart';
import 'package:path/path.dart' as p;

import '../fixture_store.dart';

/// 将已校验的 fixture 放入当前测试用户的真实 imports 目录。
///
/// 缓存文件按 SHA 命名没有扩展名，因此目标文件名必须依据 [ResolvedFixture.sourcePath]
/// 恢复扩展名，才能通过产品媒体校验。
abstract final class FixtureImports {
  static Future<String> copyIntoCurrentUserImports(
    ProviderContainer container,
    ResolvedFixture fixture, {
    required String stem,
  }) async {
    final extension = p.extension(fixture.sourcePath);
    if (extension.isEmpty) {
      throw StateError('fixture 原始路径 "${fixture.sourcePath}" 缺少文件扩展名。');
    }
    final directory = container.read(fileManagerProvider).getImportDirectory();
    await Directory(directory).create(recursive: true);
    final destination = File(p.join(directory, '$stem$extension'));
    await File(fixture.path).copy(destination.path);
    return destination.path;
  }
}
