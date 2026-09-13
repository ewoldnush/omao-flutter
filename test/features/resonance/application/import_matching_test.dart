import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:archive/archive.dart';
import 'package:omao_app/features/resonance/application/services/import_service.dart';

import '../../../support/test_resources.dart';

void main() {
  final service = ImportService(importDirectory: '/tmp/import-matching-test');
  String? pick(String media, List<String> candidates, List<String>? formats) =>
      service.selectAutomaticResourceMatch(
        mediaBaseName: media,
        candidates: candidates,
        extensionPriority: formats,
      );

  test('resonance.import.match.exact-basename', () {
    expect(pick('文件', ['/x/文件.vtt'], _subtitles), '/x/文件.vtt');
    expect(pick('文件', ['/x/文件.png'], _covers), '/x/文件.png');
    expect(pick('文件', ['/x/文件.txt'], _scripts), '/x/文件.txt');
  });
  test('resonance.import.match.media-basename-prefix', () {
    expect(pick('文件', ['/x/文件.wav.vtt'], _subtitles), '/x/文件.wav.vtt');
  });
  test('resonance.import.match.first-segment', () {
    expect(pick('文件.声音', ['/x/文件.字幕.vtt'], _subtitles), '/x/文件.字幕.vtt');
  });
  test('resonance.import.match.rule-priority', () {
    expect(
      pick('文件.声音', ['/x/文件.字幕.srt', '/x/文件.声音.vtt'], _subtitles),
      '/x/文件.声音.vtt',
    );
  });
  test('resonance.import.match.subtitle-format-priority', () {
    expect(pick('文件', ['/x/文件.vtt', '/x/文件.srt'], _subtitles), '/x/文件.srt');
  });
  test('resonance.import.match.cover-format-priority', () {
    expect(pick('文件', ['/x/文件.png', '/x/文件.jpeg'], _covers), '/x/文件.jpeg');
  });
  test('resonance.import.match.lexical-tiebreak', () {
    expect(
      pick('文件', ['/x/文件.wav.b.vtt', '/x/文件.wav.a.vtt'], _subtitles),
      '/x/文件.wav.a.vtt',
    );
  });
  test('resonance.import.match.multi-media-independent', () {
    const candidates = ['/x/文件.sub', '/x/文件.ogg.srt', '/x/文件.2.srt'];
    expect(pick('文件', candidates, _subtitles), '/x/文件.sub');
    expect(pick('文件.ogg', candidates, _subtitles), '/x/文件.ogg.srt');
    expect(pick('文件.2', candidates, _subtitles), '/x/文件.2.srt');
  });
  test('resonance.import.match.unmatched-resources-not-auto-bound', () {
    expect(pick('文件1', ['/x/文件.stl'], _subtitles), isNull);
    expect(pick('文件1', ['/x/文件.png'], _covers), isNull);
    expect(pick('文件1', ['/x/文件.txt'], _scripts), isNull);
  });
  test('resonance.import.match.zip-and-files-consistent', () async {
    final resources = TestResources();
    final files = await resources.temporaryDirectory('import_match_zip_');
    addTearDown(resources.dispose);
    final names = ['文件.wav', '文件.vtt', '文件.png', '文件.txt'];
    final paths = <String>[];
    for (final name in names) {
      final file = File('${files.path}/$name')..writeAsStringSync('x');
      paths.add(file.path);
    }
    final archive = Archive();
    for (final name in names) { archive.addFile(ArchiveFile(name, 1, [120])); }
    final zip = File('${files.path}/fixture.zip')..writeAsBytesSync(ZipEncoder().encode(archive)!);
    final direct = await service.prepareFilesPreview(paths);
    final zipped = await service.prepareZipPreview(zip.path);
    expect(zipped.items.map((x) => '${x.name}:${x.matchedTo}').toSet(), direct.items.map((x) => '${x.name}:${x.matchedTo}').toSet());
  });
}

const _subtitles = ['srt', 'vtt', 'sub', 'stl', 'lrc'];
const _covers = [
  'jpeg',
  'jpg',
  'png',
  'tiff',
  'tif',
  'gif',
  'webp',
  'bmp',
  'heif',
  'heic',
  'hdr',
];
const _scripts = ['md', 'markdown', 'pdf', 'txt'];
