import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/profile/application/services/app_update_download_service.dart';
import 'package:path/path.dart' as p;

import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late TestResources resources;
  late Directory cacheRoot;
  late Directory supportRoot;

  setUp(() async {
    resources = TestResources();
    cacheRoot = await resources.temporaryDirectory('omao_update_cache_');
    supportRoot = await resources.temporaryDirectory('omao_update_support_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getTemporaryDirectory':
              return cacheRoot.path;
            case 'getApplicationSupportDirectory':
              return supportRoot.path;
          }
          return null;
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await resources.dispose();
  });

  test(
    'core.storage.app-update-cache.cleanup.deletes-expired-and-obsolete-apks',
    () async {
      final updates = await _updatesDirectory(cacheRoot);
      final expired = await _writeApk(updates, 'expired.apk');
      await expired.setLastModified(
        DateTime.now().subtract(const Duration(days: 8)),
      );
      await _writeApk(updates, 'omao-1.0.0.apk');
      await File(p.join(updates.path, 'current.json')).writeAsString(
        jsonEncode({'filename': 'missing.apk', 'version': '1.0.0'}),
      );

      final deleted = await AppUpdateDownloadService.instance.cleanupStaleApks(
        installedVersion: '2.0.0',
      );

      expect(deleted, 3);
      expect(await expired.exists(), isFalse);
      expect(
        await File(p.join(updates.path, 'omao-1.0.0.apk')).exists(),
        isFalse,
      );
      expect(
        await File(p.join(updates.path, 'current.json')).exists(),
        isFalse,
      );
    },
  );

  test(
    'core.storage.app-update-cache.cleanup.keeps-newer-and-unrelated-files',
    () async {
      final updates = await _updatesDirectory(cacheRoot);
      final newer = await _writeApk(updates, 'omao-3.0.0.apk');
      final unversioned = await _writeApk(updates, 'omao-release-latest.apk');
      final note = await File(
        p.join(updates.path, 'note.txt'),
      ).writeAsString('keep');
      final imports =
          await Directory(p.join(cacheRoot.path, 'imports')).create();
      final userMedia = await File(
        p.join(imports.path, 'keep.mp3'),
      ).writeAsString('user media');

      expect(
        await AppUpdateDownloadService.instance.cleanupStaleApks(
          installedVersion: '2.0.0',
        ),
        0,
      );
      expect(await newer.exists(), isTrue);
      expect(await unversioned.exists(), isTrue);
      expect(await note.exists(), isTrue);
      expect(await userMedia.exists(), isTrue);
    },
  );

  test('core.storage.app-update-cache.hit-within-ttl', () async {
    final now = DateTime(2026, 9, 18, 12);
    final updates = await _updatesDirectory(cacheRoot);
    final apk = await _writeApk(updates, 'omao-3.0.0.apk');
    await apk.setLastModified(now.subtract(const Duration(days: 6)));
    await File(p.join(updates.path, 'current.json')).writeAsString(
      jsonEncode({
        'url': 'https://example.invalid/omao.apk',
        'version': '3.0.0',
        'filename': 'omao-3.0.0.apk',
      }),
    );

    expect(
      await _testableService(
        cacheRoot,
        supportRoot,
        now,
      ).resolveCachedApkForTesting(
        url: 'https://example.invalid/omao.apk',
        version: '3.0.0',
      ),
      isA<File>().having((file) => file.path, 'path', apk.path),
    );
  });

  test('core.storage.app-update-cache.expired-is-not-reused', () async {
    final now = DateTime(2026, 9, 18, 12);
    final updates = await _updatesDirectory(cacheRoot);
    final apk = await _writeApk(updates, 'omao-3.0.0.apk');
    await apk.setLastModified(now.subtract(const Duration(days: 8)));
    await File(p.join(updates.path, 'current.json')).writeAsString(
      jsonEncode({
        'url': 'https://example.invalid/omao.apk',
        'version': '3.0.0',
        'filename': 'omao-3.0.0.apk',
      }),
    );

    expect(
      await _testableService(
        cacheRoot,
        supportRoot,
        now,
      ).resolveCachedApkForTesting(
        url: 'https://example.invalid/omao.apk',
        version: '3.0.0',
      ),
      isNull,
    );
  });

  test('core.storage.app-update-cache.hit.rejects-manifest-mismatch', () async {
    final now = DateTime(2026, 9, 18, 12);
    final updates = await _updatesDirectory(cacheRoot);
    await _writeApk(updates, 'omao-3.0.0.apk');
    await File(p.join(updates.path, 'current.json')).writeAsString(
      jsonEncode({
        'url': 'https://example.invalid/another.apk',
        'version': '2.0.0',
        'filename': 'omao-3.0.0.apk',
      }),
    );

    expect(
      await _testableService(
        cacheRoot,
        supportRoot,
        now,
      ).resolveCachedApkForTesting(
        url: 'https://example.invalid/omao.apk',
        version: '3.0.0',
      ),
      isNull,
    );
  });

  test(
    'core.storage.app-update-cache.hit.accepts-exact-ttl-boundary',
    () async {
      final now = DateTime(2026, 9, 18, 12);
      final updates = await _updatesDirectory(cacheRoot);
      final apk = await _writeApk(updates, 'omao-3.0.0.apk');
      await apk.setLastModified(now.subtract(AppUpdateDownloadService.apkTtl));
      await File(p.join(updates.path, 'current.json')).writeAsString(
        jsonEncode({
          'url': 'https://example.invalid/omao.apk',
          'version': '3.0.0',
          'filename': 'omao-3.0.0.apk',
        }),
      );

      expect(
        await _testableService(
          cacheRoot,
          supportRoot,
          now,
        ).resolveCachedApkForTesting(
          url: 'https://example.invalid/omao.apk',
          version: '3.0.0',
        ),
        isA<File>().having((file) => file.path, 'path', apk.path),
      );
    },
  );

  test('core.storage.app-update-cache.cleanup.keeps-active-download', () async {
    final now = DateTime(2026, 9, 18, 12);
    final updates = await _updatesDirectory(cacheRoot);
    final active = await _writeApk(updates, 'active.apk');
    await active.setLastModified(now.subtract(const Duration(days: 8)));

    expect(
      await _testableService(
        cacheRoot,
        supportRoot,
        now,
        activeDownloadFilename: 'active.apk',
      ).cleanupStaleApks(installedVersion: '2.0.0'),
      0,
    );
    expect(await active.exists(), isTrue);
  });

  test(
    'core.storage.app-update-cache.cleanup.delete-failure-degrades',
    () async {
      final now = DateTime(2026, 9, 18, 12);
      final updates = await _updatesDirectory(cacheRoot);
      final blocked = await _writeApk(updates, 'blocked.apk');
      final removable = await _writeApk(updates, 'omao-1.0.0.apk');
      await blocked.setLastModified(now.subtract(const Duration(days: 8)));

      final service = _testableService(
        cacheRoot,
        supportRoot,
        now,
        deleteFile: (file) async {
          if (p.basename(file.path) == 'blocked.apk') {
            throw FileSystemException('delete denied', file.path);
          }
          await file.delete();
        },
      );
      expect(await service.cleanupStaleApks(installedVersion: '2.0.0'), 1);
      expect(await blocked.exists(), isTrue);
      expect(await removable.exists(), isFalse);
    },
  );

  test(
    'core.storage.app-update-cache.cleanup.legacy-support-directory',
    () async {
      final now = DateTime(2026, 9, 18, 12);
      final updates = await _updatesDirectory(supportRoot);
      final expired = await _writeApk(updates, 'legacy.apk');
      await expired.setLastModified(now.subtract(const Duration(days: 8)));

      expect(
        await _testableService(
          cacheRoot,
          supportRoot,
          now,
        ).cleanupStaleApks(installedVersion: '2.0.0'),
        1,
      );
      expect(await expired.exists(), isFalse);
    },
  );

  test(
    'profile.app-update-download.installer-return-keeps-retry-state',
    () async {
      final service = _testableService(
        cacheRoot,
        supportRoot,
        DateTime(2026, 9, 18, 12),
        initialPhase: AppUpdateDownloadPhase.installing,
      );
      final state = service.states.first;

      service.markInstallIncompleteOnResume();

      expect(
        await state,
        isA<AppUpdateDownloadState>()
            .having(
              (value) => value.phase,
              'phase',
              AppUpdateDownloadPhase.failed,
            )
            .having((value) => value.message, 'message', '安装尚未完成，请重试。'),
      );
      expect(service.currentState.phase, AppUpdateDownloadPhase.failed);
    },
  );
}

AppUpdateDownloadService _testableService(
  Directory cacheRoot,
  Directory supportRoot,
  DateTime now, {
  String? activeDownloadFilename,
  Future<void> Function(File)? deleteFile,
  AppUpdateDownloadPhase initialPhase = AppUpdateDownloadPhase.idle,
}) => AppUpdateDownloadService.testable(
  temporaryDirectory: () async => cacheRoot,
  applicationSupportDirectory: () async => supportRoot,
  now: () => now,
  activeDownloadFilename: activeDownloadFilename,
  deleteFile: deleteFile,
  initialPhase: initialPhase,
);

Future<Directory> _updatesDirectory(Directory root) async {
  final directory = Directory(p.join(root.path, 'app_updates'));
  await directory.create(recursive: true);
  return directory;
}

Future<File> _writeApk(Directory directory, String name) async {
  final file = File(p.join(directory.path, name));
  await file.writeAsString('apk');
  return file;
}
