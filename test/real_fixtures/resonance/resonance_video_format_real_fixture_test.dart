@Tags(['real-fixture'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/models/import_preview.dart';
import 'package:omao_app/features/resonance/application/services/import_service.dart';

import '../../support/test_resources.dart';
import '../../../test_support/fixtures/flutter_fixture_protocol.dart';
import 'real_fixture_format_support.dart';

void main() {
  for (final slot in _videoSlots) {
    test(
      'resonance.format.video.${fixtureExtension(slot)}.routes-to-audio-extraction',
      () async {
        final fixture = await requireFixture(slot);
        final resources = TestResources();
        addTearDown(resources.dispose);
        final importDirectory = await resources.temporaryDirectory(
          '.resonance_video_format_',
          parent: Directory.current,
        );
        final video = await copyFixture(fixture, importDirectory, slot);
        final preview = await ImportService(
          importDirectory: importDirectory.path,
        ).prepareFilesPreview([video.path]);

        expect(preview.selectedMediaItems, hasLength(1));
        expect(
          preview.selectedMediaItems.single.type,
          ImportPreviewItemType.video,
        );
      },
      skip: skipReasonForFixtureScenario(
        FlutterFixtureScenario.resonanceFormatVideo,
      ),
    );
  }
}

const _videoSlots = [
  FlutterFixtureSlot.resonanceFormatVideoMp4,
  FlutterFixtureSlot.resonanceFormatVideoMov,
  FlutterFixtureSlot.resonanceFormatVideoMkv,
  FlutterFixtureSlot.resonanceFormatVideoAvi,
];
