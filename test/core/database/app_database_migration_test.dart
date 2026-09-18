import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart' hide WaveformKeyframe;
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../support/test_database.dart';
import '../../support/test_resources.dart';

void main() {
  group('core.database.migration.v8-to-v10', () {
    test('preserves-legacy-records', () async {
      final fixture = await _createV8Fixture();
      final repository = ControllerRepositoryImpl(
        fixture.database.controllerDao,
        fixture.database.userDao,
      );

      final legacy = await repository.getWaveformById(_legacyOfficialId);
      final custom = await repository.getWaveformById(_customWaveformId);

      expect(legacy, isNotNull);
      expect(legacy!.name, 'v8 官方预设');
      expect(legacy.channel, WaveformChannel.swing);
      expect(legacy.kind, WaveformKind.official);
      expect(legacy.officialKey, isNull);
      expect(legacy.contentRevision, isNull);
      expect(legacy.keyframes, const [
        WaveformKeyframe(timeMs: 0, value: 20),
        WaveformKeyframe(timeMs: 1000, value: 80),
      ]);
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        contains(
          isA<dynamic>()
              .having((slot) => slot.page, 'page', 1)
              .having((slot) => slot.index, 'index', 2)
              .having(
                (slot) => slot.waveformId,
                'waveformId',
                _legacyOfficialId,
              ),
        ),
      );
      expect(custom, isNotNull);
      expect(custom!.name, 'v8 用户自定义');
      expect(custom.isBuiltIn, isFalse);
      expect(custom.kind, WaveformKind.official);
      expect(custom.effectiveKind, WaveformKind.custom);
      expect(custom.keyframes.single.value, 45);
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
        contains(
          isA<dynamic>()
              .having((slot) => slot.page, 'page', 0)
              .having((slot) => slot.index, 'index', 1)
              .having(
                (slot) => slot.waveformId,
                'waveformId',
                _customWaveformId,
              ),
        ),
      );

      await fixture.closeDatabase();
      final reopened = fixture.openCurrentDatabase();
      final reopenedRepository = ControllerRepositoryImpl(
        reopened.controllerDao,
        reopened.userDao,
      );

      expect(
        (await reopenedRepository.getWaveformById(
          _legacyOfficialId,
        ))!.keyframes,
        legacy.keyframes,
      );
      expect(
        (await reopenedRepository.getWaveformById(_customWaveformId))!.name,
        'v8 用户自定义',
      );
      expect(await _schemaVersion(fixture.databaseFile), 10);
    });

    test('enforces-official-key-uniqueness', () async {
      final fixture = await _createV8Fixture();
      final database = fixture.database;

      await database.customStatement("""
        INSERT INTO waveforms (name, channel, official_key, created_at, updated_at)
        VALUES ('官方一', 'swing', 'official.swing.duplicate', 0, 0)
      """);
      await database.customStatement("""
        INSERT INTO waveforms (name, channel, created_at, updated_at)
        VALUES ('历史空 key 一', 'swing', 0, 0)
      """);
      await database.customStatement("""
        INSERT INTO waveforms (name, channel, created_at, updated_at)
        VALUES ('历史空 key 二', 'vibration', 0, 0)
      """);

      await expectLater(
        database.customStatement("""
          INSERT INTO waveforms (
            name, channel, official_key, created_at, updated_at
          ) VALUES ('官方二', 'swing', 'official.swing.duplicate', 0, 0)
        """),
        throwsA(isA<SqliteException>()),
      );

      final rows =
          await database.customSelect("""
        SELECT name, official_key
        FROM waveforms
        WHERE name IN ('历史空 key 一', '历史空 key 二')
        ORDER BY name
      """).get();
      expect(rows, hasLength(2));
      expect(
        rows.every((row) => row.readNullable<String>('official_key') == null),
        isTrue,
      );
    });

    test('cleans-known-invalid-waveforms', () async {
      final fixture = await _createV8Fixture();
      final database = fixture.database;
      final repository = ControllerRepositoryImpl(
        database.controllerDao,
        database.userDao,
      );

      final remaining =
          await database
              .customSelect('SELECT id FROM waveforms ORDER BY id')
              .get();
      expect(remaining.map((row) => row.read<int>('id')), [
        _legacyOfficialId,
        _correctSwingDeepSeaId,
        _customWaveformId,
        _unrelatedOfficialId,
      ]);
      expect(await _waveformIds(database, 'waveform_keyframes'), [
        _legacyOfficialId,
        _legacyOfficialId,
        _correctSwingDeepSeaId,
        _customWaveformId,
        _unrelatedOfficialId,
      ]);
      expect(await _waveformIds(database, 'favorite_slots'), [
        _legacyOfficialId,
        _correctSwingDeepSeaId,
        _customWaveformId,
        _unrelatedOfficialId,
      ]);
      expect(
        (await repository.getWaveformById(_correctSwingDeepSeaId))!.channel,
        WaveformChannel.swing,
      );
      expect(
        (await repository.getWaveformById(_customWaveformId))!.name,
        'v8 用户自定义',
      );
      expect(
        (await repository.getWaveformById(_unrelatedOfficialId))!.name,
        '保留官方波形',
      );
    });
  });

  group('core.database.migration.v9-to-v10', () {
    test('failure-rolls-back-and-recovers', () async {
      final fixture = await _createV9CleanupFailureFixture();
      final failedUpgrade = AppDatabase(NativeDatabase(fixture.databaseFile));
      try {
        await expectLater(
          failedUpgrade.customSelect('SELECT 1').get(),
          throwsA(isA<SqliteException>()),
        );
      } finally {
        await failedUpgrade.close();
      }

      final schemaVersionAfterFailure = await _schemaVersion(
        fixture.databaseFile,
      );
      final recordsWereUntouched = _v9RecordsAreUntouched(fixture.databaseFile);

      final legacy = sqlite3.open(fixture.databaseFile.path);
      try {
        legacy.execute('DROP TRIGGER abort_v10_cleanup');
      } finally {
        legacy.dispose();
      }

      final recovered = AppDatabase(NativeDatabase(fixture.databaseFile));
      addTearDown(recovered.close);
      await recovered.customSelect('SELECT 1').get();

      expect(await _schemaVersion(fixture.databaseFile), 10);
      _expectV10CleanupCompleted(fixture.databaseFile);
      expect(schemaVersionAfterFailure, 9);
      expect(
        recordsWereUntouched,
        isTrue,
        reason:
            'migration failure must roll back prior dependent-record deletes',
      );
    });
  });
}

const _legacyOfficialId = 1;
const _correctSwingDeepSeaId = 2;
const _customWaveformId = 3;
const _unrelatedOfficialId = 4;
const _obsoleteWaveformIds = [5, 6, 7];

class _V8Fixture {
  _V8Fixture(this.resources, this.databaseFile, this.database);

  final TestResources resources;
  final File databaseFile;
  AppDatabase database;

  Future<void> closeDatabase() => database.close();

  AppDatabase openCurrentDatabase() {
    database = resources.own(
      AppDatabase(NativeDatabase(databaseFile)),
      (database) => database.close(),
    );
    return database;
  }
}

Future<_V8Fixture> _createV8Fixture() async {
  configureSqliteForTests();
  final resources = TestResources();
  addTearDown(resources.dispose);
  final directory = await resources.temporaryDirectory('omao-v8-');
  final databaseFile = File('${directory.path}/app.db');
  _createV8SchemaAndRecords(databaseFile);
  final fixture = _V8Fixture(
    resources,
    databaseFile,
    resources.own(
      AppDatabase(NativeDatabase(databaseFile)),
      (database) => database.close(),
    ),
  );
  await fixture.database.customSelect('SELECT 1').get();
  return fixture;
}

Future<_V9FailureFixture> _createV9CleanupFailureFixture() async {
  configureSqliteForTests();
  final resources = TestResources();
  addTearDown(resources.dispose);
  final directory = await resources.temporaryDirectory('omao-v9-failure-');
  final databaseFile = File('${directory.path}/app.db');
  final legacy = sqlite3.open(databaseFile.path);
  try {
    legacy.execute('PRAGMA foreign_keys = ON');
    legacy.execute('PRAGMA user_version = 9');
    legacy.execute('''
      CREATE TABLE waveforms (
        id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        channel TEXT NOT NULL,
        duration_ms INTEGER NOT NULL DEFAULT 8000,
        signal_interval_ms INTEGER NOT NULL DEFAULT 200,
        signal_delay_ms INTEGER NOT NULL DEFAULT 0,
        kind TEXT NOT NULL DEFAULT 'official',
        official_key TEXT,
        content_revision INTEGER,
        is_built_in INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    legacy.execute('''
      CREATE TABLE waveform_keyframes (
        id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
        waveform_id INTEGER NOT NULL REFERENCES waveforms (id),
        time_ms INTEGER NOT NULL,
        value INTEGER NOT NULL,
        UNIQUE (waveform_id, time_ms)
      )
    ''');
    legacy.execute('''
      CREATE TABLE favorite_slots (
        id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
        channel TEXT NOT NULL,
        page INTEGER NOT NULL,
        slot_index INTEGER NOT NULL,
        waveform_id INTEGER NOT NULL REFERENCES waveforms (id),
        UNIQUE (channel, page, slot_index)
      )
    ''');
    legacy.execute(
      'CREATE UNIQUE INDEX waveforms_official_key_unique '
      'ON waveforms(official_key)',
    );
    legacy.execute('''
      INSERT INTO waveforms (id, name, channel, created_at, updated_at)
      VALUES (1, '丝绒摩挲', 'swing', 0, 0)
    ''');
    legacy.execute('''
      INSERT INTO waveform_keyframes (waveform_id, time_ms, value)
      VALUES (1, 0, 50)
    ''');
    legacy.execute('''
      INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
      VALUES ('swing', 0, 0, 1)
    ''');
    legacy.execute('''
      CREATE TRIGGER abort_v10_cleanup
      BEFORE DELETE ON waveforms
      WHEN OLD.id = 1
      BEGIN
        SELECT RAISE(ABORT, 'injected v10 cleanup failure');
      END
    ''');
  } finally {
    legacy.dispose();
  }
  return _V9FailureFixture(resources, databaseFile);
}

void _createV8SchemaAndRecords(File databaseFile) {
  final legacy = sqlite3.open(databaseFile.path);
  try {
    legacy.execute('PRAGMA foreign_keys = ON');
    legacy.execute('PRAGMA user_version = 8');
    legacy.execute('''
      CREATE TABLE waveforms (
        id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        channel TEXT NOT NULL,
        duration_ms INTEGER NOT NULL DEFAULT 8000,
        signal_interval_ms INTEGER NOT NULL DEFAULT 200,
        signal_delay_ms INTEGER NOT NULL DEFAULT 0,
        is_built_in INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    legacy.execute('''
      CREATE TABLE waveform_keyframes (
        id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
        waveform_id INTEGER NOT NULL REFERENCES waveforms (id),
        time_ms INTEGER NOT NULL,
        value INTEGER NOT NULL,
        UNIQUE (waveform_id, time_ms)
      )
    ''');
    legacy.execute('''
      CREATE TABLE favorite_slots (
        id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
        channel TEXT NOT NULL,
        page INTEGER NOT NULL,
        slot_index INTEGER NOT NULL,
        waveform_id INTEGER NOT NULL REFERENCES waveforms (id),
        UNIQUE (channel, page, slot_index)
      )
    ''');

    _insertV8Waveform(legacy, _legacyOfficialId, 'v8 官方预设', 'swing');
    _insertV8Waveform(legacy, _correctSwingDeepSeaId, '深海潜流', 'swing');
    _insertV8Waveform(
      legacy,
      _customWaveformId,
      'v8 用户自定义',
      'vibration',
      isBuiltIn: false,
    );
    _insertV8Waveform(legacy, _unrelatedOfficialId, '保留官方波形', 'vibration');
    _insertV8Waveform(legacy, _obsoleteWaveformIds[0], '丝绒摩挲', 'swing');
    _insertV8Waveform(legacy, _obsoleteWaveformIds[1], '耳鬓厮磨', 'swing');
    _insertV8Waveform(legacy, _obsoleteWaveformIds[2], '深海潜流', 'vibration');

    for (final id in [
      _legacyOfficialId,
      _correctSwingDeepSeaId,
      _customWaveformId,
      _unrelatedOfficialId,
      ..._obsoleteWaveformIds,
    ]) {
      legacy.execute(
        'INSERT INTO waveform_keyframes (waveform_id, time_ms, value) VALUES (?, ?, ?)',
        [id, 0, id == _customWaveformId ? 45 : 20],
      );
    }
    legacy.execute(
      'INSERT INTO waveform_keyframes (waveform_id, time_ms, value) VALUES (?, ?, ?)',
      [_legacyOfficialId, 1000, 80],
    );
    for (final id in [
      _legacyOfficialId,
      _correctSwingDeepSeaId,
      _customWaveformId,
      _unrelatedOfficialId,
      ..._obsoleteWaveformIds,
    ]) {
      final (channel, page, slotIndex) = switch (id) {
        _legacyOfficialId => ('swing', 1, 2),
        _correctSwingDeepSeaId => ('swing', 0, 0),
        _customWaveformId => ('vibration', 0, 1),
        _unrelatedOfficialId => ('vibration', 0, 2),
        5 => ('swing', 0, 1),
        6 => ('swing', 0, 2),
        _ => ('vibration', 0, 0),
      };
      legacy.execute(
        'INSERT INTO favorite_slots (channel, page, slot_index, waveform_id) VALUES (?, ?, ?, ?)',
        [channel, page, slotIndex, id],
      );
    }
  } finally {
    legacy.dispose();
  }
}

void _insertV8Waveform(
  Database legacy,
  int id,
  String name,
  String channel, {
  bool isBuiltIn = true,
}) {
  legacy.execute(
    '''
      INSERT INTO waveforms (
        id, name, channel, duration_ms, signal_interval_ms, signal_delay_ms,
        is_built_in, created_at, updated_at
      ) VALUES (?, ?, ?, 2000, 200, 0, ?, 0, 0)
    ''',
    [id, name, channel, isBuiltIn ? 1 : 0],
  );
}

Future<List<int>> _waveformIds(AppDatabase database, String table) async {
  final rows =
      await database
          .customSelect('SELECT waveform_id FROM $table ORDER BY waveform_id')
          .get();
  return rows.map((row) => row.read<int>('waveform_id')).toList();
}

Future<int> _schemaVersion(File databaseFile) async {
  final database = sqlite3.open(databaseFile.path);
  try {
    return database.select('PRAGMA user_version').single['user_version'] as int;
  } finally {
    database.dispose();
  }
}

class _V9FailureFixture {
  const _V9FailureFixture(this.resources, this.databaseFile);

  final TestResources resources;
  final File databaseFile;
}

bool _v9RecordsAreUntouched(File databaseFile) {
  final database = sqlite3.open(databaseFile.path);
  try {
    return database.select('SELECT id FROM waveforms').length == 1 &&
        database.select('SELECT waveform_id FROM waveform_keyframes').length ==
            1 &&
        database.select('SELECT waveform_id FROM favorite_slots').length == 1;
  } finally {
    database.dispose();
  }
}

void _expectV10CleanupCompleted(File databaseFile) {
  final database = sqlite3.open(databaseFile.path);
  try {
    expect(database.select('SELECT id FROM waveforms'), isEmpty);
    expect(
      database.select('SELECT waveform_id FROM waveform_keyframes'),
      isEmpty,
    );
    expect(database.select('SELECT waveform_id FROM favorite_slots'), isEmpty);
  } finally {
    database.dispose();
  }
}
