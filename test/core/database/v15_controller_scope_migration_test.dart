import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../support/test_database.dart';
import '../../support/test_resources.dart';

void main() {
  test('device.storage.scope.isolates-schema-records', () async {
    configureSqliteForTests();
    final resources = TestResources();
    addTearDown(resources.dispose);
    final database =
        resources.own(TestDatabase(), (database) => database.close()).db;

    await database.customStatement('''
      INSERT INTO waveforms (
        configuration_scope, waveform_key, name, channel, kind, is_built_in
      ) VALUES ('omao_one', 'custom:shared', 'ONE', 'vibration', 'custom', 0)
    ''');
    await database.customStatement('''
      INSERT INTO waveforms (
        configuration_scope, waveform_key, name, channel, kind, is_built_in
      ) VALUES ('omao_mio', 'custom:shared', 'MIO', 'vibration', 'custom', 0)
    ''');
    final waveforms =
        await database
            .customSelect(
              "SELECT id, configuration_scope FROM waveforms WHERE waveform_key = 'custom:shared' ORDER BY id",
            )
            .get();
    expect(waveforms, hasLength(2));
    await database.customStatement(
      "INSERT INTO favorite_slots (configuration_scope, channel, page, slot_index, waveform_id) VALUES ('omao_one', 'vibration', 0, 0, ?)",
      [waveforms.first.read<int>('id')],
    );
    await database.customStatement(
      "INSERT INTO favorite_slots (configuration_scope, channel, page, slot_index, waveform_id) VALUES ('omao_mio', 'vibration', 0, 0, ?)",
      [waveforms.last.read<int>('id')],
    );
    await database.customStatement(
      "INSERT INTO waveform_config_sync_states (configuration_scope, channel) VALUES ('omao_one', 'vibration')",
    );
    await database.customStatement(
      "INSERT INTO waveform_config_sync_states (configuration_scope, channel) VALUES ('omao_mio', 'vibration')",
    );
    await database.customStatement(
      "INSERT INTO official_catalog_state (id, configuration_scope, source) VALUES (1, 'omao_one', 'one')",
    );
    await database.customStatement(
      "INSERT INTO official_catalog_state (id, configuration_scope, source) VALUES (1, 'omao_mio', 'mio')",
    );

    expect(await database.select(database.favoriteSlots).get(), hasLength(2));
    expect(
      await database.select(database.waveformConfigSyncStates).get(),
      hasLength(2),
    );
    expect(
      await database.select(database.officialCatalogState).get(),
      hasLength(2),
    );
  });

  test('device.storage.scope.rejects-conflicts', () async {
    configureSqliteForTests();
    final resources = TestResources();
    addTearDown(resources.dispose);
    final database =
        resources.own(TestDatabase(), (database) => database.close()).db;

    await database.customStatement('''
      INSERT INTO waveforms (
        configuration_scope, waveform_key, name, channel, kind, is_built_in
      ) VALUES ('omao_one', 'custom:one', 'ONE', 'vibration', 'custom', 0)
    ''');
    await database.customStatement('''
      INSERT INTO waveforms (
        configuration_scope, waveform_key, name, channel, kind, is_built_in
      ) VALUES ('omao_mio', 'custom:mio', 'MIO', 'vibration', 'custom', 0)
    ''');
    final waveforms =
        await database
            .customSelect('SELECT id, configuration_scope FROM waveforms')
            .get();
    final oneId = waveforms
        .singleWhere(
          (row) => row.read<String>('configuration_scope') == 'omao_one',
        )
        .read<int>('id');

    await database.customStatement(
      "INSERT INTO favorite_slots (configuration_scope, channel, page, slot_index, waveform_id) VALUES ('omao_one', 'vibration', 0, 0, ?)",
      [oneId],
    );
    await database.customStatement(
      "INSERT INTO waveform_config_sync_states (configuration_scope, channel) VALUES ('omao_one', 'vibration')",
    );
    await database.customStatement(
      "INSERT INTO official_catalog_state (id, configuration_scope) VALUES (1, 'omao_one')",
    );

    await expectLater(
      database.customStatement('''
        INSERT INTO waveforms (
          configuration_scope, waveform_key, name, channel, kind, is_built_in
        ) VALUES ('omao_one', 'custom:one', 'Duplicate', 'vibration', 'custom', 0)
      '''),
      throwsA(isA<Exception>()),
    );
    await expectLater(
      database.customStatement(
        "INSERT INTO favorite_slots (configuration_scope, channel, page, slot_index, waveform_id) VALUES ('omao_one', 'vibration', 0, 0, $oneId)",
      ),
      throwsA(isA<Exception>()),
    );
    await expectLater(
      database.customStatement(
        "INSERT INTO favorite_slots (configuration_scope, channel, page, slot_index, waveform_id) VALUES ('omao_mio', 'vibration', 0, 0, $oneId)",
      ),
      throwsA(isA<Exception>()),
    );
    await expectLater(
      database.customStatement(
        "INSERT INTO waveform_config_sync_states (configuration_scope, channel) VALUES ('omao_one', 'vibration')",
      ),
      throwsA(isA<Exception>()),
    );
    await expectLater(
      database.customStatement(
        "INSERT INTO official_catalog_state (id, configuration_scope) VALUES (1, 'omao_one')",
      ),
      throwsA(isA<Exception>()),
    );
  });

  test('device.storage.scope.migration.rebuilds-composite-constraints', () async {
    configureSqliteForTests();
    final resources = TestResources();
    addTearDown(resources.dispose);
    final directory = await resources.temporaryDirectory('omao-v14-scope-');
    final file = File('${directory.path}/app.db');
    final legacy = sqlite3.open(file.path);
    try {
      legacy.execute('PRAGMA foreign_keys = OFF');
      legacy.execute('PRAGMA user_version = 14');
      legacy.execute('''
        CREATE TABLE waveforms (
          id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
          waveform_key TEXT NOT NULL UNIQUE,
          name TEXT NOT NULL,
          channel TEXT NOT NULL,
          duration_ms INTEGER NOT NULL DEFAULT 8000,
          signal_interval_ms INTEGER NOT NULL DEFAULT 200,
          signal_delay_ms INTEGER NOT NULL DEFAULT 0,
          kind TEXT NOT NULL DEFAULT 'official',
          official_key TEXT NULL,
          content_revision INTEGER NULL,
          is_built_in INTEGER NOT NULL DEFAULT 1,
          created_at INTEGER NOT NULL DEFAULT 1,
          updated_at INTEGER NOT NULL DEFAULT 1
        )
      ''');
      legacy.execute('''
        CREATE TABLE waveform_keyframes (
          id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
          waveform_id INTEGER NOT NULL,
          time_ms INTEGER NOT NULL,
          value INTEGER NOT NULL
        )
      ''');
      legacy.execute('''
        CREATE TABLE favorite_slots (
          id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
          channel TEXT NOT NULL,
          page INTEGER NOT NULL,
          slot_index INTEGER NOT NULL,
          waveform_id INTEGER NOT NULL,
          UNIQUE(channel, page, slot_index),
          UNIQUE(waveform_id)
        )
      ''');
      legacy.execute('''
        CREATE TABLE waveform_config_sync_states (
          channel TEXT NOT NULL PRIMARY KEY,
          last_seen_remote_hash TEXT NULL,
          last_successful_check_at INTEGER NULL,
          pending_remote_hash TEXT NULL,
          pending_remote_snapshot TEXT NULL,
          pending_remote_fetched_at INTEGER NULL,
          pending_needs_reconciliation INTEGER NOT NULL DEFAULT 0,
          last_sync_error TEXT NULL,
          local_revision INTEGER NOT NULL DEFAULT 0,
          pending_local_upload_snapshot TEXT NULL,
          pending_local_upload_hash TEXT NULL,
          pending_local_upload_revision INTEGER NULL
        )
      ''');
      legacy.execute('''
        CREATE TABLE official_catalog_state (
          id INTEGER NOT NULL PRIMARY KEY CHECK (id = 1),
          source TEXT NULL,
          catalog_revision INTEGER NULL,
          catalog_hash TEXT NULL,
          last_successful_refresh_at INTEGER NULL,
          last_error TEXT NULL
        )
      ''');
      legacy.execute('''
        INSERT INTO waveforms (
          id, waveform_key, name, channel, kind, official_key,
          content_revision, is_built_in
        ) VALUES (10, 'custom:legacy', 'Legacy', 'swing',
          'custom', NULL, NULL, 0)
      ''');
      legacy.execute(
        'INSERT INTO waveform_keyframes (waveform_id, time_ms, value) VALUES (10, 0, 50)',
      );
      legacy.execute(
        "INSERT INTO favorite_slots (channel, page, slot_index, waveform_id) VALUES ('swing', 0, 0, 10)",
      );
      legacy.execute(
        "INSERT INTO waveform_config_sync_states (channel, pending_local_upload_snapshot, pending_local_upload_hash) VALUES ('swing', 'pending', 'hash')",
      );
      legacy.execute("""
        INSERT INTO official_catalog_state (
          id, source, catalog_revision, catalog_hash,
          last_successful_refresh_at, last_error
        ) VALUES (1, 'remote', 7, 'catalog-hash', 123, 'last-error')
      """);
    } finally {
      legacy.dispose();
    }

    final database = AppDatabase(NativeDatabase(file));
    addTearDown(database.close);
    await database.customSelect('SELECT 1').get();

    expect(
      (await database.select(database.waveforms).get()).every(
        (row) => row.configurationScope == 'omao_one',
      ),
      isTrue,
    );
    expect(
      (await database.select(database.favoriteSlots).get())
          .single
          .configurationScope,
      'omao_one',
    );
    expect(
      (await database.select(database.waveformConfigSyncStates).get())
          .single
          .configurationScope,
      'omao_one',
    );
    expect(
      (await database.select(database.waveformKeyframes).get()).single,
      isA<WaveformKeyframe>()
          .having((keyframe) => keyframe.waveformId, 'waveformId', 10)
          .having((keyframe) => keyframe.timeMs, 'timeMs', 0)
          .having((keyframe) => keyframe.value, 'value', 50),
    );
    final catalog =
        (await database.select(database.officialCatalogState).get()).single;
    expect(catalog.configurationScope, 'omao_one');
    expect(catalog.source, 'remote');
    expect(catalog.catalogRevision, 7);
    expect(catalog.catalogHash, 'catalog-hash');
    expect(
      catalog.lastSuccessfulRefreshAt,
      DateTime.fromMillisecondsSinceEpoch(123000),
    );
    expect(catalog.lastError, 'last-error');
    final syncColumns =
        await database
            .customSelect('PRAGMA table_info(waveform_config_sync_states)')
            .get();
    expect(
      syncColumns
          .singleWhere(
            (column) => column.read<String>('name') == 'configuration_scope',
          )
          .read<int>('pk'),
      1,
    );
    expect(
      syncColumns
          .singleWhere((column) => column.read<String>('name') == 'channel')
          .read<int>('pk'),
      2,
    );
    final catalogColumns =
        await database
            .customSelect('PRAGMA table_info(official_catalog_state)')
            .get();
    expect(
      catalogColumns
          .singleWhere(
            (column) => column.read<String>('name') == 'configuration_scope',
          )
          .read<int>('pk'),
      1,
    );
    expect(
      await database.customSelect('PRAGMA foreign_key_check').get(),
      isEmpty,
    );
  });

  test('device.storage.scope.prerelease-schema-repair.is-idempotent', () async {
    configureSqliteForTests();
    final resources = TestResources();
    addTearDown(resources.dispose);
    final directory = await resources.temporaryDirectory('omao-v15-scope-');
    final file = File('${directory.path}/app.db');
    final initial = AppDatabase(NativeDatabase(file));
    await initial.customSelect('SELECT 1').get();
    await initial.customStatement(
      "INSERT INTO waveforms (id, waveform_key, name, channel, kind, is_built_in) VALUES (10, 'custom:test', 'Saved', 'swing', 'custom', 0)",
    );
    await initial.customStatement(
      "INSERT INTO favorite_slots (channel, page, slot_index, waveform_id) VALUES ('swing', 0, 0, 10)",
    );
    await initial.customStatement(
      "INSERT INTO waveform_config_sync_states (channel, pending_local_upload_snapshot, pending_local_upload_hash) VALUES ('swing', 'pending', 'hash')",
    );
    await initial.customStatement(
      "INSERT INTO official_catalog_state (id, source) VALUES (1, 'bundled')",
    );
    await initial.close();
    final legacy = sqlite3.open(file.path);
    try {
      legacy.execute('PRAGMA foreign_keys = OFF');
      for (final table in [
        'favorite_slots',
        'waveform_keyframes',
        'waveforms',
        'waveform_config_sync_states',
        'official_catalog_state',
      ]) {
        legacy.execute('DROP TABLE $table');
      }
      legacy.execute('''
        CREATE TABLE waveforms (
          id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
          waveform_key TEXT NOT NULL UNIQUE,
          name TEXT NOT NULL,
          channel TEXT NOT NULL,
          duration_ms INTEGER NOT NULL DEFAULT 8000,
          signal_interval_ms INTEGER NOT NULL DEFAULT 200,
          signal_delay_ms INTEGER NOT NULL DEFAULT 0,
          kind TEXT NOT NULL DEFAULT 'official',
          official_key TEXT NULL,
          content_revision INTEGER NULL,
          is_built_in INTEGER NOT NULL DEFAULT 1,
          created_at INTEGER NOT NULL DEFAULT 1,
          updated_at INTEGER NOT NULL DEFAULT 1
        )
      ''');
      legacy.execute('''
        CREATE TABLE favorite_slots (
          id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
          channel TEXT NOT NULL,
          page INTEGER NOT NULL,
          slot_index INTEGER NOT NULL,
          waveform_id INTEGER NOT NULL,
          UNIQUE(channel, page, slot_index),
          UNIQUE(waveform_id)
        )
      ''');
      legacy.execute('''
        CREATE TABLE waveform_config_sync_states (
          channel TEXT NOT NULL PRIMARY KEY,
          last_seen_remote_hash TEXT NULL,
          last_successful_check_at INTEGER NULL,
          pending_remote_hash TEXT NULL,
          pending_local_upload_snapshot TEXT NULL,
          pending_local_upload_hash TEXT NULL,
          pending_remote_fetched_at INTEGER NULL,
          pending_needs_reconciliation INTEGER NOT NULL DEFAULT 0,
          last_sync_error TEXT NULL,
          local_revision INTEGER NOT NULL DEFAULT 0,
          pending_local_upload_revision INTEGER NULL
        )
      ''');
      legacy.execute('''
        CREATE TABLE official_catalog_state (
          id INTEGER NOT NULL PRIMARY KEY CHECK (id = 1),
          source TEXT NULL,
          catalog_revision INTEGER NULL,
          catalog_hash TEXT NULL,
          last_successful_refresh_at INTEGER NULL,
          last_error TEXT NULL
        )
      ''');
      legacy.execute(
        "INSERT INTO waveforms (id, waveform_key, name, channel, kind, is_built_in) VALUES (10, 'custom:test', 'Saved', 'swing', 'custom', 0)",
      );
      legacy.execute(
        "INSERT INTO favorite_slots (channel, page, slot_index, waveform_id) VALUES ('swing', 0, 0, 10)",
      );
      legacy.execute(
        "INSERT INTO waveform_config_sync_states (channel, pending_local_upload_snapshot, pending_local_upload_hash) VALUES ('swing', 'pending', 'hash')",
      );
      legacy.execute(
        "INSERT INTO official_catalog_state (id, source) VALUES (1, 'bundled')",
      );
      legacy.execute('PRAGMA user_version = 15');
    } finally {
      legacy.dispose();
    }
    final database = AppDatabase(NativeDatabase(file));
    addTearDown(database.close);
    final waveform = (await database.select(database.waveforms).get()).single;
    final slot = (await database.select(database.favoriteSlots).get()).single;
    final sync =
        (await database.select(database.waveformConfigSyncStates).get()).single;
    final catalog =
        (await database.select(database.officialCatalogState).get()).single;
    expect(waveform.configurationScope, 'omao_one');
    expect(waveform.waveformKey, 'custom:test');
    expect(slot.configurationScope, 'omao_one');
    expect(slot.waveformId, waveform.id);
    expect(sync.configurationScope, 'omao_one');
    expect(sync.pendingLocalUploadSnapshot, 'pending');
    expect(sync.pendingLocalUploadHash, 'hash');
    expect(catalog.configurationScope, 'omao_one');
    expect(catalog.source, 'bundled');

    // Opening the repaired v15 file again must not duplicate rows or alter
    // the ownership assigned by the first repair.
    final reopened = AppDatabase(NativeDatabase(file));
    try {
      expect(await reopened.select(reopened.waveforms).get(), hasLength(1));
      expect(await reopened.select(reopened.favoriteSlots).get(), hasLength(1));
      expect(
        await reopened.select(reopened.waveformConfigSyncStates).get(),
        hasLength(1),
      );
      expect(
        (await reopened.select(reopened.waveforms).get())
            .single
            .configurationScope,
        'omao_one',
      );
    } finally {
      await reopened.close();
    }
  });
}
