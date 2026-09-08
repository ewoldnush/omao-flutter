import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/services/import_service.dart';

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
      pick('文件', ['/x/文件.字幕.srt', '/x/文件.wav.vtt'], _subtitles),
      '/x/文件.wav.vtt',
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
