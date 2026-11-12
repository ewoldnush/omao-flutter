import 'dart:io';

import 'package:drift/native.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/core/storage/user_database_write_coordinator.dart';
import 'package:omao_app/core/storage/user_storage_service.dart';
import 'package:omao_app/features/controller/data/scoped_official_catalog_identity_store.dart';
import 'package:omao_app/features/controller/domain/services/scoped_official_catalog_source.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  ScopedOfficialCatalogSnapshot snapshot(
    ConfigurationScope scope,
    String hash,
    int revision,
  ) => ScopedOfficialCatalogSnapshot(
    scope: scope,
    revision: revision,
    contentHash: hash * 64,
    waveforms: [],
    defaultKeys: {},
  );

  test('controller.catalog.identity.isolates-scopes', () async {
    final database = TestDatabase();
    addTearDown(database.close);
    final store = ScopedOfficialCatalogIdentityStore(
      database.controllerDaoFor(),
    );
    Future<void> apply() async {}
    await store.applyAndSave(
      snapshot: snapshot(ConfigurationScope.omaoOne, 'a', 1),
      source: 'bundled',
      applyCatalog: apply,
    );
    await store.applyAndSave(
      snapshot: snapshot(ConfigurationScope.omaoMio, 'b', 2),
      source: 'bundled',
      applyCatalog: apply,
    );
    await store.applyAndSave(
      snapshot: snapshot(ConfigurationScope.omaoMio, 'c', 3),
      source: 'bundled',
      applyCatalog: apply,
    );
    final one = await store.read(ConfigurationScope.omaoOne);
    final mio = await store.read(ConfigurationScope.omaoMio);
    expect(one?.catalogHash, 'a' * 64);
    expect(one?.catalogRevision, 1);
    expect(mio?.catalogHash, 'c' * 64);
    expect(mio?.catalogRevision, 3);
    expect(mio?.hashScheme, 'scoped-v1');
    await expectLater(
      store.applyAndSave(
        snapshot: snapshot(ConfigurationScope.omaoMio, 'd', 4),
        source: 'bundled',
        applyCatalog: () async {
          await database.db.customStatement(
            "INSERT INTO user_preferences (key, value) VALUES ('rollback-probe', 'written')",
          );
          throw StateError('failed');
        },
      ),
      throwsStateError,
    );
    expect((await store.read(ConfigurationScope.omaoMio))?.catalogRevision, 3);
    final rows =
        await database.db
            .customSelect(
              "SELECT key FROM user_preferences WHERE key = 'rollback-probe'",
            )
            .get();
    expect(rows, isEmpty);
    await database.controllerDaoFor().upsertOfficialCatalogState(
      const OfficialCatalogStateCompanion(
        source: Value('bundled'),
        catalogRevision: Value(4),
        catalogHash: Value('legacy-hash'),
      ),
    );
    expect(
      (await store.read(ConfigurationScope.omaoOne))?.hashScheme,
      'legacy-v1',
    );
    expect(
      (await store.read(ConfigurationScope.omaoMio))?.catalogHash,
      'c' * 64,
    );
    await database.controllerDaoFor().runInTransaction(
      database.controllerDaoFor().clearWaveformConfigurationInTransaction,
    );
    expect(await store.read(ConfigurationScope.omaoOne), isNull);
    expect(
      (await store.read(ConfigurationScope.omaoMio))?.catalogHash,
      'c' * 64,
    );
  });

  test(
    'controller.catalog.identity.invalid-input.prevents-application',
    () async {
      final database = TestDatabase();
      addTearDown(database.close);
      final store = ScopedOfficialCatalogIdentityStore(
        database.controllerDaoFor(),
      );
      var applied = false;
      expect(
        () => store.applyAndSave(
          snapshot: snapshot(ConfigurationScope.omaoMio, 'x', 1),
          source: 'bundled',
          applyCatalog: () async {
            applied = true;
          },
        ),
        throwsArgumentError,
      );
      expect(
        () => store.applyAndSave(
          snapshot: snapshot(ConfigurationScope.omaoMio, 'a', 0),
          source: 'bundled',
          applyCatalog: () async {
            applied = true;
          },
        ),
        throwsArgumentError,
      );
      expect(
        () => store.applyAndSave(
          snapshot: snapshot(ConfigurationScope.omaoMio, 'a', 1),
          source: '  ',
          applyCatalog: () async {
            applied = true;
          },
        ),
        throwsArgumentError,
      );
      expect(applied, isFalse);
      expect(await store.read(ConfigurationScope.omaoMio), isNull);
    },
  );

  test('controller.catalog.identity.expired-lease-rejects-write', () async {
    final database = TestDatabase();
    addTearDown(database.close);
    final coordinator = UserDatabaseWriteCoordinator();
    await coordinator.invalidateAndWaitForIdle();
    final store = ScopedOfficialCatalogIdentityStore(
      database.controllerDaoFor(),
      writeCoordinator: coordinator,
    );
    var applied = false;
    await expectLater(
      store.applyAndSave(
        snapshot: snapshot(ConfigurationScope.omaoMio, 'a', 1),
        source: 'bundled',
        applyCatalog: () async {
          applied = true;
        },
      ),
      throwsA(isA<UserDatabaseWriteLeaseExpiredException>()),
    );
    expect(applied, isFalse);
    expect(await store.read(ConfigurationScope.omaoMio), isNull);
  });

  test(
    'controller.catalog.identity.failed-write.rolls-back-application',
    () async {
      final database = TestDatabase();
      addTearDown(database.close);
      final store = ScopedOfficialCatalogIdentityStore(
        database.controllerDaoFor(),
      );
      await store.applyAndSave(
        snapshot: snapshot(ConfigurationScope.omaoMio, 'a', 1),
        source: 'bundled',
        applyCatalog: () async {},
      );
      await database.db.customStatement('''
      CREATE TRIGGER reject_catalog_identity BEFORE UPDATE ON scoped_official_catalog_states
      BEGIN SELECT RAISE(ABORT, 'injected failure'); END
    ''');
      await expectLater(
        store.applyAndSave(
          snapshot: snapshot(ConfigurationScope.omaoMio, 'b', 2),
          source: 'bundled',
          applyCatalog:
              () async => database.db.customStatement(
                "INSERT INTO user_preferences (key, value) VALUES ('atomic-probe', 'written')",
              ),
        ),
        throwsA(isA<SqliteException>()),
      );
      expect(
        (await database.db
            .customSelect(
              "SELECT key FROM user_preferences WHERE key = 'atomic-probe'",
            )
            .get()),
        isEmpty,
      );
      expect(
        (await store.read(ConfigurationScope.omaoMio))?.catalogHash,
        'a' * 64,
      );
    },
  );

  test('controller.catalog.identity.reopen-isolates-user-and-scope', () async {
    configureSqliteForTests();
    final resources = TestResources();
    addTearDown(resources.dispose);
    final directory = await resources.temporaryDirectory('omao-catalog-users-');
    final dependencies = UserStorageDependencies(
      getDocumentsDirectory: () async => directory,
      openDatabase:
          (file) => AppDatabase(
            NativeDatabase.createInBackground(
              file,
              isolateSetup: configureSqliteForTests,
            ),
          ),
    );
    final first = await UserStorageService.createForTesting(
      'first',
      dependencies: dependencies,
    );
    addTearDown(first.dispose);
    final firstStore = ScopedOfficialCatalogIdentityStore(
      first.db.controllerDao,
      writeCoordinator: first.writeCoordinator,
    );
    await firstStore.applyAndSave(
      snapshot: snapshot(ConfigurationScope.omaoMio, 'a', 1),
      source: 'bundled',
      applyCatalog: () async {},
    );
    await first.dispose();
    final second = await UserStorageService.createForTesting(
      'second',
      dependencies: dependencies,
    );
    addTearDown(second.dispose);
    final secondStore = ScopedOfficialCatalogIdentityStore(
      second.db.controllerDao,
      writeCoordinator: second.writeCoordinator,
    );
    expect(await secondStore.read(ConfigurationScope.omaoMio), isNull);
    await secondStore.applyAndSave(
      snapshot: snapshot(ConfigurationScope.omaoOne, 'b', 2),
      source: 'bundled',
      applyCatalog: () async {},
    );
    await second.dispose();
    final reopenedFirst = await UserStorageService.createForTesting(
      'first',
      dependencies: dependencies,
    );
    addTearDown(reopenedFirst.dispose);
    final reopened = ScopedOfficialCatalogIdentityStore(
      reopenedFirst.db.controllerDao,
      writeCoordinator: reopenedFirst.writeCoordinator,
    );
    expect(
      (await reopened.read(ConfigurationScope.omaoMio))?.catalogHash,
      'a' * 64,
    );
    expect(await reopened.read(ConfigurationScope.omaoOne), isNull);
    await reopenedFirst.dispose();
  });

  test('controller.catalog.identity.migrates-legacy-one', () async {
    configureSqliteForTests();
    final resources = TestResources();
    addTearDown(resources.dispose);
    final directory = await resources.temporaryDirectory(
      'omao-catalog-identity-',
    );
    final file = File('${directory.path}/app.db');
    final initial = AppDatabase(NativeDatabase(file));
    await initial.customSelect('SELECT 1').get();
    await initial.customStatement(
      "INSERT INTO official_catalog_state (id, source, catalog_revision, catalog_hash) VALUES (1, 'bundled', 2, 'old-hash')",
    );
    await initial.close();
    final legacy = sqlite3.open(file.path);
    try {
      legacy.execute('DROP TABLE scoped_official_catalog_states');
    } finally {
      legacy.dispose();
    }
    final database = AppDatabase(NativeDatabase(file));
    var databaseClosed = false;
    addTearDown(() async {
      if (!databaseClosed) await database.close();
    });
    final store = ScopedOfficialCatalogIdentityStore(database.controllerDao);
    final one = await store.read(ConfigurationScope.omaoOne);
    expect(one?.catalogHash, 'old-hash');
    expect(one?.hashScheme, 'legacy-v1');
    expect(await store.read(ConfigurationScope.omaoMio), isNull);
    await store.applyAndSave(
      snapshot: snapshot(ConfigurationScope.omaoOne, 'a', 3),
      source: 'bundled',
      applyCatalog: () async {},
    );
    await database.close();
    databaseClosed = true;
    final reopened = AppDatabase(NativeDatabase(file));
    addTearDown(reopened.close);
    final current = await ScopedOfficialCatalogIdentityStore(
      reopened.controllerDao,
    ).read(ConfigurationScope.omaoOne);
    expect(current?.catalogHash, 'a' * 64);
    expect(current?.hashScheme, 'scoped-v1');
  });
}
