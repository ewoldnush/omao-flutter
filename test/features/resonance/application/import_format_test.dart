import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/models/import_preview.dart';
import 'package:omao_app/features/resonance/application/services/import_service.dart';

void main() {
  final service = ImportService(importDirectory: '/tmp/import-format-test');

  test('resonance.import.format.case-insensitive', () async {
    final preview = await service.prepareFilesPreview([
      '/tmp/SONG.MP3',
      '/tmp/SONG.SRT',
      '/tmp/SONG.JPG',
      '/tmp/SONG.MD',
    ]);

    expect(
      preview.items.map((item) => item.type),
      containsAll(<ImportPreviewItemType>[
        ImportPreviewItemType.audio,
        ImportPreviewItemType.subtitle,
        ImportPreviewItemType.cover,
        ImportPreviewItemType.script,
      ]),
    );
  });

  test('resonance.import.format.supported-matrix', () async {
    const audio = [
      'mp3',
      'wav',
      'flac',
      'aac',
      'm4a',
      'ogg',
      'wma',
      'opus',
      'amr',
      'aiff',
      'aif',
    ];
    const video = [
      'mp4',
      'mkv',
      'avi',
      'mov',
      'wmv',
      'flv',
      'webm',
      'm4v',
      '3gp',
    ];
    const subtitles = ['srt', 'vtt', 'lrc', 'sub', 'stl'];
    const covers = [
      'jpg',
      'jpeg',
      'png',
      'tiff',
      'tif',
      'bmp',
      'webp',
      'gif',
      'heif',
      'heic',
      'hdr',
    ];
    const scripts = ['md', 'markdown', 'pdf', 'txt'];
    final paths = [
      ...audio.map((ext) => '/tmp/a.$ext'),
      ...video.map((ext) => '/tmp/v.$ext'),
      ...subtitles.map((ext) => '/tmp/s.$ext'),
      ...covers.map((ext) => '/tmp/c.$ext'),
      ...scripts.map((ext) => '/tmp/t.$ext'),
    ];

    final preview = await service.prepareFilesPreview(paths);
    expect(preview.items.where((i) => i.selectable), hasLength(paths.length));
    expect(
      preview.items.where((i) => i.type == ImportPreviewItemType.audio),
      hasLength(audio.length),
    );
    expect(
      preview.items.where((i) => i.type == ImportPreviewItemType.video),
      hasLength(video.length),
    );
    expect(
      preview.items.where((i) => i.type == ImportPreviewItemType.subtitle),
      hasLength(subtitles.length),
    );
    expect(
      preview.items.where((i) => i.type == ImportPreviewItemType.cover),
      hasLength(covers.length),
    );
    expect(
      preview.items.where((i) => i.type == ImportPreviewItemType.script),
      hasLength(scripts.length),
    );
  });

  test('resonance.import.format.unsupported-rejected', () async {
    final preview = await service.prepareFilesPreview([
      '/tmp/song.mp3',
      '/tmp/notes.docx',
      '/tmp/no-extension',
    ]);

    final unsupported = preview.items.where((i) => !i.selectable).toList();
    expect(unsupported, hasLength(2));
    expect(
      unsupported.every(
        (item) => item.type == ImportPreviewItemType.unsupported,
      ),
      isTrue,
    );
  });
}
