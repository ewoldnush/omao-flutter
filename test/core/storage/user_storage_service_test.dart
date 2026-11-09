import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' hide isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/storage/user_database_write_coordinator.dart';
import 'package:omao_app/core/storage/user_storage_service.dart';
import 'package:path/path.dart' as p;
import 'package:riverpod/riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/test_database.dart';
import '../../support/test_resources.dart';

void main() {
  group('core.storage.user-root', () {
    late TestResources resources;
    late Directory root;
    late bool previousMultipleDatabaseWarningSetting;

    setUp(() async {
      resources = TestResources();
      configureSqliteForTests();
      previousMultipleDatabaseWarningSetting =
          driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      SharedPreferences.setMockInitialValues({});
      root = await resources.temporaryDirectory('omao_user_storage_');
    });

    tearDown(() async {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases =
          previousMultipleDatabaseWarningSetting;
      await resources.dispose();
    });

    test('user-root.switches', () async {
      final dependencies = _backgroundFileDependencies(root);
      Future<UserStorageService> factory(String userId) {
        return UserStorageService.createForTesting(
          userId,
          dependencies: dependencies,
        );
      }

      final container = resources.providerContainer(
        overrides: [userStorageFactoryProvider.overrideWith((ref) => factory)],
      );
      addTearDown(container.dispose);
      final notifier = container.read(userStorageNotifierProvider.notifier);

      await notifier.switchUser('first');
      final first = container.read(userStorageNotifierProvider).requireValue;
      await notifier.switchUser('second');
      final second = container.read(userStorageNotifierProvider).requireValue;

      expect(first.userRoot, p.join(root.path, 'users', 'first'));
      expect(second.userRoot, p.join(root.path, 'users', 'second'));
      expect(first.databasePath, isNot(second.databasePath));
      expect(await File(first.databasePath).exists(), isTrue);
      expect(await File(second.databasePath).exists(), isTrue);
      expect(await Directory(first.importDirectory).exists(), isTrue);
      expect(await Directory(second.importDirectory).exists(), isTrue);

      await notifier.clear();
    });

    test('user-root.open-failure-is-exposed', () async {
      final failure = StateError('database unavailable');
      final container = resources.providerContainer(
        overrides: [
          userStorageFactoryProvider.overrideWith(
            (ref) => (_) => Future<UserStorageService>.error(failure),
          ),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(userStorageNotifierProvider.notifier);

      await expectLater(
        notifier.switchUser('failed-user'),
        throwsA(same(failure)),
      );

      final state = container.read(userStorageNotifierProvider);
      expect(state.hasError, isTrue);
      expect(state.error, same(failure));
    });

    test('user.isolates-records', () async {
      final dependencies = _backgroundFileDependencies(root);
      final first = await UserStorageService.createForTesting(
        'first',
        dependencies: dependencies,
      );
      final second = await UserStorageService.createForTesting(
        'second',
        dependencies: dependencies,
      );

      await first.db
          .into(first.db.userPreferences)
          .insert(UserPreferencesCompanion.insert(key: 'theme', value: 'dark'));
      await second.db
          .into(second.db.userPreferences)
          .insert(
            UserPreferencesCompanion.insert(key: 'theme', value: 'light'),
          );
      await first.dispose();
      await second.dispose();

      final reopenedFirst = await UserStorageService.createForTesting(
        'first',
        dependencies: dependencies,
      );
      final reopenedSecond = await UserStorageService.createForTesting(
        'second',
        dependencies: dependencies,
      );
      addTearDown(reopenedFirst.dispose);
      addTearDown(reopenedSecond.dispose);

      expect(
        await reopenedFirst.db.select(reopenedFirst.db.userPreferences).get(),
        [isA<UserPreference>().having((entry) => entry.value, 'value', 'dark')],
      );
      expect(
        await reopenedSecond.db.select(reopenedSecond.db.userPreferences).get(),
        [
          isA<UserPreference>().having(
            (entry) => entry.value,
            'value',
            'light',
          ),
        ],
      );
    });

    test('reopens-persisted-file-database', () async {
      final dependencies = UserStorageDependencies(
        getDocumentsDirectory: () async => root,
        openDatabase: (file) => AppDatabase(NativeDatabase(file)),
      );
      final first = await UserStorageService.createForTesting(
        'persisted',
        dependencies: dependencies,
      );
      await first.db
          .into(first.db.userPreferences)
          .insert(UserPreferencesCompanion.insert(key: 'volume', value: '66'));
      await first.dispose();

      final reopened = await UserStorageService.createForTesting(
        'persisted',
        dependencies: dependencies,
      );
      addTearDown(reopened.dispose);

      final stored =
          await reopened.db.select(reopened.db.userPreferences).get();
      expect(stored.single.value, '66');
      expect(await File(reopened.databasePath).exists(), isTrue);
    });

    test('writes-use-a-stable-redacted-account-hash-for-diagnostics', () async {
      const userId = 'sensitive-user-id';
      final storage = await UserStorageService.createForTesting(
        userId,
        dependencies: _memoryDependencies(root),
      );
      addTearDown(storage.dispose);

      expect(storage.writeCoordinator.accountHash, isNot(userId));
      expect(
        storage.writeCoordinator.accountHash,
        sha256.convert(utf8.encode(userId)).toString().substring(0, 16),
      );
    });

    test('same-user-second-open-is-rejected-until-first-is-disposed', () async {
      final dependencies = _memoryDependencies(root);
      final first = await UserStorageService.createForTesting(
        'single-instance',
        dependencies: dependencies,
      );

      await expectLater(
        UserStorageService.createForTesting(
          'single-instance',
          dependencies: dependencies,
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('已被当前 Dart isolate 打开'),
          ),
        ),
      );

      await first.dispose();

      final reopened = await UserStorageService.createForTesting(
        'single-instance',
        dependencies: dependencies,
      );
      addTearDown(reopened.dispose);
      expect(reopened.databasePath, first.databasePath);
    });

    test(
      'switch-rejects-old-account-queued-writes-before-opening-new-user',
      () async {
        final dependencies = _memoryDependencies(root);
        Future<UserStorageService> factory(String userId) {
          return UserStorageService.createForTesting(
            userId,
            dependencies: dependencies,
          );
        }

        final container = resources.providerContainer(
          overrides: [
            userStorageFactoryProvider.overrideWith((ref) => factory),
          ],
        );
        addTearDown(container.dispose);
        final notifier = container.read(userStorageNotifierProvider.notifier);
        await notifier.switchUser('first');
        final first = container.read(userStorageNotifierProvider).requireValue;
        final firstStarted = Completer<void>();
        final releaseFirst = Completer<void>();
        var oldQueuedWriteRan = false;

        final running = first.runDatabaseWrite('first.running', () async {
          firstStarted.complete();
          await releaseFirst.future;
        });
        await firstStarted.future;
        final queued = first.runDatabaseWrite('first.queued', () async {
          oldQueuedWriteRan = true;
        });
        final queuedExpectation = expectLater(
          queued,
          throwsA(isA<UserDatabaseWriteLeaseExpiredException>()),
        );

        final switching = notifier.switchUser('second');
        releaseFirst.complete();

        await running;
        await queuedExpectation;
        await switching;
        expect(oldQueuedWriteRan, isFalse);
        expect(
          container.read(userStorageNotifierProvider).requireValue.userId,
          'second',
        );

        await notifier.clear();
      },
    );

    test(
      'logout-clear-session-scope-rejects-old-account-queued-writes-before-closing-storage',
      () async {
        final dependencies = _memoryDependencies(root);
        Future<UserStorageService> factory(String userId) {
          return UserStorageService.createForTesting(
            userId,
            dependencies: dependencies,
          );
        }

        final container = resources.providerContainer(
          overrides: [
            userStorageFactoryProvider.overrideWith((ref) => factory),
          ],
        );
        addTearDown(container.dispose);
        final notifier = container.read(userStorageNotifierProvider.notifier);
        await notifier.switchUser('first');
        final storage =
            container.read(userStorageNotifierProvider).requireValue;
        final target = notifier.captureClearTarget(
          SessionResourceContext(
            userId: 'first',
            generation: 1,
            storageEpoch: container.read(userStorageEpochProvider),
          ),
        );
        expect(target, isNotNull);
        final firstStarted = Completer<void>();
        final releaseFirst = Completer<void>();
        var oldQueuedWriteRan = false;

        final running = storage.runDatabaseWrite('first.running', () async {
          firstStarted.complete();
          await releaseFirst.future;
        });
        await firstStarted.future;
        final queued = storage.runDatabaseWrite('first.queued', () async {
          oldQueuedWriteRan = true;
        });
        final queuedExpectation = expectLater(
          queued,
          throwsA(isA<UserDatabaseWriteLeaseExpiredException>()),
        );

        final clearing = notifier.clearSessionScope(target!);
        releaseFirst.complete();

        await running;
        await queuedExpectation;
        expect(await clearing, UserStorageClearResult.cleared);
        expect(oldQueuedWriteRan, isFalse);
        expect(container.read(userStorageNotifierProvider).isLoading, isTrue);
      },
    );

    test('opening-storage-keeps-same-named-custom-waveform', () async {
      final databaseFile = File(
        p.join(root.path, 'users', 'repair-user', 'omao.db'),
      );
      await databaseFile.parent.create(recursive: true);
      final seeded = AppDatabase(NativeDatabase(databaseFile));
      final obsoleteId = await seeded.controllerDao.insertWaveform(
        WaveformsCompanion.insert(
          waveformKey: 'custom:repair-failure-fixture',
          name: '丝绒摩挲',
          channel: 'swing',
          kind: const Value('custom'),
          isBuiltIn: const Value(false),
        ),
      );
      await seeded.controllerDao.insertKeyframes([
        WaveformKeyframesCompanion.insert(
          waveformId: obsoleteId,
          timeMs: 0,
          value: 50,
        ),
      ]);
      await seeded.close();

      final storage = await UserStorageService.createForTesting(
        'repair-user',
        dependencies: UserStorageDependencies(
          getDocumentsDirectory: () async => root,
          openDatabase: (file) => AppDatabase(NativeDatabase(file)),
        ),
      );
      addTearDown(storage.dispose);

      expect(
        await storage.db.controllerDao.getWaveformById(obsoleteId),
        isNotNull,
      );
      await storage.db
          .into(storage.db.userPreferences)
          .insert(UserPreferencesCompanion.insert(key: 'theme', value: 'dark'));
      expect(
        (await storage.db.select(storage.db.userPreferences).get())
            .single
            .value,
        'dark',
      );
    });

    test('user-purge.deletes-root', () async {
      final dependencies = _backgroundFileDependencies(root);
      Future<UserStorageService> factory(String userId) {
        return UserStorageService.createForTesting(
          userId,
          dependencies: dependencies,
        );
      }

      final container = resources.providerContainer(
        overrides: [userStorageFactoryProvider.overrideWith((ref) => factory)],
      );
      addTearDown(container.dispose);
      final notifier = container.read(userStorageNotifierProvider.notifier);

      await notifier.switchUser('first');
      final firstRoot = p.join(root.path, 'users', 'first');
      await File(
        p.join(firstRoot, 'imports', 'kept.mp3'),
      ).writeAsBytes([1, 2, 3], flush: true);
      final first = container.read(userStorageNotifierProvider).requireValue;
      await first.db
          .into(first.db.userPreferences)
          .insert(UserPreferencesCompanion.insert(key: 'theme', value: 'dark'));

      await notifier.switchUser('second');
      final secondRoot = p.join(root.path, 'users', 'second');
      final second = container.read(userStorageNotifierProvider).requireValue;
      await second.db
          .into(second.db.userPreferences)
          .insert(
            UserPreferencesCompanion.insert(key: 'theme', value: 'light'),
          );
      await File(
        p.join(secondRoot, 'imports', 'removed.mp3'),
      ).writeAsBytes([4, 5, 6], flush: true);
      expect(
        container.read(userStorageNotifierProvider).requireValue.userId,
        'second',
      );

      await notifier.clear(deleteCurrentUserData: true);

      expect(await Directory(secondRoot).exists(), isFalse);
      expect(
        await File(p.join(firstRoot, 'imports', 'kept.mp3')).exists(),
        isTrue,
      );

      final reopenedFirst = await UserStorageService.createForTesting(
        'first',
        dependencies: dependencies,
      );
      addTearDown(reopenedFirst.dispose);
      expect(
        await reopenedFirst.db.select(reopenedFirst.db.userPreferences).get(),
        [isA<UserPreference>().having((entry) => entry.value, 'value', 'dark')],
      );
    });

    test('stale-clear-target-cannot-clear-a-new-users-storage', () async {
      final dependencies = _memoryDependencies(root);
      Future<UserStorageService> factory(String userId) {
        return UserStorageService.createForTesting(
          userId,
          dependencies: dependencies,
        );
      }

      final container = resources.providerContainer(
        overrides: [userStorageFactoryProvider.overrideWith((ref) => factory)],
      );
      addTearDown(container.dispose);
      final notifier = container.read(userStorageNotifierProvider.notifier);

      await notifier.switchUser('first');
      final staleTarget = notifier.captureClearTarget(
        SessionResourceContext(
          userId: 'first',
          generation: 1,
          storageEpoch: container.read(userStorageEpochProvider),
        ),
      );
      await notifier.switchUser('second');
      final secondRoot = p.join(root.path, 'users', 'second');

      final result = await notifier.clearSessionScope(
        staleTarget!,
        deleteCurrentUserData: true,
      );

      expect(result, UserStorageClearResult.scopeMismatch);
      expect(await Directory(secondRoot).exists(), isTrue);
      expect(
        container.read(userStorageNotifierProvider).requireValue.userId,
        'second',
      );
    });

    test('strict-scope-clear-refuses-an-absent-or-stale-target', () async {
      final dependencies = _memoryDependencies(root);
      Future<UserStorageService> factory(String userId) {
        return UserStorageService.createForTesting(
          userId,
          dependencies: dependencies,
        );
      }

      final container = resources.providerContainer(
        overrides: [userStorageFactoryProvider.overrideWith((ref) => factory)],
      );
      addTearDown(container.dispose);
      final notifier = container.read(userStorageNotifierProvider.notifier);
      await notifier.switchUser('first');
      final target = notifier.captureClearTarget(
        SessionResourceContext(
          userId: 'first',
          generation: 1,
          storageEpoch: container.read(userStorageEpochProvider),
        ),
      );

      container.read(userStorageEpochProvider.notifier).state += 1;
      final result = await notifier.clearSessionScope(target!);

      expect(result, UserStorageClearResult.scopeMismatch);
      expect(
        container.read(userStorageNotifierProvider).requireValue.userId,
        'first',
      );
    });
  });
}

UserStorageDependencies _memoryDependencies(Directory root) {
  return UserStorageDependencies(
    getDocumentsDirectory: () async => root,
    openDatabase: (_) => AppDatabase(NativeDatabase.memory()),
  );
}

UserStorageDependencies _backgroundFileDependencies(Directory root) {
  return UserStorageDependencies(
    getDocumentsDirectory: () async => root,
    openDatabase:
        (file) => AppDatabase(
          NativeDatabase.createInBackground(
            file,
            // Drift starts a separate isolate, which does not inherit the test
            // process's sqlite loader override.
            isolateSetup: configureSqliteForTests,
            setup: (db) {
              db.execute('PRAGMA journal_mode=WAL');
              db.execute('PRAGMA busy_timeout=5000');
            },
          ),
        ),
  );
}
