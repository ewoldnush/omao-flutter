import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/storage/user_storage_service.dart';
import 'package:path/path.dart' as p;
import 'package:riverpod/riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/test_database.dart';

void main() {
  group('core.storage.user-root', () {
    late Directory root;
    late bool previousMultipleDatabaseWarningSetting;

    setUp(() async {
      configureSqliteForTests();
      previousMultipleDatabaseWarningSetting =
          driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      SharedPreferences.setMockInitialValues({});
      root = await Directory.systemTemp.createTemp('omao_user_storage_');
    });

    tearDown(() async {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases =
          previousMultipleDatabaseWarningSetting;
      if (await root.exists()) await root.delete(recursive: true);
    });

    test('switches-and-isolates-records', () async {
      final dependencies = _memoryDependencies(root);
      final first = await UserStorageService.create(
        'first',
        dependencies: dependencies,
      );
      final second = await UserStorageService.create(
        'second',
        dependencies: dependencies,
      );
      addTearDown(first.dispose);
      addTearDown(second.dispose);

      await first.db
          .into(first.db.userPreferences)
          .insert(UserPreferencesCompanion.insert(key: 'theme', value: 'dark'));

      expect(first.userRoot, p.join(root.path, 'users', 'first'));
      expect(second.userRoot, p.join(root.path, 'users', 'second'));
      expect(first.databasePath, isNot(second.databasePath));
      expect(await Directory(first.importDirectory).exists(), isTrue);
      expect(await Directory(second.importDirectory).exists(), isTrue);
      expect(
        await first.db.select(first.db.userPreferences).get(),
        hasLength(1),
      );
      expect(await second.db.select(second.db.userPreferences).get(), isEmpty);
    });

    test('reopens-persisted-file-database', () async {
      final dependencies = UserStorageDependencies(
        getDocumentsDirectory: () async => root,
        openDatabase: (file) => AppDatabase(NativeDatabase(file)),
      );
      final first = await UserStorageService.create(
        'persisted',
        dependencies: dependencies,
      );
      await first.db
          .into(first.db.userPreferences)
          .insert(UserPreferencesCompanion.insert(key: 'volume', value: '66'));
      await first.dispose();

      final reopened = await UserStorageService.create(
        'persisted',
        dependencies: dependencies,
      );
      addTearDown(reopened.dispose);

      final stored =
          await reopened.db.select(reopened.db.userPreferences).get();
      expect(stored.single.value, '66');
      expect(await File(reopened.databasePath).exists(), isTrue);
    });

    test('notifier.switches-user-and-purge-deletes-current-root', () async {
      final dependencies = _memoryDependencies(root);
      Future<UserStorageService> factory(String userId) {
        return UserStorageService.create(userId, dependencies: dependencies);
      }

      final container = ProviderContainer(
        overrides: [userStorageFactoryProvider.overrideWith((ref) => factory)],
      );
      addTearDown(container.dispose);
      final notifier = container.read(userStorageNotifierProvider.notifier);

      await notifier.switchUser('first');
      final firstRoot = p.join(root.path, 'users', 'first');
      await File(
        p.join(firstRoot, 'imports', 'kept.mp3'),
      ).create(recursive: true);

      await notifier.switchUser('second');
      final secondRoot = p.join(root.path, 'users', 'second');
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
    });

    test('stale-clear-target-cannot-clear-a-new-users-storage', () async {
      final dependencies = _memoryDependencies(root);
      Future<UserStorageService> factory(String userId) {
        return UserStorageService.create(userId, dependencies: dependencies);
      }

      final container = ProviderContainer(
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
        return UserStorageService.create(userId, dependencies: dependencies);
      }

      final container = ProviderContainer(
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
