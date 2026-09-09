import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/services/media_support.dart';

void main() {
  test('resonance.import.media-content-extension-mismatch', () async {
    final directory = await Directory.systemTemp.createTemp('media_format_');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/song.mp3')
      ..writeAsBytesSync(const [0x89, 0x50, 0x4E, 0x47]);

    await expectLater(
      ResonanceMediaSupport.ensureLikelyPlayableMediaFile(
        file.path,
        label: '媒体文件',
      ),
      throwsA(isA<Exception>()),
    );
  });
}
