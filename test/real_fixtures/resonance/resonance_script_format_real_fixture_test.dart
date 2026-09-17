@Tags(['real-fixture'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/models/import_preview.dart';
import 'package:omao_app/features/resonance/application/services/import_service.dart';
import 'package:path/path.dart' as p;

import '../../support/test_resources.dart';
import '../../../test_support/fixtures/flutter_fixture_protocol.dart';
import 'real_fixture_format_support.dart';

void main() {
  test(
    'resonance.format.script.pdf.classifies-as-real-script',
    () async {
      final fixture = await requireFixture(
        FlutterFixtureSlot.resonanceFormatScriptPdf,
      );
      final resources = TestResources();
      addTearDown(resources.dispose);
      final directory = await resources.temporaryDirectory(
        '.resonance_script_format_',
        parent: Directory.current,
      );
      final scriptPath = p.join(directory.path, p.basename(fixture.sourcePath));
      await fixture.file.copy(scriptPath);
      final audioPath = p.setExtension(scriptPath, '.mp3');
      await File(audioPath).writeAsBytes([0]);

      final preview = await ImportService(
        importDirectory: directory.path,
      ).prepareFilesPreview([audioPath, scriptPath]);
      final script = preview.items.singleWhere(
        (item) => item.path == scriptPath,
      );

      expect(script.type, ImportPreviewItemType.script);
      expect(script.selectable, isTrue);
      expect(script.selected, isTrue);
      expect(script.matchedTo, p.basename(audioPath));
    },
    skip: skipReasonForFixtureScenario(
      FlutterFixtureScenario.resonanceFormatScript,
    ),
  );
}
