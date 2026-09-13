import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/models/import_preview.dart';
import 'package:omao_app/features/resonance/application/providers/import_providers.dart';
import 'package:riverpod/riverpod.dart';

import '../../../support/test_resources.dart';

void main() {
  test('resonance.import.preview-selection.toggle', () {
    final resources = TestResources();
    final container = resources.providerContainer();
    addTearDown(resources.dispose);
    final notifier = container.read(importProgressNotifierProvider.notifier);
    notifier.state = _state();

    notifier.togglePreviewSelection('/tmp/song.mp3');
    expect(notifier.state.preview!.items.first.selected, isFalse);
    notifier.togglePreviewSelection('/tmp/notes.docx');
    expect(notifier.state.preview!.items.last.selected, isFalse);
  });

  test('resonance.import.preview-selection.select-all', () {
    final resources = TestResources();
    final container = resources.providerContainer();
    addTearDown(resources.dispose);
    final notifier = container.read(importProgressNotifierProvider.notifier);
    notifier.state = _state();

    notifier.selectAll();

    expect(notifier.state.preview!.items[0].selected, isTrue);
    expect(notifier.state.preview!.items[1].selected, isTrue);
    expect(notifier.state.preview!.items[2].selected, isFalse);
  });

  test('resonance.import.preview-selection.invert', () {
    final resources = TestResources();
    final container = resources.providerContainer();
    addTearDown(resources.dispose);
    final notifier = container.read(importProgressNotifierProvider.notifier);
    notifier.state = _state();

    notifier.invertSelection();

    expect(notifier.state.preview!.items[0].selected, isFalse);
    expect(notifier.state.preview!.items[1].selected, isFalse);
    expect(notifier.state.preview!.items[2].selected, isFalse);
  });
}

ImportState _state() => ImportState(
  status: ImportStatus.preview,
  preview: const ImportPreview(
    sourceType: ImportSourceType.files,
    items: [
      ImportPreviewItem(
        path: '/tmp/song.mp3',
        name: 'song.mp3',
        type: ImportPreviewItemType.audio,
        selected: true,
        selectable: true,
      ),
      ImportPreviewItem(
        path: '/tmp/song.srt',
        name: 'song.srt',
        type: ImportPreviewItemType.subtitle,
        selected: true,
        selectable: true,
        matchedTo: 'song.mp3',
      ),
      ImportPreviewItem(
        path: '/tmp/notes.docx',
        name: 'notes.docx',
        type: ImportPreviewItemType.unsupported,
        selected: false,
        selectable: false,
      ),
    ],
  ),
);
