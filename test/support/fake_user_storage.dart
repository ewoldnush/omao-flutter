import 'dart:io';

import 'package:drift/native.dart';
import 'package:omao_app/core/database/app_database.dart';
import 'package:omao_app/core/storage/user_storage_service.dart';
import 'package:riverpod/riverpod.dart';

import 'test_database.dart';

/// Lightweight user storage for tests that do not need file-backed SQLite.
///
/// It still creates an isolated temporary user directory, while each database
/// is in memory. File-backed storage integration tests should use their own
/// `UserStorageDependencies` with `NativeDatabase.createInBackground`.
class FakeUserStorage {
  FakeUserStorage._(this.root);

  final Directory root;
  final List<UserStorageService> _services = [];

  static Future<FakeUserStorage> create({
    String prefix = 'omao_test_user_',
  }) async {
    return FakeUserStorage._(await Directory.systemTemp.createTemp(prefix));
  }

  Future<UserStorageService> open(String userId) async {
    final service = await UserStorageService.createForTesting(
      userId,
      dependencies: UserStorageDependencies(
        getDocumentsDirectory: () async => root,
        openDatabase: (_) {
          configureSqliteForTests();
          return AppDatabase(NativeDatabase.memory());
        },
      ),
    );
    _services.add(service);
    return service;
  }

  UserStorageFactory get factory => open;

  Override get providerOverride =>
      userStorageFactoryProvider.overrideWith((ref) => factory);

  Future<void> dispose() async {
    for (final service in _services.reversed) {
      await service.dispose();
    }
    _services.clear();
    if (await root.exists()) await root.delete(recursive: true);
  }
}
