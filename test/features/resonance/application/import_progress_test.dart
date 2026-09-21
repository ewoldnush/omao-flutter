import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/models/import_preview.dart';
import 'package:omao_app/features/resonance/application/providers/import_providers.dart';
import 'package:omao_app/features/resonance/application/services/import_service.dart';
import 'package:omao_app/features/resonance/application/services/zip_password_verifier.dart';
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

  test('resonance.import.zip.preview-selection.toggle', () {
    final resources = TestResources();
    final container = resources.providerContainer();
    addTearDown(resources.dispose);
    final notifier = container.read(importProgressNotifierProvider.notifier);
    notifier.state = _zipState();

    notifier.togglePreviewSelection('archive/song.mp3');
    notifier.togglePreviewSelection('archive/notes.docx');

    final items = notifier.state.preview!.items;
    expect(items[0].selected, isFalse);
    expect(items[1].selected, isTrue);
    expect(items[1].matchedTo, 'song.mp3');
    expect(items[2].selected, isFalse);
  });

  test('resonance.import.zip.preview-selection.select-all-and-invert', () {
    final resources = TestResources();
    final container = resources.providerContainer();
    addTearDown(resources.dispose);
    final notifier = container.read(importProgressNotifierProvider.notifier);
    notifier.state = _zipState();

    notifier.selectAll();
    expect(notifier.state.preview!.items.map((item) => item.selected), [
      true,
      true,
      false,
    ]);
    notifier.invertSelection();
    expect(notifier.state.preview!.items.map((item) => item.selected), [
      false,
      false,
      false,
    ]);
    expect(notifier.state.preview!.items[1].matchedTo, 'song.mp3');
  });

  test(
    'resonance.import.zip.password-precheck.provider-updates-state',
    () async {
      final resources = TestResources();
      addTearDown(resources.dispose);
      final directory = await resources.temporaryDirectory('zip_precheck_');
      final zip = File('${directory.path}/encrypted.zip');
      final archive = Archive()..addFile(ArchiveFile('song.mp3', 3, [1, 2, 3]));
      await zip.writeAsBytes(ZipEncoder(password: 'secret').encode(archive)!);
      final service = ImportService(
        importDirectory: '${directory.path}/imports',
      );
      final preview = await service.prepareZipPreview(zip.path);
      final container = resources.providerContainer(
        overrides: [importServiceProvider.overrideWith((ref) async => service)],
      );
      final subscription = container.listen(
        importProgressNotifierProvider,
        (_, _) {},
        fireImmediately: true,
      );
      addTearDown(subscription.close);
      final notifier = container.read(importProgressNotifierProvider.notifier);
      notifier.state = ImportState(
        status: ImportStatus.preview,
        preview: preview,
      );

      notifier.setZipPassword('wrong');
      expect(
        notifier.state.zipPasswordCheckStatus,
        ZipPasswordCheckStatus.unchecked,
      );
      await notifier.precheckZipPassword();
      expect(
        notifier.state.zipPasswordCheckStatus,
        ZipPasswordCheckStatus.rejected,
      );

      notifier.setZipPassword('secret');
      await notifier.precheckZipPassword();
      expect(
        notifier.state.zipPasswordCheckStatus,
        ZipPasswordCheckStatus.accepted,
      );
    },
  );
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

ImportState _zipState() => ImportState(
  status: ImportStatus.preview,
  preview: const ImportPreview(
    sourceType: ImportSourceType.zip,
    archivePath: '/tmp/archive.zip',
    items: [
      ImportPreviewItem(
        path: 'archive/song.mp3',
        name: 'song.mp3',
        type: ImportPreviewItemType.audio,
        selected: true,
        selectable: true,
      ),
      ImportPreviewItem(
        path: 'archive/song.srt',
        name: 'song.srt',
        type: ImportPreviewItemType.subtitle,
        selected: true,
        selectable: true,
        matchedTo: 'song.mp3',
      ),
      ImportPreviewItem(
        path: 'archive/notes.docx',
        name: 'notes.docx',
        type: ImportPreviewItemType.unsupported,
        selected: false,
        selectable: false,
      ),
    ],
  ),
);
