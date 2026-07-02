import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/media_path_resolver.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempRoot;
  late MediaPathResolver resolver;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('omao_path_resolver_');
    final userRoot = p.join(tempRoot.path, 'users', '8');
    final importDirectory = p.join(userRoot, 'imports');
    await Directory(importDirectory).create(recursive: true);
    await Directory(p.join(importDirectory, 'translated_subtitles')).create(
      recursive: true,
    );

    resolver = MediaPathResolver(
      importDirectory: importDirectory,
      userRoot: userRoot,
    );
  });

  tearDown(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('toStoredPath keeps imports subdirectory relative path', () {
    final absolute = p.join(
      resolver.importDirectory,
      'translated_subtitles',
      'entry_132_test_zh.srt',
    );

    expect(
      resolver.toStoredPath(absolute),
      'translated_subtitles/entry_132_test_zh.srt',
    );
  });

  test('toStoredPath keeps flat imports file as basename', () {
    final absolute = p.join(resolver.importDirectory, 'vtt测试.vtt');

    expect(resolver.toStoredPath(absolute), 'vtt测试.vtt');
  });

  test('resolve restores imports subdirectory from stored relative path', () {
    final resolved = resolver.resolve(
      'translated_subtitles/entry_132_test_zh.srt',
    );

    expect(
      resolved,
      p.join(
        resolver.importDirectory,
        'translated_subtitles',
        'entry_132_test_zh.srt',
      ),
    );
  });

  test('resolveExisting finds legacy basename-only translated subtitle', () async {
    const stored = 'entry_132_test_zh.srt';
    final legacyPath = p.join(
      resolver.importDirectory,
      'translated_subtitles',
      stored,
    );
    await File(legacyPath).writeAsString('1\n00:00:00,000 --> 00:00:01,000\nhi\n');

    final existing = await resolver.resolveExisting(stored);

    expect(existing, legacyPath);
    expect(
      resolver.toStoredPath(existing!),
      'translated_subtitles/entry_132_test_zh.srt',
    );
  });
}
