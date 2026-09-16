import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/services/import_service.dart';

import '../../../support/test_resources.dart';

void main() {
  test('resonance.import.zip.password-required', () async {
    final resources = TestResources();
    addTearDown(resources.dispose);
    final directory = await resources.temporaryDirectory('zip_password_');
    final service = ImportService(importDirectory: '${directory.path}/imports');
    final zip = await _encryptedZip(directory, 'secret');

    await expectLater(
      service.prepareZipPreview(zip.path),
      throwsA(predicate((Object error) => error.toString().contains('密码'))),
    );
    expect(await Directory('${directory.path}/imports').exists(), isFalse);
  });

  test('resonance.import.zip.password-wrong-and-correct', () async {
    final resources = TestResources();
    addTearDown(resources.dispose);
    final directory = await resources.temporaryDirectory('zip_password_');
    final service = ImportService(importDirectory: '${directory.path}/imports');
    final zip = await _encryptedZip(directory, 'secret');

    await expectLater(
      service.prepareZipPreview(zip.path, password: 'wrong'),
      throwsA(predicate((Object error) => error.toString().contains('密码'))),
    );
    final preview = await service.prepareZipPreview(
      zip.path,
      password: 'secret',
    );
    expect(preview.items.single.name, 'song.mp3');
  });
}

Future<File> _encryptedZip(Directory directory, String password) async {
  final archive = Archive()..addFile(ArchiveFile('song.mp3', 3, [1, 2, 3]));
  final file = File('${directory.path}/encrypted.zip');
  await file.writeAsBytes(ZipEncoder(password: password).encode(archive)!);
  return file;
}
