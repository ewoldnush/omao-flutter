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
  test(
    'resonance.format.cover.supported-images.classifies-as-real-covers',
    () async {
      final fixtures = await requireFixtureScenario(
        FlutterFixtureScenario.resonanceFormatCover,
      );
      final resources = TestResources();
      addTearDown(resources.dispose);
      final importDirectory = await resources.temporaryDirectory(
        '.resonance_image_format_',
        parent: Directory.current,
      );
      final paths = <String>[];
      for (final slot in _imageSlots) {
        paths.add(
          (await copyFixture(fixtures[slot], importDirectory, slot)).path,
        );
      }
      final preview = await ImportService(
        importDirectory: importDirectory.path,
      ).prepareFilesPreview(paths);

      expect(preview.items, hasLength(_imageSlots.length));
      expect(
        preview.items.every(
          (item) => item.type == ImportPreviewItemType.cover && item.selectable,
        ),
        isTrue,
      );
    },
    skip: skipReasonForFixtureScenario(
      FlutterFixtureScenario.resonanceFormatCover,
    ),
  );
}

const _imageSlots = [
  FlutterFixtureSlot.resonanceFormatCoverJpeg,
  FlutterFixtureSlot.resonanceFormatCoverPng,
  FlutterFixtureSlot.resonanceFormatCoverTiff,
  FlutterFixtureSlot.resonanceFormatCoverGif,
  FlutterFixtureSlot.resonanceFormatCoverWebp,
];
