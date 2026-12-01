import 'dart:io';

import 'package:drift/drift.dart' show QueryRow, Variable;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart'
    hide Waveform, WaveformKeyframe;
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/models/waveform_config_snapshot.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../support/test_database.dart';
import '../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('core.database.schema.v15', () {
    test(
      'core.database.schema.v15.pre-release-repairs-scoped-waveform-key-uniqueness',
      () async {
        final fixture = await _createV15GlobalWaveformKeyFixture();
        final database = fixture.database;

        expect(await _schemaVersion(fixture.databaseFile), 15);
        expect(
          await database
              .customSelect(
                'SELECT waveform_id, time_ms, value FROM waveform_keyframes',
              )
              .get(),
          hasLength(1),
          reason: '重建全局唯一索引时必须保留既有关键帧',
        );
        expect(
          await database
              .customSelect(
                'SELECT configuration_scope, waveform_id FROM favorite_slots',
              )
              .get(),
          hasLength(1),
          reason: '重建全局唯一索引时必须保留既有收藏槽位',
        );
        await database.customStatement('''
        INSERT INTO waveforms (
          configuration_scope, waveform_key, name, channel, duration_ms,
          signal_interval_ms, signal_delay_ms, kind, official_key,
          content_revision, is_built_in, created_at, updated_at
        ) VALUES (
          'omao_mio', 'official.vibration.1', 'MIO 官方震动', 'vibration',
          1000, 200, 0, 'official', 'official.vibration.1', 1, 1, 1, 1
        )
      ''');

        final rows =
            await database.customSelect('''
        SELECT configuration_scope, waveform_key FROM waveforms
        WHERE waveform_key = 'official.vibration.1'
        ORDER BY configuration_scope
      ''').get();
        expect(rows.map((row) => row.read<String>('configuration_scope')), [
          'omao_mio',
          'omao_one',
        ]);
      },
    );

    test('foreign-keys-enables-on-open', () async {
      final database = TestDatabase();
      addTearDown(database.close);
      final foreignKeys =
          await database.db.customSelect('PRAGMA foreign_keys').getSingle();

      expect(foreignKeys.read<int>('foreign_keys'), 1);
    });

    test('fresh-database-rejects-unsupported-controller-channels', () async {
      final database = TestDatabase();
      addTearDown(database.close);
      await database.db.customSelect('SELECT 1').get();

      await expectLater(
        database.db.customStatement('''
          INSERT INTO waveforms (waveform_key, name, channel, kind, is_built_in, created_at, updated_at)
          VALUES ('custom:invalid-channel', '不支持频道', 'unknown', 'custom', 0, 1, 2)
        '''),
        throwsA(isA<SqliteException>()),
      );
      await expectLater(
        database.db.customStatement('''
          INSERT INTO waveforms (waveform_key, name, channel, kind, is_built_in, created_at, updated_at)
          VALUES ('custom:invalid-kind', '不支持分类', 'swing', 'unknown', 0, 1, 2)
        '''),
        throwsA(isA<SqliteException>()),
      );
      await expectLater(
        database.db.customStatement('''
          INSERT INTO waveforms (waveform_key, name, channel, kind, is_built_in, created_at, updated_at)
          VALUES ('official.swing.1', '缺官方身份字段', 'swing', 'official', 1, 1, 2)
        '''),
        throwsA(isA<SqliteException>()),
      );
      await expectLater(
        database.db.customStatement('''
          INSERT INTO waveforms (
            waveform_key, name, channel, kind, official_key, content_revision,
            is_built_in, created_at, updated_at
          ) VALUES ('custom:with-official-fields', '伪装自定义', 'swing', 'custom',
            'official.swing.1', 1, 0, 1, 2)
        '''),
        throwsA(isA<SqliteException>()),
      );
      await expectLater(
        database.db.customStatement('''
          INSERT INTO waveforms (
            waveform_key, name, channel, kind, is_built_in, created_at, updated_at
          ) VALUES ('official.swing.1', '伪装官方 key', 'swing', 'custom', 0, 1, 2)
        '''),
        throwsA(isA<SqliteException>()),
      );
      await database.db.customStatement('''
        INSERT INTO waveforms (id, waveform_key, name, channel, kind, is_built_in, created_at, updated_at)
        VALUES (1, 'custom:schema-valid', '有效摇摆', 'swing', 'custom', 0, 1, 2)
      ''');
      await expectLater(
        database.db.customStatement('''
          INSERT INTO waveforms (name, channel, kind, is_built_in, created_at, updated_at)
          VALUES ('缺少 key', 'swing', 'custom', 0, 1, 2)
        '''),
        throwsA(isA<SqliteException>()),
      );
      await expectLater(
        database.db.customStatement('''
          INSERT INTO waveforms (waveform_key, name, channel, kind, is_built_in, created_at, updated_at)
          VALUES ('custom:schema-valid', '重复 key', 'swing', 'custom', 0, 1, 2)
        '''),
        throwsA(isA<SqliteException>()),
      );
      await expectLater(
        database.db.customStatement('''
          INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
          VALUES ('unknown', 0, 0, 1)
        '''),
        throwsA(isA<SqliteException>()),
      );
      await expectLater(
        database.db.customStatement('''
          INSERT INTO waveform_keyframes (waveform_id, time_ms, value)
          VALUES (1, 1000, -1)
        '''),
        throwsA(isA<SqliteException>()),
      );
      await database.db.customStatement('''
        INSERT INTO waveform_keyframes (waveform_id, time_ms, value)
        VALUES (1, 1000, 0), (1, 2000, 100)
      ''');
      await database.db.customStatement('''
        INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
        VALUES ('swing', 0, 0, 1)
      ''');
      await expectLater(
        database.db.customStatement('''
          INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
          VALUES ('swing', 0, 1, 1)
        '''),
        throwsA(isA<SqliteException>()),
      );
      await expectLater(
        database.db.customStatement('''
          INSERT INTO waveform_keyframes (waveform_id, time_ms, value)
          VALUES (1, 1000, 101)
        '''),
        throwsA(isA<SqliteException>()),
      );
    });

    test(
      'core.database.schema.v15.device-binding-enforces-logical-uniqueness',
      () async {
        final database = TestDatabase();
        addTearDown(database.close);
        await database.db.customSelect('SELECT 1').get();
        await database.db.customStatement('''
          INSERT INTO device_bindings
            (device_id, logical_device_id, profile_id, identity_status,
             device_name, bound_at, is_active)
          VALUES
            ('first-device', 'one-logical', 'omao.dual-motor.legacy-v1',
             'resolved', 'ONE', 1, 1)
        ''');

        await expectLater(
          database.db.customStatement('''
            INSERT INTO device_bindings
              (device_id, logical_device_id, profile_id, identity_status,
               device_name, bound_at, is_active)
            VALUES
              ('duplicate-device', 'one-logical', 'omao.dual-motor.legacy-v1',
               'resolved', 'Duplicate ONE', 2, 1)
          '''),
          throwsA(isA<SqliteException>()),
        );
      },
    );

    test(
      'core.database.migration.v14-to-v15.device-binding-preserves-legacy',
      () async {
        configureSqliteForTests();
        final resources = TestResources();
        addTearDown(resources.dispose);
        final directory = await resources.temporaryDirectory(
          'omao-v14-device-',
        );
        final databaseFile = File('${directory.path}/app.db');
        final legacy = sqlite3.open(databaseFile.path);
        try {
          legacy.execute('PRAGMA user_version = 14');
          _createLegacyDeviceBindingsTable(legacy);
          legacy.execute(
            'INSERT INTO device_bindings (device_id, device_name, bound_at, is_active) '
            'VALUES (\'legacy-platform-id\', \'旧设备\', 1, 1)',
          );
        } finally {
          legacy.dispose();
        }

        final database = resources.own(
          AppDatabase(NativeDatabase(databaseFile)),
          (database) => database.close(),
        );
        final binding =
            (await database.userDao.getLegacyDeviceBindings()).single;

        expect(binding.deviceId, 'legacy-platform-id');
        expect(binding.logicalDeviceId, isNull);
        expect(binding.platformDeviceId, isNull);
        expect(binding.serialNumber, isNull);
        expect(binding.profileId, isNull);
        expect(binding.identityStatus, 'legacy');
        expect(await _schemaVersion(databaseFile), 15);
      },
    );

    test(
      'core.database.migration.v14-to-v15.device-binding-creates-missing-table',
      () async {
        configureSqliteForTests();
        final resources = TestResources();
        addTearDown(resources.dispose);
        final directory = await resources.temporaryDirectory(
          'omao-v14-missing-device-binding-',
        );
        final databaseFile = File('${directory.path}/app.db');
        final legacy = sqlite3.open(databaseFile.path);
        try {
          legacy.execute('PRAGMA user_version = 14');
        } finally {
          legacy.dispose();
        }

        final database = resources.own(
          AppDatabase(NativeDatabase(databaseFile)),
          (database) => database.close(),
        );
        final columns =
            await database
                .customSelect('PRAGMA table_info(device_bindings)')
                .get();

        expect(
          columns.map((column) => column.read<String>('name')),
          containsAll([
            'device_id',
            'logical_device_id',
            'platform_device_id',
            'serial_number',
            'profile_id',
            'identity_status',
            'write_token',
          ]),
        );
        expect(await _schemaVersion(databaseFile), 15);
      },
    );

    test(
      'device.binding.logical-id.migration-rekeys-only-verifiable-proofs',
      () async {
        configureSqliteForTests();
        final resources = TestResources();
        addTearDown(resources.dispose);
        final directory = await resources.temporaryDirectory(
          'omao-v14-profile-serial-binding-',
        );
        final databaseFile = File('${directory.path}/app.db');
        final legacy = sqlite3.open(databaseFile.path);
        try {
          legacy.execute('PRAGMA user_version = 14');
          legacy.execute('''
            CREATE TABLE device_bindings (
              id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
              device_id TEXT NOT NULL,
              serial_number TEXT,
              profile_id TEXT,
              device_name TEXT NOT NULL,
              bound_at INTEGER NOT NULL,
              is_active INTEGER NOT NULL DEFAULT 1
            )
          ''');
          legacy.execute('''
            INSERT INTO device_bindings
              (device_id, serial_number, profile_id, device_name, bound_at, is_active)
            VALUES
              ('platform-id', 'SN-9', 'omao.mio.single-motor.v5.3', 'MIO', 1, 1)
          ''');
        } finally {
          legacy.dispose();
        }

        final database = resources.own(
          AppDatabase(NativeDatabase(databaseFile)),
          (database) => database.close(),
        );
        final binding = await database.userDao.getDeviceBinding(
          'omao.mio.single-motor.v5.3:SN-9',
        );

        expect(binding?.identityStatus, 'resolved');
        expect(binding?.profileId, 'omao.mio.single-motor.v5.3');
        expect(binding?.serialNumber, 'SN-9');
        expect(binding?.capabilityVersion, isNull);
        final alias =
            await database.customSelect('''
              SELECT logical_device_id, profile_id, serial_number
              FROM device_binding_aliases
              WHERE alias_device_id = 'platform-id'
            ''').getSingle();
        expect(
          alias.read<String>('logical_device_id'),
          'omao.mio.single-motor.v5.3:SN-9',
        );
        expect(alias.read<String>('profile_id'), 'omao.mio.single-motor.v5.3');
        expect(alias.read<String>('serial_number'), 'SN-9');
      },
    );

    test(
      'core.database.migration.v14-to-v15.device-binding-preserves-identity-conflict',
      () async {
        configureSqliteForTests();
        final resources = TestResources();
        addTearDown(resources.dispose);
        final directory = await resources.temporaryDirectory(
          'omao-v14-binding-identity-conflict-',
        );
        final databaseFile = File('${directory.path}/app.db');
        final legacy = sqlite3.open(databaseFile.path);
        try {
          legacy.execute('PRAGMA user_version = 14');
          legacy.execute('''
            CREATE TABLE device_bindings (
              id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
              device_id TEXT NOT NULL,
              logical_device_id TEXT,
              serial_number TEXT,
              profile_id TEXT,
              device_name TEXT NOT NULL,
              bound_at INTEGER NOT NULL,
              is_active INTEGER NOT NULL DEFAULT 1
            )
          ''');
          legacy.execute('''
            INSERT INTO device_bindings
              (device_id, logical_device_id, serial_number, profile_id,
               device_name, bound_at, is_active)
            VALUES
              ('resolved-platform', 'omao.mio.single-motor.v5.3:SN-9', 'SN-9',
               'omao.mio.single-motor.v5.3', 'Resolved MIO', 2, 1),
              ('ambiguous-platform', NULL, 'SN-9', 'omao.mio.single-motor.v5.3',
               'Ambiguous MIO', 1, 1)
          ''');
        } finally {
          legacy.dispose();
        }

        final database = resources.own(
          AppDatabase(NativeDatabase(databaseFile)),
          (database) => database.close(),
        );
        final resolved = await database.userDao.getDeviceBinding(
          'omao.mio.single-motor.v5.3:SN-9',
        );
        final legacyRows = await database.userDao.getLegacyDeviceBindings();

        expect(resolved?.deviceId, 'resolved-platform');
        expect(legacyRows, hasLength(1));
        expect(legacyRows.single.deviceId, 'ambiguous-platform');
        expect(legacyRows.single.logicalDeviceId, isNull);
        expect(legacyRows.single.identityStatus, 'legacy');
        expect(await database.userDao.getAllDeviceBindings(), hasLength(2));
        final conflict =
            await database.customSelect('''
              SELECT canonical_logical_device_id, conflicting_logical_device_id,
                     reason
              FROM device_binding_migration_conflicts
              WHERE source_device_id = 'ambiguous-platform'
            ''').getSingle();
        expect(
          conflict.read<String>('canonical_logical_device_id'),
          'omao.mio.single-motor.v5.3:SN-9',
        );
        expect(
          conflict.read<String>('conflicting_logical_device_id'),
          'omao.mio.single-motor.v5.3:SN-9',
        );
        expect(conflict.read<String>('reason'), 'canonical_identity_collision');
      },
    );

    test(
      'core.database.migration.v14-to-v15.device-binding-normalizes-empty-identity',
      () async {
        configureSqliteForTests();
        final resources = TestResources();
        addTearDown(resources.dispose);
        final directory = await resources.temporaryDirectory(
          'omao-v14-binding-empty-identity-',
        );
        final databaseFile = File('${directory.path}/app.db');
        final legacy = sqlite3.open(databaseFile.path);
        try {
          legacy.execute('PRAGMA user_version = 14');
          legacy.execute('''
            CREATE TABLE device_bindings (
              id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
              device_id TEXT NOT NULL,
              logical_device_id TEXT,
              device_name TEXT NOT NULL,
              bound_at INTEGER NOT NULL,
              is_active INTEGER NOT NULL DEFAULT 1
            )
          ''');
          legacy.execute('''
            INSERT INTO device_bindings
              (device_id, logical_device_id, device_name, bound_at, is_active)
            VALUES
              ('blank-device-a', '', 'Blank A', 1, 1),
              ('blank-device-b', '   ', 'Blank B', 2, 1)
          ''');
        } finally {
          legacy.dispose();
        }

        final database = resources.own(
          AppDatabase(NativeDatabase(databaseFile)),
          (database) => database.close(),
        );
        final legacyRows = await database.userDao.getLegacyDeviceBindings();

        expect(legacyRows, hasLength(2));
        expect(
          legacyRows.map((binding) => binding.logicalDeviceId),
          everyElement(isNull),
        );
      },
    );

    test(
      'core.database.migration.v14-to-v15.device-binding-enforces-logical-uniqueness',
      () async {
        configureSqliteForTests();
        final resources = TestResources();
        addTearDown(resources.dispose);
        final directory = await resources.temporaryDirectory(
          'omao-v14-binding-logical-unique-',
        );
        final databaseFile = File('${directory.path}/app.db');
        final legacy = sqlite3.open(databaseFile.path);
        try {
          legacy.execute('PRAGMA user_version = 14');
          _createLegacyDeviceBindingsTable(legacy);
        } finally {
          legacy.dispose();
        }

        final database = resources.own(
          AppDatabase(NativeDatabase(databaseFile)),
          (database) => database.close(),
        );
        await database.customStatement('''
          INSERT INTO device_bindings
            (device_id, logical_device_id, profile_id, identity_status,
             device_name, bound_at, is_active)
          VALUES
            ('first-device', 'one-logical', 'omao.dual-motor.legacy-v1',
             'resolved', 'ONE', 1, 1)
        ''');

        await expectLater(
          database.customStatement('''
            INSERT INTO device_bindings
              (device_id, logical_device_id, profile_id, identity_status,
               device_name, bound_at, is_active)
            VALUES
              ('duplicate-device', 'one-logical', 'omao.dual-motor.legacy-v1',
               'resolved', 'Duplicate ONE', 2, 1)
          '''),
          throwsA(isA<SqliteException>()),
        );
      },
    );
  });

  group('core.database.migration', () {
    for (final version in Iterable<int>.generate(7, (index) => index + 1)) {
      test('v$version-to-v15.initializes-controller-cards', () async {
        final fixture = await _createLegacyV1ToV7Fixture(version);
        final repository = ControllerRepositoryImpl(
          fixture.database.controllerDao,
          fixture.database.userDao,
        );

        await repository.initializeOfficialCatalog();

        final waveforms = await repository.getAllWaveforms();
        final slots = await repository.getAllFavoriteSlots();
        for (final channel in WaveformChannel.values) {
          expect(
            waveforms.where((waveform) => waveform.channel == channel),
            isNotEmpty,
            reason:
                'v$version upgrade must initialize ${channel.name} waveforms',
          );
          expect(
            slots.where((slot) => slot.channel == channel),
            isNotEmpty,
            reason: 'v$version upgrade must initialize ${channel.name} slots',
          );
        }
        if (version >= 6) {
          final rebuiltSwingOfficial = waveforms.singleWhere(
            (waveform) => waveform.officialKey == 'official.swing.1',
          );
          expect(
            await repository.getWaveformById(1),
            isNull,
            reason: '无同名 bundled 项的历史官方波形必须被清除',
          );
          expect(
            rebuiltSwingOfficial.id,
            2,
            reason: '可唯一映射的历史官方行应原地补齐 key 并保留槽位引用',
          );
          expect(rebuiltSwingOfficial.name, '羽毛轻扫');
          expect(rebuiltSwingOfficial.isBuiltIn, isTrue);
          expect(
            rebuiltSwingOfficial.keyframes.first,
            const WaveformKeyframe(timeMs: 1000, value: 26),
          );
          expect(
            slots,
            contains(
              isA<dynamic>()
                  .having(
                    (slot) => slot.channel,
                    'channel',
                    WaveformChannel.swing,
                  )
                  .having((slot) => slot.page, 'page', 0)
                  .having((slot) => slot.index, 'index', 0)
                  .having(
                    (slot) => slot.waveformId,
                    'waveformId',
                    rebuiltSwingOfficial.id,
                  ),
            ),
          );
          expect(
            slots.where((slot) => slot.channel == WaveformChannel.swing),
            hasLength(1),
            reason: '无匹配槽位移除后，只保留并前移同页后方的可恢复槽位',
          );
        }
        expect(await _schemaVersion(fixture.databaseFile), 15);
      });
    }
  });

  group('core.database.migration.v8-to-v15', () {
    test('removes-residual-controller-trigger-before-migration', () async {
      final fixture = await _createV8Fixture(residualControllerTrigger: true);
      final database = fixture.database;
      final repository = ControllerRepositoryImpl(
        database.controllerDao,
        database.userDao,
      );

      expect(await _schemaVersion(fixture.databaseFile), 15);
      await _expectOnlyScopeIntegrityTriggers(database);
      await repository.initializeOfficialCatalog();
      for (final channel in WaveformChannel.values) {
        expect(await repository.getWaveformsByChannel(channel), isNotEmpty);
        expect(await repository.getFavoriteSlotsByChannel(channel), isNotEmpty);
      }
    });

    test('initializes-controller-cards', () async {
      final fixture = await _createV8Fixture();
      final repository = ControllerRepositoryImpl(
        fixture.database.controllerDao,
        fixture.database.userDao,
      );

      await repository.initializeOfficialCatalog();

      final waveforms = await repository.getAllWaveforms();
      final slots = await repository.getAllFavoriteSlots();
      for (final channel in WaveformChannel.values) {
        expect(
          waveforms.where((waveform) => waveform.channel == channel),
          isNotEmpty,
          reason: 'v8 upgrade must initialize ${channel.name} waveforms',
        );
      }
      final custom = waveforms.singleWhere(
        (waveform) => waveform.id == _customWaveformId,
      );
      expect(custom.name, 'v8 用户自定义');
      expect(custom.effectiveKind, WaveformKind.custom);
      expect(
        slots.where((slot) => slot.channel == WaveformChannel.vibration),
        [
          isA<dynamic>()
              .having((slot) => slot.page, 'page', 0)
              .having((slot) => slot.index, 'index', 0)
              .having(
                (slot) => slot.waveformId,
                'waveformId',
                _customWaveformId,
              ),
        ],
        reason: '被清除的旧官方槽位前方空位只能由同页后方自定义槽位补齐',
      );
    });

    test('cloud-apply-new-custom-writes-timestamps', () async {
      final fixture = await _createV8Fixture();
      final repository = ControllerRepositoryImpl(
        fixture.database.controllerDao,
        fixture.database.userDao,
      );
      await repository.initializeOfficialCatalog();
      final guard = await repository.getLocalChannelConfigGuard(
        WaveformChannel.vibration,
      );
      final snapshot = WaveformConfigSnapshot(
        channel: WaveformChannel.vibration,
        slots: List.generate(
          12,
          (flatIndex) =>
              flatIndex == 0
                  ? const WaveformConfigSlotSnapshot.custom(0, 0, '远端新自定义', [
                    [10, 20, 30, 40, 0, 0, 0, 0],
                  ])
                  : WaveformConfigSlotSnapshot.empty(
                    flatIndex ~/ 4,
                    flatIndex % 4,
                  ),
        ),
      );

      expect(
        await repository.applyLatestRemoteChannelConfig(
          snapshot: snapshot,
          expectedLocal: guard,
        ),
        WaveformConfigCloudApplyOutcome.applied,
      );

      final waveform = (await repository.getWaveformsByChannel(
        WaveformChannel.vibration,
      )).singleWhere((item) => item.name == '远端新自定义');
      expect(waveform.effectiveKind, WaveformKind.custom);
      expect(waveform.keyframes, isNotEmpty);
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
        contains(
          isA<dynamic>()
              .having((slot) => slot.page, 'page', 0)
              .having((slot) => slot.index, 'index', 0)
              .having((slot) => slot.waveformId, 'waveformId', waveform.id),
        ),
      );
      final timestamps =
          await fixture.database
              .customSelect(
                'SELECT created_at, updated_at FROM waveforms WHERE id = ${waveform.id}',
              )
              .getSingle();
      expect(timestamps.read<int>('created_at'), greaterThan(0));
      expect(timestamps.read<int>('updated_at'), greaterThan(0));
    });

    test('preserves-legacy-records', () async {
      final fixture = await _createV8Fixture();
      final repository = ControllerRepositoryImpl(
        fixture.database.controllerDao,
        fixture.database.userDao,
      );

      final legacy = await repository.getWaveformById(_legacyOfficialId);
      final custom = await repository.getWaveformById(_customWaveformId);

      expect(legacy, isNull, reason: '无法映射到 bundled catalog 的历史官方项不得伪装成当前官方项');
      expect(custom, isNotNull);
      expect(custom!.name, 'v8 用户自定义');
      expect(custom.isBuiltIn, isFalse);
      expect(custom.kind, WaveformKind.custom);
      expect(custom.waveformKey, startsWith('custom:'));
      expect(custom.keyframes.single.value, 45);
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
        contains(
          isA<dynamic>()
              .having((slot) => slot.page, 'page', 0)
              .having((slot) => slot.index, 'index', 0)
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
        await reopenedRepository.getWaveformById(_legacyOfficialId),
        isNull,
      );
      expect(
        (await reopenedRepository.getWaveformById(_customWaveformId))!.name,
        'v8 用户自定义',
      );
      expect(await _schemaVersion(fixture.databaseFile), 15);
    });

    test('enforces-official-key-uniqueness', () async {
      final fixture = await _createV8Fixture();
      final database = fixture.database;

      await database.customStatement("""
        INSERT INTO waveforms (waveform_key, name, channel, kind, is_built_in, created_at, updated_at)
        VALUES ('custom:history-one', '历史空 key 一', 'swing', 'custom', 0, 0, 0)
      """);
      await database.customStatement("""
        INSERT INTO waveforms (waveform_key, name, channel, kind, is_built_in, created_at, updated_at)
        VALUES ('custom:history-two', '历史空 key 二', 'vibration', 'custom', 0, 0, 0)
      """);

      await expectLater(
        database.customStatement("""
          INSERT INTO waveforms (
            waveform_key, name, channel, kind, official_key, content_revision,
            is_built_in, created_at, updated_at
          ) VALUES ('official.swing.1', '官方二', 'swing', 'official',
            'official.swing.1', 2, 1, 0, 0)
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
      expect(
        remaining.map((row) => row.read<int>('id')),
        containsAll([_correctSwingDeepSeaId, _customWaveformId]),
      );
      expect(
        await database
            .customSelect(
              "SELECT 1 FROM waveforms WHERE name IN ('丝绒摩挲', '耳鬓厮磨') "
              "AND waveform_key NOT LIKE 'official.%'",
            )
            .get(),
        isEmpty,
      );
      expect(
        await _waveformIds(database, 'waveform_keyframes'),
        contains(_customWaveformId),
      );
      expect(
        await _waveformIds(database, 'favorite_slots'),
        contains(_customWaveformId),
      );
      expect(
        (await repository.getWaveformById(_correctSwingDeepSeaId))!.channel,
        WaveformChannel.swing,
      );
      expect(
        (await repository.getWaveformById(_customWaveformId))!.name,
        'v8 用户自定义',
      );
      expect(
        await database
            .customSelect("SELECT 1 FROM waveforms WHERE name = '保留官方波形'")
            .get(),
        isEmpty,
      );
    });
  });

  group('core.database.migration.v8-to-v15-compatibility', () {
    test('deduplicates-official-key-before-index', () async {
      final fixture = await _createV8PartialV9Fixture(
        duplicateOfficialKey: true,
      );
      final database = fixture.database;

      expect(
        await database.controllerDao.getWaveformById(_legacyOfficialId),
        isNull,
        reason: '更新时间较旧的重复 officialKey 行必须在建唯一索引前删除',
      );
      final survivor = await database.controllerDao.getWaveformById(
        _correctSwingDeepSeaId,
      );
      expect(survivor, isNotNull);
      expect(survivor!.waveform.waveformKey, 'official.swing.7');
      expect(survivor.waveform.officialKey, survivor.waveform.waveformKey);

      final redirectedSlots =
          await database
              .customSelect(
                'SELECT waveform_id FROM favorite_slots '
                'WHERE waveform_id = ? ORDER BY id',
                variables: [Variable.withInt(_correctSwingDeepSeaId)],
              )
              .get();
      expect(redirectedSlots, hasLength(1), reason: 'v15 不允许同一波形占用多个常用槽位');
      expect(
        await database
            .customSelect(
              'SELECT 1 FROM favorite_slots WHERE waveform_id = ?',
              variables: [Variable.withInt(_legacyOfficialId)],
            )
            .get(),
        isEmpty,
      );
      expect(
        await database
            .customSelect(
              'SELECT 1 FROM waveform_keyframes WHERE waveform_id = ?',
              variables: [Variable.withInt(_legacyOfficialId)],
            )
            .get(),
        isEmpty,
        reason: '被删除行的关键帧必须一并清理',
      );

      _expectCompletedV15Schema(fixture.databaseFile);
      await expectLater(
        database.customStatement(
          'INSERT INTO waveforms ('
          'waveform_key, name, channel, kind, official_key, content_revision, is_built_in, created_at, updated_at'
          ") VALUES ('official.swing.7', '重复官方键', 'swing', 'official', "
          "'official.swing.7', 1, 1, 0, 0)",
        ),
        throwsA(isA<SqliteException>()),
        reason: '清理后必须实际执行官方 waveformKey 唯一约束',
      );
    });

    test('completes-compatible-partial-v9-schema', () async {
      final fixture = await _createV8PartialV9Fixture();
      final database = fixture.database;

      final custom = await database.controllerDao.getWaveformById(
        _customWaveformId,
      );
      expect(custom!.waveform.kind, 'custom');
      expect(
        await database.controllerDao.getWaveformById(_legacyOfficialId),
        isNull,
        reason: '没有 bundled 映射的历史官方项必须在 v15 删除',
      );
      expect(await _schemaVersion(fixture.databaseFile), 15);
      _expectCompletedV15Schema(fixture.databaseFile);
      expect(
        await _waveformIds(database, 'waveform_keyframes'),
        contains(_customWaveformId),
      );
      expect(
        await _waveformIds(database, 'favorite_slots'),
        contains(_customWaveformId),
      );

      await fixture.closeDatabase();
      final reopened = fixture.openCurrentDatabase();
      expect(await _schemaVersion(fixture.databaseFile), 15);
      _expectCompletedV15Schema(fixture.databaseFile);
      expect(
        (await reopened.controllerDao.getWaveformById(
          _customWaveformId,
        ))!.waveform.kind,
        'custom',
      );
    });

    test('repair-failure-keeps-database-usable-and-retries', () async {
      final fixture = await _createV8CleanupFailureFixture();
      final database = AppDatabase(NativeDatabase(fixture.databaseFile));
      addTearDown(database.close);
      await database.customSelect('SELECT 1').get();
      await database.customStatement('''
        CREATE TRIGGER abort_v10_cleanup
        BEFORE DELETE ON waveforms
        WHEN OLD.id = 5
        BEGIN
          SELECT RAISE(ABORT, 'injected v10 cleanup failure');
        END
      ''');

      expect(await _schemaVersion(fixture.databaseFile), 15);
      _expectCompletedV15Schema(fixture.databaseFile);

      final legacy = sqlite3.open(fixture.databaseFile.path);
      try {
        legacy.execute('DROP TRIGGER abort_v10_cleanup');
      } finally {
        legacy.dispose();
      }

      _expectCompletedV15Schema(fixture.databaseFile);
    });

    test('schema-failure-rolls-back-before-retry', () async {
      final fixture = await _createV8SchemaFailureFixture();
      final failedUpgrade = AppDatabase(NativeDatabase(fixture.databaseFile));
      try {
        await expectLater(
          failedUpgrade.customSelect('SELECT 1').get(),
          throwsA(isA<StateError>()),
        );
      } finally {
        await failedUpgrade.close();
      }

      expect(await _schemaVersion(fixture.databaseFile), 8);
      expect(_v8ColumnsAndRecordsAreUntouched(fixture.databaseFile), isTrue);

      final legacy = sqlite3.open(fixture.databaseFile.path);
      try {
        legacy.execute('DROP INDEX waveforms_official_key_unique');
      } finally {
        legacy.dispose();
      }

      final recovered = AppDatabase(NativeDatabase(fixture.databaseFile));
      addTearDown(recovered.close);
      await recovered.customSelect('SELECT 1').get();

      expect(await _schemaVersion(fixture.databaseFile), 15);
    });
  });

  group('core.database.migration.v13-to-v15', () {
    test('repairs-controller-schema', () async {
      final fixture = await _createBrokenV12ControllerSchemaFixture();
      final database = fixture.database;
      final repository = ControllerRepositoryImpl(
        database.controllerDao,
        database.userDao,
      );

      expect(await _schemaVersion(fixture.databaseFile), 15);
      final waveformColumns =
          await database.customSelect('PRAGMA table_info(waveforms)').get();
      expect(
        waveformColumns.map((column) => column.read<String>('name')),
        containsAll(['kind', 'official_key', 'content_revision']),
      );
      expect(
        await database
            .customSelect(
              'SELECT 1 FROM sqlite_master '
              "WHERE type = 'table' AND name = 'favorite_slots'",
            )
            .get(),
        isNotEmpty,
      );
      final custom = await database.controllerDao.getWaveformById(41);
      expect(custom, isNotNull);
      expect(custom!.waveform.kind, 'custom');
      expect(custom.waveform.officialKey, isNull);
      expect(custom.keyframes, hasLength(1));

      await repository.initializeOfficialCatalog();
      for (final channel in WaveformChannel.values) {
        expect(await repository.getWaveformsByChannel(channel), isNotEmpty);
        expect(await repository.getFavoriteSlotsByChannel(channel), isNotEmpty);
      }
    });

    test('repairs-controller-index-and-trigger', () async {
      final fixture = await _createBrokenV12ControllerIndexFixture();
      final database = fixture.database;
      final repository = ControllerRepositoryImpl(
        database.controllerDao,
        database.userDao,
      );

      expect(await _schemaVersion(fixture.databaseFile), 15);
      expect(await database.controllerDao.getWaveformById(51), isNull);
      final survivor = await database.controllerDao.getWaveformById(52);
      expect(survivor, isNull);
      expect(
        await database
            .customSelect('SELECT waveform_id FROM favorite_slots')
            .get(),
        isEmpty,
        reason: '无法映射的历史官方项及其槽位一并移除',
      );
      await _expectOnlyScopeIntegrityTriggers(database);
      _expectCompletedV15Schema(fixture.databaseFile);

      await repository.initializeOfficialCatalog();
      expect(await repository.getAllWaveforms(), isNotEmpty);
    });

    test('rebuilds-incompatible-waveform-schema', () async {
      final fixture = await _createIncompatibleV12WaveformSchemaFixture();
      final database = fixture.database;

      expect(await _schemaVersion(fixture.databaseFile), 15);
      final custom = await database.controllerDao.getWaveformById(61);
      expect(custom, isNotNull);
      expect(custom!.waveform.kind, 'custom');
      expect(custom.waveform.officialKey, isNull);
      expect(custom.keyframes, hasLength(1));
      expect(
        await database
            .customSelect(
              'SELECT waveform_id FROM favorite_slots WHERE channel = \'swing\'',
            )
            .get(),
        everyElement(
          isA<QueryRow>().having(
            (row) => row.read<int>('waveform_id'),
            'waveform id',
            61,
          ),
        ),
      );
    });

    test('rebuilds-nonprimary-waveform-id-foreign-key', () async {
      final fixture = await _createNonPrimaryWaveformIdV12Fixture();
      final repository = ControllerRepositoryImpl(
        fixture.database.controllerDao,
        fixture.database.userDao,
      );

      await repository.initializeOfficialCatalog();
      expect(
        await repository.getWaveformsByChannel(WaveformChannel.swing),
        isNotEmpty,
      );
    });

    test('v13-to-v15.normalizes-controller-foreign-key-actions', () async {
      final fixture = await _createCascadeForeignKeyV12Fixture();
      for (final table in ['waveform_keyframes', 'favorite_slots']) {
        final foreignKeys =
            await fixture.database
                .customSelect('PRAGMA foreign_key_list($table)')
                .get();
        expect(foreignKeys.single.read<String>('on_update'), 'NO ACTION');
        expect(
          foreignKeys.single.read<String>('on_delete'),
          table == 'favorite_slots' ? 'RESTRICT' : 'NO ACTION',
          reason: '常用槽位必须阻止波形表组件绕过 Coordinator 删除引用波形',
        );
      }
    });

    test('v13-to-v15.normalizes-favorite-slot-foreign-key-actions', () async {
      final fixture = await _createV13ControllerFixture((legacy) {
        _createCurrentControllerTables(
          legacy,
          favoriteSlotsOnDelete: 'CASCADE',
        );
      });

      final foreignKey =
          (await fixture.database
                  .customSelect('PRAGMA foreign_key_list(favorite_slots)')
                  .get())
              .single;
      expect(foreignKey.read<String>('on_update'), 'NO ACTION');
      expect(foreignKey.read<String>('on_delete'), 'RESTRICT');
    });

    test('v14-favorite-slot-delete-is-restricted', () async {
      final fixture = await _createV12ControllerFixture((legacy) {
        _createCurrentControllerTables(legacy);
        legacy.execute('''
          INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at)
          VALUES (141, 'v14 保留自定义', 'swing', 'custom', 0, 1, 2)
        ''');
        legacy.execute('''
          INSERT INTO waveform_keyframes (waveform_id, time_ms, value)
          VALUES (141, 1000, 50)
        ''');
        legacy.execute('''
          INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
          VALUES ('swing', 0, 0, 141)
        ''');
      }, schemaVersion: 14);

      expect(await _schemaVersion(fixture.databaseFile), 15);
      expect(
        await fixture.database.controllerDao.getWaveformById(141),
        isNotNull,
      );
      expect(
        await fixture.database.controllerDao.getFavoriteSlotsByChannel('swing'),
        hasLength(1),
      );
      await expectLater(
        fixture.database.customStatement(
          'DELETE FROM waveforms WHERE id = 141',
        ),
        throwsA(isA<SqliteException>()),
      );
      expect(
        await fixture.database.controllerDao.getWaveformById(141),
        isNotNull,
      );
    });

    test('v14-normalizes-favorite-slot-delete-action-to-restrict', () async {
      final fixture = await _createV12ControllerFixture((legacy) {
        _createCurrentControllerTables(
          legacy,
          favoriteSlotsOnDelete: 'CASCADE',
        );
        legacy.execute('''
          INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at)
          VALUES (142, 'v14 外键动作自定义', 'vibration', 'custom', 0, 1, 2)
        ''');
        legacy.execute('''
          INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
          VALUES ('vibration', 0, 0, 142)
        ''');
      }, schemaVersion: 14);

      final foreignKey =
          (await fixture.database
                  .customSelect('PRAGMA foreign_key_list(favorite_slots)')
                  .get())
              .single;
      expect(foreignKey.read<String>('on_delete'), 'RESTRICT');
      expect(
        await fixture.database.controllerDao.getFavoriteSlotsByChannel(
          'vibration',
        ),
        hasLength(1),
      );
    });

    test('adds-missing-v9-identity-columns-without-rebuilding', () async {
      final fixture = await _createV13ControllerFixture((legacy) {
        _createPreV9CompatibleControllerTables(legacy);
        legacy.execute('''
          INSERT INTO waveforms (id, name, channel, is_built_in, created_at, updated_at)
          VALUES (88, '仅补列自定义', 'swing', 0, 1, 2)
        ''');
        legacy.execute('''
          INSERT INTO waveform_keyframes (waveform_id, time_ms, value)
          VALUES (88, 1000, 50)
        ''');
        legacy.execute('''
          INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
          VALUES ('swing', 0, 0, 88)
        ''');
      });

      final columns =
          await fixture.database
              .customSelect('PRAGMA table_info(waveforms)')
              .get();
      expect(
        columns.map((column) => column.read<String>('name')),
        containsAll(['kind', 'official_key', 'content_revision']),
      );
      expect(
        await fixture.database
            .customSelect(
              'SELECT waveform_id FROM favorite_slots WHERE page = 0',
            )
            .getSingle(),
        isA<QueryRow>().having((row) => row.read<int>('waveform_id'), 'id', 88),
      );
    });

    test(
      'v15-removes-empty-name-waveforms-and-their-child-references',
      () async {
        final fixture = await _createV13ControllerFixture((legacy) {
          _createCurrentControllerTables(legacy);
          legacy.execute('''
          INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at)
          VALUES
            (89, '', 'swing', 'custom', 0, 1, 2),
            (90, '   ', 'vibration', 'custom', 0, 1, 2)
        ''');
          legacy.execute('''
          INSERT INTO waveform_keyframes (waveform_id, time_ms, value)
          VALUES (89, 1000, 50), (90, 1000, 60)
        ''');
          legacy.execute('''
          INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
          VALUES ('swing', 0, 0, 89), ('vibration', 0, 0, 90)
        ''');
        });

        expect(
          await fixture.database
              .customSelect("SELECT id FROM waveforms WHERE trim(name) = ''")
              .get(),
          isEmpty,
        );
        for (final table in ['waveform_keyframes', 'favorite_slots']) {
          expect(
            await fixture.database
                .customSelect(
                  'SELECT waveform_id FROM $table WHERE waveform_id IN (89, 90)',
                )
                .get(),
            isEmpty,
          );
        }
      },
    );

    test(
      'v13-to-v15.normalizes-controller-foreign-key-update-actions',
      () async {
        final fixture = await _createV13ControllerFixture((legacy) {
          _createCurrentControllerTables(legacy, onUpdate: 'CASCADE');
        });

        for (final table in ['waveform_keyframes', 'favorite_slots']) {
          final foreignKey =
              (await fixture.database
                      .customSelect('PRAGMA foreign_key_list($table)')
                      .get())
                  .single;
          expect(foreignKey.read<String>('on_update'), 'NO ACTION');
          expect(
            foreignKey.read<String>('on_delete'),
            table == 'favorite_slots' ? 'RESTRICT' : 'NO ACTION',
          );
        }
      },
    );

    test('rebuilds-wrong-or-missing-controller-foreign-key', () async {
      final fixture = await _createV13ControllerFixture((legacy) {
        _createCurrentControllerTables(legacy, includeChildForeignKeys: false);
        legacy.execute('''
          INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at)
          VALUES (91, '缺失外键自定义', 'swing', 'custom', 0, 1, 2)
        ''');
        legacy.execute('''
          INSERT INTO waveform_keyframes (waveform_id, time_ms, value)
          VALUES (91, 1000, 50)
        ''');
        legacy.execute('''
          INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
          VALUES ('swing', 0, 0, 91)
        ''');
      });
      final repository = ControllerRepositoryImpl(
        fixture.database.controllerDao,
        fixture.database.userDao,
      );

      for (final table in ['waveform_keyframes', 'favorite_slots']) {
        final foreignKeys =
            await fixture.database
                .customSelect('PRAGMA foreign_key_list($table)')
                .get();
        expect(
          foreignKeys,
          contains(
            isA<QueryRow>()
                .having(
                  (row) => row.read<String>('table'),
                  'table',
                  'waveforms',
                )
                .having(
                  (row) => row.read<String>('from'),
                  'from',
                  'waveform_id',
                )
                .having((row) => row.read<String>('to'), 'to', 'id'),
          ),
        );
      }
      expect((await repository.getWaveformById(91))!.keyframes, hasLength(1));
      await repository.initializeOfficialCatalog();
      expect(await repository.getAllWaveforms(), isNotEmpty);
    });

    test('rebuilds-wrong-controller-foreign-key-target', () async {
      final fixture = await _createV13ControllerFixture((legacy) {
        legacy.execute('PRAGMA foreign_keys = OFF');
        _createCurrentControllerTables(
          legacy,
          waveformKeyframesForeignKeyTarget: 'waveforms(name)',
        );
        legacy.execute('''
          INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at)
          VALUES (92, '错误外键自定义', 'swing', 'custom', 0, 1, 2)
        ''');
        legacy.execute('''
          INSERT INTO waveform_keyframes (waveform_id, time_ms, value)
          VALUES (92, 1000, 50)
        ''');
        legacy.execute('PRAGMA foreign_keys = ON');
      });

      final foreignKey =
          (await fixture.database
                  .customSelect('PRAGMA foreign_key_list(waveform_keyframes)')
                  .get())
              .single;
      expect(foreignKey.read<String>('table'), 'waveforms');
      expect(foreignKey.read<String>('from'), 'waveform_id');
      expect(foreignKey.read<String>('to'), 'id');
      expect(
        await fixture.database.controllerDao.getWaveformById(92),
        isNotNull,
      );
    });

    test('rebuilds-missing-or-wrong-controller-unique-indexes', () async {
      final fixture = await _createV13ControllerFixture((legacy) {
        _createCurrentControllerTables(
          legacy,
          includeChildUniqueIndexes: false,
        );
      });

      for (final entry
          in {
            'waveform_keyframes': ['waveform_id', 'time_ms'],
            'favorite_slots': [
              'configuration_scope',
              'channel',
              'page',
              'slot_index',
            ],
          }.entries) {
        final indexes =
            await fixture.database
                .customSelect('PRAGMA index_list(${entry.key})')
                .get();
        final indexedColumnSets = <List<String>>[];
        for (final index in indexes.where(
          (index) => index.read<int>('unique') == 1,
        )) {
          final columns =
              await fixture.database
                  .customSelect(
                    'PRAGMA index_info(${index.read<String>('name')})',
                  )
                  .get();
          indexedColumnSets.add(
            columns.map((column) => column.read<String>('name')).toList(),
          );
        }
        expect(indexedColumnSets, anyElement(orderedEquals(entry.value)));
      }
    });

    test('rebuilds-wrong-controller-unique-indexes', () async {
      final fixture = await _createV13ControllerFixture((legacy) {
        _createCurrentControllerTables(
          legacy,
          includeChildUniqueIndexes: false,
        );
        legacy.execute(
          'CREATE UNIQUE INDEX legacy_keyframe_index '
          'ON waveform_keyframes(time_ms, waveform_id)',
        );
        legacy.execute(
          'CREATE UNIQUE INDEX legacy_slot_index '
          'ON favorite_slots(channel, page, slot_index, waveform_id)',
        );
      });

      for (final entry
          in {
            'waveform_keyframes': ['waveform_id', 'time_ms'],
            'favorite_slots': [
              'configuration_scope',
              'channel',
              'page',
              'slot_index',
            ],
          }.entries) {
        final indexes =
            await fixture.database
                .customSelect('PRAGMA index_list(${entry.key})')
                .get();
        final indexedColumnSets = <List<String>>[];
        for (final index in indexes.where(
          (index) => index.read<int>('unique') == 1,
        )) {
          final columns =
              await fixture.database
                  .customSelect(
                    'PRAGMA index_info(${index.read<String>('name')})',
                  )
                  .get();
          indexedColumnSets.add(
            columns.map((column) => column.read<String>('name')).toList(),
          );
        }
        expect(indexedColumnSets, anyElement(orderedEquals(entry.value)));
      }
    });

    test('removes-child-table-triggers-before-rebuild', () async {
      final fixture = await _createV13ControllerFixture((legacy) {
        _createCurrentControllerTables(legacy);
        legacy.execute('''
          CREATE TRIGGER reject_favorite_slot_insert
          BEFORE INSERT ON favorite_slots
          BEGIN
            SELECT RAISE(ABORT, 'legacy favorite slot trigger');
          END
        ''');
      });
      final repository = ControllerRepositoryImpl(
        fixture.database.controllerDao,
        fixture.database.userDao,
      );

      await _expectOnlyScopeIntegrityTriggers(fixture.database);
      await repository.initializeOfficialCatalog();
      expect(await repository.getAllFavoriteSlots(), isNotEmpty);
    });

    test('recreates-multiple-missing-controller-tables', () async {
      final fixture = await _createV13ControllerFixture((_) {});
      final repository = ControllerRepositoryImpl(
        fixture.database.controllerDao,
        fixture.database.userDao,
      );

      for (final table in [
        'waveforms',
        'waveform_keyframes',
        'favorite_slots',
      ]) {
        expect(
          await fixture.database
              .customSelect(
                "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = '$table'",
              )
              .get(),
          isNotEmpty,
        );
      }
      await repository.initializeOfficialCatalog();
      expect(await repository.getAllWaveforms(), isNotEmpty);
    });

    test('v14-rebuild-failure-rolls-back-and-retries', () async {
      final fixture = await _createDuplicateCustomIdV13Fixture(
        schemaVersion: 14,
      );
      final failedUpgrade = AppDatabase(NativeDatabase(fixture.databaseFile));
      try {
        await expectLater(
          failedUpgrade.customSelect('SELECT 1').get(),
          throwsA(isA<SqliteException>()),
        );
      } finally {
        await failedUpgrade.close();
      }

      expect(await _schemaVersion(fixture.databaseFile), 14);
      expect(_rawRowCount(fixture.databaseFile, 'waveforms'), 2);

      final legacy = sqlite3.open(fixture.databaseFile.path);
      try {
        legacy.execute("DELETE FROM waveforms WHERE name = '重复自定义二'");
      } finally {
        legacy.dispose();
      }

      final recovered = AppDatabase(NativeDatabase(fixture.databaseFile));
      addTearDown(recovered.close);
      await recovered.customSelect('SELECT 1').get();
      expect(await _schemaVersion(fixture.databaseFile), 15);
      expect(await recovered.controllerDao.getWaveformById(101), isNotNull);
    });

    test('rebuild-preserves-valid-custom-and-discards-orphans', () async {
      final fixture = await _createRecoverableCustomDataV13Fixture();
      final repository = ControllerRepositoryImpl(
        fixture.database.controllerDao,
        fixture.database.userDao,
      );

      final first = await repository.getWaveformById(111);
      final second = await repository.getWaveformById(112);
      expect(first!.effectiveKind, WaveformKind.custom);
      expect(first.keyframes, const [
        WaveformKeyframe(timeMs: 1000, value: 20),
      ]);
      expect(second!.effectiveKind, WaveformKind.custom);
      expect(second.keyframes, const [
        WaveformKeyframe(timeMs: 2000, value: 40),
      ]);
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        containsAllInOrder([
          isA<dynamic>().having((slot) => slot.waveformId, 'waveform id', 111),
          isA<dynamic>().having((slot) => slot.waveformId, 'waveform id', 112),
        ]),
      );
      final mappedOfficial = await repository.getWaveformById(113);
      expect(mappedOfficial, isNotNull);
      expect(mappedOfficial!.waveformKey, 'official.swing.1');
      await repository.initializeOfficialCatalog();
      expect(await repository.getAllWaveforms(), isNotEmpty);
    });

    test('rebuild-preserves-legacy-is-built-in-custom', () async {
      final fixture = await _createV13ControllerFixture((legacy) {
        _createCurrentControllerTables(legacy, includeChildForeignKeys: false);
        legacy.execute('''
          INSERT INTO waveforms (
            id, name, channel, kind, official_key, is_built_in, created_at, updated_at
          ) VALUES (121, '旧式自定义', 'swing', 'official', 'legacy.key', 0, 1, 2)
        ''');
        legacy.execute('''
          INSERT INTO waveform_keyframes (waveform_id, time_ms, value)
          VALUES (121, 1000, 50)
        ''');
        legacy.execute('''
          INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
          VALUES ('swing', 0, 0, 121)
        ''');
      });
      final repository = ControllerRepositoryImpl(
        fixture.database.controllerDao,
        fixture.database.userDao,
      );

      final custom = await repository.getWaveformById(121);
      expect(custom, isNotNull);
      expect(custom!.effectiveKind, WaveformKind.custom);
      expect(custom.officialKey, isNull);
      expect(custom.keyframes, hasLength(1));
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        contains(
          isA<dynamic>().having((slot) => slot.waveformId, 'waveform id', 121),
        ),
      );
    });

    test('rebuild-discards-cross-channel-favorite-slot', () async {
      final fixture = await _createV13ControllerFixture((legacy) {
        _createCurrentControllerTables(legacy, includeChildForeignKeys: false);
        legacy.execute('''
          INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at)
          VALUES (122, '摇摆自定义', 'swing', 'custom', 0, 1, 2)
        ''');
        legacy.execute('''
          INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
          VALUES ('vibration', 0, 0, 122)
        ''');
      });
      final repository = ControllerRepositoryImpl(
        fixture.database.controllerDao,
        fixture.database.userDao,
      );

      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
        isEmpty,
        reason: '跨频道槽位会让震动卡片引用摇摆波形，迁移必须丢弃它',
      );
    });

    test('rebuilds-controller-schema-missing-channel-check-constraints', () async {
      final fixture = await _createV12ControllerFixture((legacy) {
        _createCurrentControllerTables(legacy);
        legacy.execute(
          'INSERT INTO waveforms (id,name,channel,kind,is_built_in,created_at,updated_at) VALUES (81,\'保留自定义\',\'swing\',\'custom\',0,1,2)',
        );
        legacy.execute(
          'INSERT INTO waveform_keyframes (waveform_id,time_ms,value) VALUES (81,1000,50)',
        );
        legacy.execute(
          "INSERT INTO favorite_slots (channel,page,slot_index,waveform_id) VALUES ('swing',0,0,81)",
        );
        legacy.execute(
          'CREATE UNIQUE INDEX waveforms_official_key_unique ON waveforms(official_key)',
        );
      }, schemaVersion: 13);
      final custom = await fixture.database.controllerDao.getWaveformById(81);
      expect(custom!.waveform.name, '保留自定义');
      expect(custom.keyframes, hasLength(1));
      expect(
        (await fixture.database.controllerDao.getFavoriteSlotsByChannel(
          'swing',
        )).single.waveformId,
        81,
      );
      for (final table in ['waveforms', 'favorite_slots']) {
        final sql = (await fixture.database
                .customSelect(
                  "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = ?",
                  variables: [Variable.withString(table)],
                )
                .getSingle())
            .read<String>('sql')
            .toUpperCase()
            .replaceAll(RegExp(r'\s+'), '');
        expect(sql, contains("CHECK(CHANNELIN('SWING','VIBRATION'))"));
      }
      await expectLater(
        fixture.database.customStatement('''
          INSERT INTO waveforms (name, channel, kind, is_built_in, created_at, updated_at)
          VALUES ('不支持频道', 'unknown', 'custom', 0, 1, 2)
        '''),
        throwsA(isA<SqliteException>()),
      );
      await expectLater(
        fixture.database.customStatement('''
          INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
          VALUES ('unknown', 0, 0, 81)
        '''),
        throwsA(isA<SqliteException>()),
      );
    });

    test('rebuilds-when-only-favorite-slot-channel-check-is-missing', () async {
      final fixture = await _createV13ControllerFixture((legacy) {
        _createCurrentControllerTables(
          legacy,
          includeWaveformChannelCheck: true,
        );
        legacy.execute('''
          INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at)
          VALUES (82, '保留摇摆', 'swing', 'custom', 0, 1, 2)
        ''');
        legacy.execute('''
          INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
          VALUES ('swing', 0, 0, 82)
        ''');
      });

      expect(
        (await fixture.database.controllerDao.getFavoriteSlotsByChannel(
          'swing',
        )).single.waveformId,
        82,
      );
      final favoriteSlotsSql = (await fixture.database
              .customSelect(
                "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'favorite_slots'",
              )
              .getSingle())
          .read<String>('sql')
          .toUpperCase()
          .replaceAll(RegExp(r'\s+'), '');
      expect(
        favoriteSlotsSql,
        contains("CHECK(CHANNELIN('SWING','VIBRATION'))"),
      );
    });

    test('rebuilds-when-only-waveform-channel-check-is-missing', () async {
      final fixture = await _createV13ControllerFixture((legacy) {
        _createCurrentControllerTables(
          legacy,
          includeFavoriteSlotsChannelCheck: true,
        );
        legacy.execute('''
          INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at)
          VALUES (83, '保留震动', 'vibration', 'custom', 0, 1, 2)
        ''');
        legacy.execute('''
          INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
          VALUES ('vibration', 0, 0, 83)
        ''');
      });

      expect(
        (await fixture.database.controllerDao.getFavoriteSlotsByChannel(
          'vibration',
        )).single.waveformId,
        83,
      );
      final waveformsSql = (await fixture.database
              .customSelect(
                "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'waveforms'",
              )
              .getSingle())
          .read<String>('sql')
          .toUpperCase()
          .replaceAll(RegExp(r'\s+'), '');
      expect(waveformsSql, contains("CHECK(CHANNELIN('SWING','VIBRATION'))"));
    });

    test(
      'cleans-unsupported-channel-data-with-compatible-check-constraints',
      () async {
        final fixture = await _createV13ControllerFixture((legacy) {
          _createCurrentControllerTables(
            legacy,
            includeWaveformChannelCheck: true,
            includeFavoriteSlotsChannelCheck: true,
          );
          legacy.execute('PRAGMA ignore_check_constraints = ON');
          legacy.execute('''
          INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at)
          VALUES (84, '保留摇摆', 'swing', 'custom', 0, 1, 2),
                 (85, '绕过约束的未知频道', 'unknown', 'custom', 0, 1, 2)
        ''');
          legacy.execute('''
          INSERT INTO waveform_keyframes (waveform_id, time_ms, value)
          VALUES (85, 100, 20)
        ''');
          legacy.execute('''
          INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
          VALUES ('swing', 0, 1, 84), ('unknown', 0, 0, 85)
        ''');
          legacy.execute('PRAGMA ignore_check_constraints = OFF');
        });

        expect(
          await fixture.database
              .customSelect("SELECT 1 FROM waveforms WHERE name = '绕过约束的未知频道'")
              .get(),
          isEmpty,
        );
        expect(
          await fixture.database.controllerDao.getFavoriteSlotsByChannel(
            'swing',
          ),
          [
            isA<dynamic>()
                .having((slot) => slot.page, 'page', 0)
                .having((slot) => slot.slotIndex, 'slot index', 0)
                .having((slot) => slot.waveformId, 'waveform id', 84),
          ],
        );
      },
    );

    test(
      'cleans-unsupported-slot-channel-pointing-to-supported-waveform',
      () async {
        final fixture = await _createV13ControllerFixture((legacy) {
          _createCurrentControllerTables(
            legacy,
            includeWaveformChannelCheck: true,
            includeFavoriteSlotsChannelCheck: true,
          );
          legacy.execute('''
            INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at)
            VALUES (86, '保留摇摆', 'swing', 'custom', 0, 1, 2)
          ''');
          legacy.execute('PRAGMA ignore_check_constraints = ON');
          legacy.execute('''
            INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
            VALUES ('unknown', 0, 0, 86), ('swing', 0, 1, 86)
          ''');
          legacy.execute('PRAGMA ignore_check_constraints = OFF');
        });

        expect(
          await fixture.database.controllerDao.getFavoriteSlotsByChannel(
            'swing',
          ),
          [
            isA<dynamic>()
                .having((slot) => slot.page, 'page', 0)
                .having((slot) => slot.slotIndex, 'slot index', 0)
                .having((slot) => slot.waveformId, 'waveform id', 86),
          ],
        );
        expect(
          await fixture.database
              .customSelect(
                "SELECT 1 FROM favorite_slots WHERE channel = 'unknown'",
              )
              .get(),
          isEmpty,
        );
      },
    );

    test(
      'rebuilds-check-only-schema-and-normalizes-contradictory-built-in-row',
      () async {
        final fixture = await _createRawV13ControllerFixture((legacy) {
          _createCurrentControllerTables(legacy);
          legacy.execute('''
          INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at)
          VALUES (87, '回滚摇摆', 'swing', 'custom', 2, 1, 2)
        ''');
          legacy.execute('''
          INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
          VALUES ('swing', 0, 0, 87)
        ''');
        });
        final recovered = AppDatabase(NativeDatabase(fixture.databaseFile));
        addTearDown(recovered.close);
        await recovered.customSelect('SELECT 1').get();
        expect(await _schemaVersion(fixture.databaseFile), 15);
        expect(
          await recovered.controllerDao.getWaveformById(87),
          isNotNull,
          reason: '明确标为 custom 的历史行应保留，并由迁移统一修正身份字段',
        );
        final normalized = await recovered.controllerDao.getWaveformById(87);
        expect(normalized!.waveform.kind, 'custom');
        expect(normalized.waveform.isBuiltIn, isFalse);
      },
    );

    test('rebuilds-extra-restrictive-channel-check', () async {
      final fixture = await _createV13ControllerFixture((legacy) {
        _createCurrentControllerTables(
          legacy,
          includeWaveformChannelCheck: true,
          includeFavoriteSlotsChannelCheck: true,
          additionalWaveformChannelConstraint: " CHECK (channel = 'swing')",
        );
      });

      await fixture.database.customStatement('''
        INSERT INTO waveforms (
          waveform_key, name, channel, kind, is_built_in, created_at, updated_at
        ) VALUES ('custom:extra-restrictive-channel', '应可写入震动', 'vibration',
          'custom', 0, 1, 2)
      ''');
    });

    test(
      'rebuilds-missing-keyframe-value-check-and-discards-invalid-frames',
      () async {
        final fixture = await _createV13ControllerFixture((legacy) {
          _createCurrentControllerTables(
            legacy,
            includeWaveformChannelCheck: true,
            includeFavoriteSlotsChannelCheck: true,
          );
          legacy.execute('''
          INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at)
          VALUES (90, '保留波形', 'swing', 'custom', 0, 1, 2)
        ''');
          legacy.execute('''
          INSERT INTO waveform_keyframes (waveform_id, time_ms, value)
          VALUES (90, 100, 50), (90, 200, -1), (90, 300, 101)
        ''');
        });

        final rows =
            await fixture.database
                .customSelect(
                  'SELECT time_ms, value FROM waveform_keyframes WHERE waveform_id = 90',
                )
                .get();
        expect(rows, [
          isA<QueryRow>()
              .having((row) => row.read<int>('time_ms'), 'time', 100)
              .having((row) => row.read<int>('value'), 'value', 50),
        ]);
      },
    );

    test('rebuilds-extra-restrictive-favorite-slot-channel-check', () async {
      final fixture = await _createV13ControllerFixture((legacy) {
        _createCurrentControllerTables(
          legacy,
          includeWaveformChannelCheck: true,
          includeFavoriteSlotsChannelCheck: true,
          additionalFavoriteSlotsChannelConstraint:
              " CHECK (channel = 'swing')",
        );
        legacy.execute('''
          INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at)
          VALUES (88, '震动波形', 'vibration', 'custom', 0, 1, 2)
        ''');
      });

      await fixture.database.customStatement('''
        INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
        VALUES ('vibration', 0, 0, 88)
      ''');
    });

    test('rebuilds-when-channel-check-only-appears-in-comment', () async {
      final fixture = await _createV13ControllerFixture((legacy) {
        _createCurrentControllerTables(
          legacy,
          includeWaveformChannelCheck: true,
          additionalFavoriteSlotsChannelConstraint:
              " /* CHECK (channel IN ('swing', 'vibration')) */",
        );
        legacy.execute('''
          INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at)
          VALUES (89, '摇摆波形', 'swing', 'custom', 0, 1, 2)
        ''');
      });

      await expectLater(
        fixture.database.customStatement('''
          INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
          VALUES ('unknown', 0, 0, 89)
        '''),
        throwsA(isA<SqliteException>()),
        reason: 'SQL 注释中的 CHECK 不是实际约束，迁移必须重建 favorite_slots',
      );
    });

    test(
      'cleans-invalid-keyframe-values-with-compatible-check-constraint',
      () async {
        final fixture = await _createV13ControllerFixture((legacy) {
          _createCurrentControllerTables(
            legacy,
            includeWaveformChannelCheck: true,
            includeFavoriteSlotsChannelCheck: true,
            includeKeyframeValueCheck: true,
          );
          legacy.execute('''
          INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at)
          VALUES (91, '保留波形', 'swing', 'custom', 0, 1, 2)
        ''');
          legacy.execute('PRAGMA ignore_check_constraints = ON');
          legacy.execute('''
          INSERT INTO waveform_keyframes (waveform_id, time_ms, value)
          VALUES (91, 100, 0), (91, 200, -1), (91, 300, 100), (91, 400, 101)
        ''');
          legacy.execute('PRAGMA ignore_check_constraints = OFF');
        });

        final rows =
            await fixture.database
                .customSelect(
                  'SELECT time_ms, value FROM waveform_keyframes '
                  'WHERE waveform_id = 91 ORDER BY time_ms',
                )
                .get();
        expect(
          rows.map((row) => (row.read<int>('time_ms'), row.read<int>('value'))),
          [(100, 0), (300, 100)],
          reason: '结构兼容时也必须清除通过外部写库绕过的硬件越界强度',
        );
      },
    );

    test('rebuilds-extra-restrictive-keyframe-value-check', () async {
      final fixture = await _createV13ControllerFixture((legacy) {
        _createCurrentControllerTables(
          legacy,
          includeWaveformChannelCheck: true,
          includeFavoriteSlotsChannelCheck: true,
          includeKeyframeValueCheck: true,
          additionalKeyframeValueConstraint: ' CHECK (value <= 80)',
        );
        legacy.execute('''
          INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at)
          VALUES (92, '保留波形', 'swing', 'custom', 0, 1, 2)
        ''');
      });

      await fixture.database.customStatement('''
        INSERT INTO waveform_keyframes (waveform_id, time_ms, value)
        VALUES (92, 100, 100)
      ''');
    });

    test('accepts-quoted-equivalent-channel-check-constraints', () async {
      final fixture = await _createV13ControllerFixture((legacy) {
        _createCurrentControllerTables(
          legacy,
          includeKeyframeValueCheck: true,
          includeWaveformKindCheck: true,
          additionalWaveformChannelConstraint:
              " CHECK ([channel] IN ('swing', 'vibration'))",
          additionalFavoriteSlotsChannelConstraint:
              ' CHECK ("channel" IN (\'swing\', \'vibration\'))',
        );
      });

      final sqlRows =
          await fixture.database
              .customSelect(
                "SELECT name, sql FROM sqlite_master WHERE type = 'table' "
                "AND name IN ('waveforms', 'favorite_slots') ORDER BY name",
              )
              .get();
      expect(
        sqlRows.map((row) => row.read<String>('sql')),
        everyElement(contains("CHECK (channel IN ('swing', 'vibration'))")),
        reason: 'v15 统一重建为最终约束，不保留历史 SQL 的引号形式',
      );
      _expectCompletedV15Schema(fixture.databaseFile);
    });
  });

  group('core.database.migration.v12-to-v15', () {
    test('normalizes-unsupported-waveform-kind-to-custom', () async {
      final fixture = await _createV12ControllerFixture((legacy) {
        _createCurrentControllerTables(
          legacy,
          includeWaveformChannelCheck: true,
          includeWaveformKindCheck: true,
          includeFavoriteSlotsChannelCheck: true,
          includeKeyframeValueCheck: true,
        );
        legacy.execute('PRAGMA ignore_check_constraints = ON');
        legacy.execute('''
          INSERT INTO waveforms (
            id, name, channel, kind, official_key, content_revision,
            is_built_in, created_at, updated_at
          ) VALUES (161, '异常分类波形', 'swing', 'legacy-kind', 'occupied.key', 7, 1, 1, 2)
        ''');
        legacy.execute('PRAGMA ignore_check_constraints = OFF');
      });

      final row =
          await fixture.database.customSelect('''
                SELECT kind, official_key, content_revision, is_built_in
                FROM waveforms WHERE id = 161
              ''').getSingle();
      expect(row.read<String>('kind'), 'custom');
      expect(row.readNullable<String>('official_key'), isNull);
      expect(row.readNullable<int>('content_revision'), isNull);
      expect(row.read<int>('is_built_in'), 0);
      await expectLater(
        fixture.database.customStatement('''
          INSERT INTO waveforms (name, channel, kind, is_built_in, created_at, updated_at)
          VALUES ('仍然不支持的分类', 'swing', 'legacy-kind', 0, 1, 2)
        '''),
        throwsA(isA<SqliteException>()),
      );
    });

    test(
      'rebuilds-missing-kind-check-and-normalizes-unsupported-kind',
      () async {
        final fixture = await _createV12ControllerFixture((legacy) {
          _createCurrentControllerTables(
            legacy,
            includeWaveformChannelCheck: true,
            includeFavoriteSlotsChannelCheck: true,
            includeKeyframeValueCheck: true,
          );
          legacy.execute('''
          INSERT INTO waveforms (
            id, name, channel, kind, official_key, content_revision,
            is_built_in, created_at, updated_at
          ) VALUES (162, '缺少约束的异常分类', 'vibration', 'legacy-kind', 'occupied.key', 8, 1, 1, 2)
        ''');
        });

        final row =
            await fixture.database.customSelect('''
                SELECT kind, official_key, content_revision, is_built_in
                FROM waveforms WHERE id = 162
              ''').getSingle();
        expect(row.read<String>('kind'), 'custom');
        expect(row.readNullable<String>('official_key'), isNull);
        expect(row.readNullable<int>('content_revision'), isNull);
        expect(row.read<int>('is_built_in'), 0);
      },
    );

    test('removes-unsupported-channel-waveforms-and-dependent-rows', () async {
      final fixture = await _createV12ControllerFixture((legacy) {
        _createCurrentControllerTables(legacy);
        legacy.execute('''
          INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at)
          VALUES (151, '保留摇摆', 'swing', 'custom', 0, 1, 2),
                 (152, '未知频道', 'unknown', 'custom', 0, 1, 2)
        ''');
        legacy.execute('''
          INSERT INTO waveform_keyframes (waveform_id, time_ms, value)
          VALUES (151, 100, 10), (152, 100, 20)
        ''');
        legacy.execute('''
          INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
          VALUES ('swing', 0, 1, 151), ('unknown', 0, 0, 152),
                 ('swing', 0, 2, 152)
        ''');
      });

      expect(await _schemaVersion(fixture.databaseFile), 15);
      expect(
        await fixture.database.controllerDao.getWaveformById(151),
        isNotNull,
      );
      expect(
        await fixture.database
            .customSelect("SELECT 1 FROM waveforms WHERE name = '未知频道'")
            .get(),
        isEmpty,
      );
      expect(
        await fixture.database
            .customSelect('SELECT waveform_id FROM waveform_keyframes')
            .get(),
        contains(
          isA<QueryRow>().having(
            (row) => row.read<int>('waveform_id'),
            'waveform id',
            151,
          ),
        ),
      );
      expect(
        await fixture.database
            .customSelect(
              'SELECT channel, page, slot_index, waveform_id '
              'FROM favorite_slots ORDER BY channel, page, slot_index',
            )
            .get(),
        contains(
          isA<QueryRow>()
              .having((row) => row.read<String>('channel'), 'channel', 'swing')
              .having((row) => row.read<int>('page'), 'page', 0)
              .having((row) => row.read<int>('slot_index'), 'slot index', 0)
              .having(
                (row) => row.read<int>('waveform_id'),
                'waveform id',
                151,
              ),
        ),
      );
    });

    test('compacts-sparse-favorite-slot-pages', () async {
      final fixture = await _createV12ControllerFixture((legacy) {
        _createCurrentControllerTables(legacy);
        legacy.execute('''
          INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at)
          VALUES (141, '摇摆一', 'swing', 'custom', 0, 1, 2),
                 (142, '摇摆二', 'swing', 'custom', 0, 1, 2),
                 (143, '摇摆三', 'swing', 'custom', 0, 1, 2),
                 (144, '震动一', 'vibration', 'custom', 0, 1, 2)
        ''');
        legacy.execute('''
          INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
          VALUES ('swing', 0, 0, 141), ('swing', 0, 2, 142),
                 ('swing', 0, 3, 143), ('vibration', 2, 3, 144)
        ''');
      });
      final repository = ControllerRepositoryImpl(
        fixture.database.controllerDao,
        fixture.database.userDao,
      );

      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        [
          isA<dynamic>()
              .having((slot) => slot.page, 'page', 0)
              .having((slot) => slot.index, 'index', 0)
              .having((slot) => slot.waveformId, 'waveform id', 141),
          isA<dynamic>()
              .having((slot) => slot.page, 'page', 0)
              .having((slot) => slot.index, 'index', 1)
              .having((slot) => slot.waveformId, 'waveform id', 142),
          isA<dynamic>()
              .having((slot) => slot.page, 'page', 0)
              .having((slot) => slot.index, 'index', 2)
              .having((slot) => slot.waveformId, 'waveform id', 143),
        ],
      );
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
        [
          isA<dynamic>()
              .having((slot) => slot.page, 'page', 2)
              .having((slot) => slot.index, 'index', 0)
              .having((slot) => slot.waveformId, 'waveform id', 144),
        ],
      );
    });

    test('cleans-invalid-favorite-slots-and-compacts-pages', () async {
      final fixture = await _createV12ControllerFixture((legacy) {
        legacy.execute('PRAGMA foreign_keys = OFF');
        _createCurrentControllerTables(legacy);
        legacy.execute('''
          INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at)
          VALUES (131, '摇摆自定义一', 'swing', 'custom', 0, 1, 2),
                 (132, '摇摆自定义二', 'swing', 'custom', 0, 1, 2),
                 (133, '另一页自定义', 'swing', 'custom', 0, 1, 2),
                 (134, '越界槽位自定义', 'swing', 'custom', 0, 1, 2)
        ''');
        legacy.execute('''
          INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
          VALUES ('vibration', 0, 0, 131), ('swing', 0, 1, 131),
                 ('swing', 0, 2, 999), ('swing', 0, 3, 132),
                 ('swing', 1, 2, 133), ('swing', 0, 4, 134),
                 ('swing', 3, 0, 134)
        ''');
        legacy.execute('PRAGMA foreign_keys = ON');
      });
      final repository = ControllerRepositoryImpl(
        fixture.database.controllerDao,
        fixture.database.userDao,
      );

      expect(await _schemaVersion(fixture.databaseFile), 15);
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.swing),
        [
          isA<dynamic>()
              .having((slot) => slot.page, 'page', 0)
              .having((slot) => slot.index, 'index', 0)
              .having((slot) => slot.waveformId, 'waveform id', 131),
          isA<dynamic>()
              .having((slot) => slot.page, 'page', 0)
              .having((slot) => slot.index, 'index', 1)
              .having((slot) => slot.waveformId, 'waveform id', 132),
          isA<dynamic>()
              .having((slot) => slot.page, 'page', 1)
              .having((slot) => slot.index, 'index', 0)
              .having((slot) => slot.waveformId, 'waveform id', 133),
        ],
      );
      expect(
        await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
        isEmpty,
      );
      expect(
        await fixture.database
            .customSelect(
              'SELECT 1 FROM favorite_slots '
              'WHERE page < 0 OR page >= 3 OR slot_index < 0 OR slot_index >= 4',
            )
            .get(),
        isEmpty,
      );
      await repository.initializeOfficialCatalog();
      expect(await repository.getAllFavoriteSlots(), isNotEmpty);
    });

    test('rebuild-failure-rolls-back-and-retries', () async {
      final fixture = await _createDuplicateCustomIdV13Fixture(
        schemaVersion: 12,
      );
      final failedUpgrade = AppDatabase(NativeDatabase(fixture.databaseFile));
      try {
        await expectLater(
          failedUpgrade.customSelect('SELECT 1').get(),
          throwsA(isA<SqliteException>()),
        );
      } finally {
        await failedUpgrade.close();
      }

      expect(await _schemaVersion(fixture.databaseFile), 12);
      expect(_rawRowCount(fixture.databaseFile, 'waveforms'), 2);

      final legacy = sqlite3.open(fixture.databaseFile.path);
      try {
        legacy.execute("DELETE FROM waveforms WHERE name = '重复自定义二'");
      } finally {
        legacy.dispose();
      }

      final recovered = AppDatabase(NativeDatabase(fixture.databaseFile));
      addTearDown(recovered.close);
      await recovered.customSelect('SELECT 1').get();
      expect(await _schemaVersion(fixture.databaseFile), 15);
      expect(await recovered.controllerDao.getWaveformById(101), isNotNull);
    });
  });
}

Future<_V8Fixture> _createV15GlobalWaveformKeyFixture() async {
  configureSqliteForTests();
  final resources = TestResources();
  addTearDown(resources.dispose);
  final directory = await resources.temporaryDirectory(
    'omao-v15-waveform-key-',
  );
  final databaseFile = File('${directory.path}/app.db');
  final legacy = sqlite3.open(databaseFile.path);
  try {
    legacy.execute('PRAGMA user_version = 15');
    legacy.execute('''
      CREATE TABLE waveforms (
        id INTEGER NOT NULL PRIMARY KEY,
        configuration_scope TEXT NOT NULL DEFAULT 'omao_one',
        waveform_key TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL,
        channel TEXT NOT NULL,
        duration_ms INTEGER NOT NULL,
        signal_interval_ms INTEGER NOT NULL,
        signal_delay_ms INTEGER NOT NULL,
        kind TEXT NOT NULL,
        official_key TEXT,
        content_revision INTEGER,
        is_built_in INTEGER NOT NULL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    legacy.execute('''
      INSERT INTO waveforms VALUES (
        1, 'omao_one', 'official.vibration.1', 'ONE 官方震动', 'vibration',
        1000, 200, 0, 'official', 'official.vibration.1', 1, 1, 1, 1
      )
    ''');
    legacy.execute('''
      CREATE TABLE waveform_keyframes (
        id INTEGER NOT NULL PRIMARY KEY,
        waveform_id INTEGER NOT NULL REFERENCES waveforms(id),
        time_ms INTEGER NOT NULL,
        value INTEGER NOT NULL,
        UNIQUE (waveform_id, time_ms)
      )
    ''');
    legacy.execute('''
      INSERT INTO waveform_keyframes VALUES (1, 1, 250, 80)
    ''');
    legacy.execute('''
      CREATE TABLE favorite_slots (
        id INTEGER NOT NULL PRIMARY KEY,
        configuration_scope TEXT NOT NULL DEFAULT 'omao_one',
        channel TEXT NOT NULL,
        page INTEGER NOT NULL,
        slot_index INTEGER NOT NULL,
        waveform_id INTEGER NOT NULL REFERENCES waveforms(id),
        UNIQUE (configuration_scope, channel, page, slot_index),
        UNIQUE (waveform_id)
      )
    ''');
    legacy.execute('''
      INSERT INTO favorite_slots VALUES (1, 'omao_one', 'vibration', 0, 0, 1)
    ''');
  } finally {
    legacy.dispose();
  }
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

/// Builds the minimum faithful schema for each historical migration boundary.
///
/// v1-v5 controller records are intentionally not asserted after upgrade: the
/// documented v5->v6 migration recreates that data model. v6-v7 use the
/// single-channel waveform shape that the migration preserves into v8+.
Future<_V8Fixture> _createLegacyV1ToV7Fixture(int version) async {
  assert(version >= 1 && version <= 7);
  configureSqliteForTests();
  final resources = TestResources();
  addTearDown(resources.dispose);
  final directory = await resources.temporaryDirectory('omao-v$version-');
  final databaseFile = File('${directory.path}/app.db');
  final legacy = sqlite3.open(databaseFile.path);
  try {
    legacy.execute('PRAGMA foreign_keys = ON');
    legacy.execute('PRAGMA user_version = $version');
    _createLegacyControllerSchema(legacy, version);
    _createLegacyDeviceBindingsTable(legacy);
    _createLegacyAudioEntriesSchema(legacy);
    if (version >= 2) {
      _createLegacyUsageLogsSchema(legacy);
    }
    if (version >= 3) {
      _createLegacyMessagesSchema(legacy);
    }
    if (version >= 4) {
      _createLegacyScriptFilesSchema(legacy);
    }
  } finally {
    legacy.dispose();
  }

  final database = resources.own(
    AppDatabase(NativeDatabase(databaseFile)),
    (database) => database.close(),
  );
  await database.customSelect('SELECT 1').get();
  return _V8Fixture(resources, databaseFile, database);
}

void _createLegacyControllerSchema(Database database, int version) {
  if (version < 6) {
    database.execute('''
      CREATE TABLE waveforms (
        id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL
      )
    ''');
    database.execute('''
      CREATE TABLE waveform_keyframes (
        id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
        waveform_id INTEGER NOT NULL REFERENCES waveforms (id),
        time_ms INTEGER NOT NULL,
        value INTEGER NOT NULL
      )
    ''');
    return;
  }

  database.execute('''
    CREATE TABLE waveforms (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      channel TEXT NOT NULL,
      duration_ms INTEGER NOT NULL DEFAULT 8000,
      signal_interval_ms INTEGER NOT NULL DEFAULT 200,
      signal_delay_ms INTEGER NOT NULL DEFAULT 0,
      is_built_in INTEGER NOT NULL DEFAULT 1,
      created_at INTEGER NOT NULL DEFAULT (strftime('%s', 'now')),
      updated_at INTEGER NOT NULL DEFAULT (strftime('%s', 'now'))
    )
  ''');
  database.execute('''
    CREATE TABLE waveform_keyframes (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      waveform_id INTEGER NOT NULL REFERENCES waveforms (id),
      time_ms INTEGER NOT NULL,
      value INTEGER NOT NULL,
      UNIQUE (waveform_id, time_ms)
    )
  ''');
  database.execute('''
    CREATE TABLE favorite_slots (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      channel TEXT NOT NULL,
      page INTEGER NOT NULL,
      slot_index INTEGER NOT NULL,
      waveform_id INTEGER NOT NULL REFERENCES waveforms (id),
      UNIQUE (channel, page, slot_index)
    )
  ''');
  database.execute('''
    INSERT INTO waveforms (
      id, name, channel, duration_ms, signal_interval_ms, signal_delay_ms,
      is_built_in, created_at, updated_at
    ) VALUES (1, '历史摇摆', 'swing', 2000, 200, 0, 1, 0, 0)
  ''');
  database.execute('''
    INSERT INTO waveform_keyframes (waveform_id, time_ms, value)
    VALUES (1, 0, 50)
  ''');
  database.execute('''
    INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
    VALUES ('swing', 0, 0, 1)
  ''');
  database.execute('''
    INSERT INTO waveforms (
      id, name, channel, duration_ms, signal_interval_ms, signal_delay_ms,
      is_built_in, created_at, updated_at
    ) VALUES (2, '羽毛轻扫', 'swing', 2000, 200, 0, 1, 0, 0)
  ''');
  database.execute('''
    INSERT INTO waveform_keyframes (waveform_id, time_ms, value)
    VALUES (2, 0, 99)
  ''');
  database.execute('''
    INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
    VALUES ('swing', 0, 2, 2)
  ''');
}

void _createLegacyAudioEntriesSchema(Database database) {
  database.execute('''
    CREATE TABLE audio_entries (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT
    )
  ''');
}

void _createLegacyUsageLogsSchema(Database database) {
  database.execute('''
    CREATE TABLE usage_logs (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      start_time INTEGER NOT NULL,
      signal_mode TEXT NOT NULL,
      waveform_id INTEGER NOT NULL,
      intensity_level INTEGER NOT NULL,
      duration_ms INTEGER NOT NULL,
      device_model TEXT,
      device_serial TEXT,
      is_synced INTEGER NOT NULL DEFAULT 0
    )
  ''');
}

void _createLegacyMessagesSchema(Database database) {
  database.execute('''
    CREATE TABLE messages (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      body TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      is_read INTEGER NOT NULL DEFAULT 0
    )
  ''');
}

void _createLegacyScriptFilesSchema(Database database) {
  database.execute('''
    CREATE TABLE script_files (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT
    )
  ''');
}

void _createLegacyDeviceBindingsTable(Database database) {
  database.execute('''
    CREATE TABLE device_bindings (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      device_id TEXT NOT NULL,
      device_name TEXT NOT NULL,
      bound_at INTEGER NOT NULL,
      is_active INTEGER NOT NULL DEFAULT 1
    )
  ''');
}

Future<_V8Fixture> _createV8Fixture({
  bool residualControllerTrigger = false,
}) async {
  configureSqliteForTests();
  final resources = TestResources();
  addTearDown(resources.dispose);
  final directory = await resources.temporaryDirectory('omao-v8-');
  final databaseFile = File('${directory.path}/app.db');
  _createV8SchemaAndRecords(
    databaseFile,
    residualControllerTrigger: residualControllerTrigger,
  );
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

Future<_V8Fixture> _createBrokenV12ControllerSchemaFixture() async {
  return _createV12ControllerFixture((legacy) {
    legacy.execute('''
      CREATE TABLE waveforms (
        id INTEGER NOT NULL PRIMARY KEY,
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
        id INTEGER NOT NULL PRIMARY KEY,
        waveform_id INTEGER NOT NULL REFERENCES waveforms(id),
        time_ms INTEGER NOT NULL,
        value INTEGER NOT NULL,
        UNIQUE (waveform_id, time_ms)
      )
    ''');
    legacy.execute('''
      INSERT INTO waveforms (
        id, name, channel, is_built_in, created_at, updated_at
      ) VALUES (41, '羽毛轻扫', 'swing', 0, 1, 2)
    ''');
    legacy.execute('''
      INSERT INTO waveform_keyframes (id, waveform_id, time_ms, value)
      VALUES (1, 41, 1000, 50)
    ''');
    legacy.execute(
      'CREATE UNIQUE INDEX legacy_global_waveform_name '
      'ON waveforms(channel, name)',
    );
    legacy.execute('''
      CREATE TRIGGER legacy_reject_waveform_insert
      BEFORE INSERT ON waveforms
      BEGIN
        SELECT RAISE(ABORT, 'legacy trigger');
      END
    ''');
  });
}

Future<_V8Fixture> _createBrokenV12ControllerIndexFixture() async {
  return _createV12ControllerFixture((legacy) {
    _createCurrentControllerTables(legacy);
    legacy.execute('''
      INSERT INTO waveforms (
        id, name, channel, kind, official_key, is_built_in, created_at, updated_at
      ) VALUES (51, '旧官方一', 'swing', 'official',
        'legacy.duplicate.official', 1, 1, 10)
    ''');
    legacy.execute('''
      INSERT INTO waveforms (
        id, name, channel, kind, official_key, is_built_in, created_at, updated_at
      ) VALUES (52, '旧官方二', 'swing', 'official',
        'legacy.duplicate.official', 1, 1, 20)
    ''');
    for (final id in [51, 52]) {
      legacy.execute(
        'INSERT INTO waveform_keyframes (waveform_id, time_ms, value) '
        'VALUES (?, 1000, 20)',
        [id],
      );
    }
    legacy.execute('''
      INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
      VALUES ('swing', 0, 0, 51), ('swing', 0, 1, 52)
    ''');
    legacy.execute(
      'CREATE INDEX waveforms_official_key_unique ON waveforms(name)',
    );
    legacy.execute('''
      CREATE TRIGGER legacy_reject_waveform_insert
      BEFORE INSERT ON waveforms
      BEGIN
        SELECT RAISE(ABORT, 'legacy trigger');
      END
    ''');
  });
}

Future<_V8Fixture> _createIncompatibleV12WaveformSchemaFixture() async {
  return _createV12ControllerFixture((legacy) {
    legacy.execute('''
      CREATE TABLE waveforms (
        id INTEGER NOT NULL PRIMARY KEY,
        name TEXT NOT NULL,
        channel TEXT NOT NULL,
        duration_ms INTEGER NOT NULL DEFAULT 8000,
        signal_interval_ms INTEGER NOT NULL DEFAULT 200,
        signal_delay_ms INTEGER NOT NULL DEFAULT 0,
        kind INTEGER NOT NULL DEFAULT 0,
        official_key TEXT,
        content_revision INTEGER,
        is_built_in INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        UNIQUE (channel, name)
      )
    ''');
    legacy.execute('''
      CREATE TABLE waveform_keyframes (
        id INTEGER NOT NULL PRIMARY KEY,
        waveform_id INTEGER NOT NULL REFERENCES waveforms(id),
        time_ms INTEGER NOT NULL,
        value INTEGER NOT NULL,
        UNIQUE (waveform_id, time_ms)
      )
    ''');
    legacy.execute('''
      CREATE TABLE favorite_slots (
        id INTEGER NOT NULL PRIMARY KEY,
        channel TEXT NOT NULL,
        page INTEGER NOT NULL,
        slot_index INTEGER NOT NULL,
        waveform_id INTEGER NOT NULL REFERENCES waveforms(id),
        UNIQUE (channel, page, slot_index)
      )
    ''');
    legacy.execute('''
      INSERT INTO waveforms (
        id, name, channel, kind, is_built_in, created_at, updated_at
      ) VALUES (61, '异常结构自定义', 'swing', 0, 0, 1, 2)
    ''');
    legacy.execute('''
      INSERT INTO waveform_keyframes (waveform_id, time_ms, value)
      VALUES (61, 1000, 50)
    ''');
    legacy.execute('''
      INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
      VALUES ('swing', 0, 0, 61)
    ''');
  });
}

Future<_V8Fixture> _createNonPrimaryWaveformIdV12Fixture() async {
  return _createV12ControllerFixture((legacy) {
    legacy.execute('PRAGMA foreign_keys = OFF');
    legacy.execute('''
      CREATE TABLE waveforms (
        id INTEGER NOT NULL,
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
    _createControllerChildTables(legacy);
    legacy.execute('''
      INSERT INTO waveforms (
        id, name, channel, kind, is_built_in, created_at, updated_at
      ) VALUES (71, '外键边界自定义', 'swing', 'custom', 0, 1, 2)
    ''');
    legacy.execute('''
      INSERT INTO waveform_keyframes (waveform_id, time_ms, value)
      VALUES (71, 1000, 50)
    ''');
    legacy.execute('PRAGMA foreign_keys = ON');
  }, schemaVersion: 13);
}

Future<_V8Fixture> _createCascadeForeignKeyV12Fixture() async {
  return _createV12ControllerFixture((legacy) {
    _createCurrentControllerTables(legacy, onDelete: 'CASCADE');
  }, schemaVersion: 13);
}

Future<_V8FailureFixture> _createDuplicateCustomIdV13Fixture({
  int schemaVersion = 13,
}) async {
  return _createRawV13ControllerFixture((legacy) {
    legacy.execute('PRAGMA foreign_keys = OFF');
    legacy.execute('''
      CREATE TABLE waveforms (
        id INTEGER NOT NULL,
        name TEXT NOT NULL,
        channel TEXT NOT NULL,
        kind TEXT NOT NULL DEFAULT 'official',
        is_built_in INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    legacy.execute("""
      INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at)
      VALUES (101, '重复自定义一', 'swing', 'custom', 0, 1, 2),
             (101, '重复自定义二', 'swing', 'custom', 0, 1, 2)
    """);
    legacy.execute('PRAGMA foreign_keys = ON');
  }, schemaVersion: schemaVersion);
}

Future<_V8Fixture> _createRecoverableCustomDataV13Fixture() async {
  return _createV13ControllerFixture((legacy) {
    legacy.execute('PRAGMA foreign_keys = OFF');
    _createCurrentControllerTables(legacy, includeChildForeignKeys: false);
    legacy.execute("""
      INSERT INTO waveforms (id, name, channel, kind, is_built_in, created_at, updated_at)
      VALUES (111, '有效自定义一', 'swing', 'custom', 0, 1, 2),
             (112, '有效自定义二', 'swing', 'custom', 0, 3, 4),
             (113, '非法频道自定义', 'unknown', 'custom', 0, 5, 6)
    """);
    legacy.execute('''
      INSERT INTO waveform_keyframes (waveform_id, time_ms, value)
      VALUES (111, 1000, 20), (112, 2000, 40), (999, 3000, 60)
    ''');
    legacy.execute('''
      INSERT INTO favorite_slots (channel, page, slot_index, waveform_id)
      VALUES ('swing', 0, 0, 111), ('swing', 0, 1, 112),
             ('swing', 3, 0, 111), ('vibration', 0, 0, 999)
    ''');
    legacy.execute('PRAGMA foreign_keys = ON');
  });
}

Future<_V8Fixture> _createV13ControllerFixture(
  void Function(Database database) createSchema,
) => _createV12ControllerFixture(createSchema, schemaVersion: 13);

Future<_V8FailureFixture> _createRawV13ControllerFixture(
  void Function(Database database) createSchema, {
  int schemaVersion = 13,
}) async {
  configureSqliteForTests();
  final resources = TestResources();
  addTearDown(resources.dispose);
  final directory = await resources.temporaryDirectory('omao-v13-controller-');
  final databaseFile = File('${directory.path}/app.db');
  final legacy = sqlite3.open(databaseFile.path);
  try {
    legacy.execute('PRAGMA foreign_keys = ON');
    legacy.execute('PRAGMA user_version = $schemaVersion');
    createSchema(legacy);
    _createLegacyDeviceBindingsTable(legacy);
  } finally {
    legacy.dispose();
  }
  return _V8FailureFixture(resources, databaseFile);
}

int _rawRowCount(File databaseFile, String table) {
  final database = sqlite3.open(databaseFile.path);
  try {
    return database
            .select('SELECT COUNT(*) AS count FROM $table')
            .single['count']
        as int;
  } finally {
    database.dispose();
  }
}

Future<_V8Fixture> _createV12ControllerFixture(
  void Function(Database database) createSchema, {
  int schemaVersion = 12,
}) async {
  configureSqliteForTests();
  final resources = TestResources();
  addTearDown(resources.dispose);
  final directory = await resources.temporaryDirectory('omao-v12-controller-');
  final databaseFile = File('${directory.path}/app.db');
  final legacy = sqlite3.open(databaseFile.path);
  try {
    legacy.execute('PRAGMA foreign_keys = ON');
    legacy.execute('PRAGMA user_version = $schemaVersion');
    createSchema(legacy);
  } finally {
    legacy.dispose();
  }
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

void _createCurrentControllerTables(
  Database database, {
  String onDelete = 'NO ACTION',
  String onUpdate = 'NO ACTION',
  String? favoriteSlotsOnDelete,
  bool includeChildForeignKeys = true,
  bool includeChildUniqueIndexes = true,
  String waveformKeyframesForeignKeyTarget = 'waveforms(id)',
  String favoriteSlotsForeignKeyTarget = 'waveforms(id)',
  bool includeWaveformChannelCheck = false,
  bool includeWaveformKindCheck = false,
  bool includeFavoriteSlotsChannelCheck = false,
  bool includeKeyframeValueCheck = false,
  String additionalKeyframeValueConstraint = '',
  String additionalWaveformChannelConstraint = '',
  String additionalFavoriteSlotsChannelConstraint = '',
}) {
  final waveformChannelCheck =
      includeWaveformChannelCheck
          ? " CHECK (channel IN ('swing', 'vibration'))"
          : '';
  final waveformKindCheck =
      includeWaveformKindCheck ? " CHECK (kind IN ('official', 'custom'))" : '';
  database.execute('''
    CREATE TABLE waveforms (
      id INTEGER NOT NULL PRIMARY KEY,
      name TEXT NOT NULL,
      channel TEXT NOT NULL$waveformChannelCheck$additionalWaveformChannelConstraint,
      duration_ms INTEGER NOT NULL DEFAULT 8000,
      signal_interval_ms INTEGER NOT NULL DEFAULT 200,
      signal_delay_ms INTEGER NOT NULL DEFAULT 0,
      kind TEXT NOT NULL DEFAULT 'official'$waveformKindCheck,
      official_key TEXT,
      content_revision INTEGER,
      is_built_in INTEGER NOT NULL DEFAULT 1,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    )
  ''');
  _createControllerChildTables(
    database,
    onDelete: onDelete,
    onUpdate: onUpdate,
    favoriteSlotsOnDelete: favoriteSlotsOnDelete,
    includeForeignKeys: includeChildForeignKeys,
    includeUniqueIndexes: includeChildUniqueIndexes,
    waveformKeyframesForeignKeyTarget: waveformKeyframesForeignKeyTarget,
    favoriteSlotsForeignKeyTarget: favoriteSlotsForeignKeyTarget,
    includeFavoriteSlotsChannelCheck: includeFavoriteSlotsChannelCheck,
    includeKeyframeValueCheck: includeKeyframeValueCheck,
    additionalKeyframeValueConstraint: additionalKeyframeValueConstraint,
    additionalFavoriteSlotsChannelConstraint:
        additionalFavoriteSlotsChannelConstraint,
  );
}

void _createControllerChildTables(
  Database database, {
  String onDelete = 'NO ACTION',
  String onUpdate = 'NO ACTION',
  String? favoriteSlotsOnDelete,
  bool includeForeignKeys = true,
  bool includeUniqueIndexes = true,
  String waveformKeyframesForeignKeyTarget = 'waveforms(id)',
  String favoriteSlotsForeignKeyTarget = 'waveforms(id)',
  bool includeFavoriteSlotsChannelCheck = false,
  bool includeKeyframeValueCheck = false,
  String additionalKeyframeValueConstraint = '',
  String additionalFavoriteSlotsChannelConstraint = '',
}) {
  final waveformKeyframeForeignKey =
      includeForeignKeys
          ? ' REFERENCES $waveformKeyframesForeignKeyTarget ON UPDATE $onUpdate ON DELETE $onDelete'
          : '';
  final favoriteSlotForeignKey =
      includeForeignKeys
          ? ' REFERENCES $favoriteSlotsForeignKeyTarget ON UPDATE $onUpdate ON DELETE ${favoriteSlotsOnDelete ?? onDelete}'
          : '';
  final waveformKeyframeUnique =
      includeUniqueIndexes ? ', UNIQUE (waveform_id, time_ms)' : '';
  final favoriteSlotUnique =
      includeUniqueIndexes ? ', UNIQUE (channel, page, slot_index)' : '';
  final favoriteSlotsChannelCheck =
      includeFavoriteSlotsChannelCheck
          ? " CHECK (channel IN ('swing', 'vibration'))"
          : '';
  final keyframeValueCheck =
      includeKeyframeValueCheck ? ' CHECK (value BETWEEN 0 AND 100)' : '';
  database.execute('''
    CREATE TABLE waveform_keyframes (
      id INTEGER NOT NULL PRIMARY KEY,
      waveform_id INTEGER NOT NULL$waveformKeyframeForeignKey,
      time_ms INTEGER NOT NULL,
      value INTEGER NOT NULL$keyframeValueCheck$additionalKeyframeValueConstraint$waveformKeyframeUnique
    )
  ''');
  database.execute('''
    CREATE TABLE favorite_slots (
      id INTEGER NOT NULL PRIMARY KEY,
      channel TEXT NOT NULL$favoriteSlotsChannelCheck$additionalFavoriteSlotsChannelConstraint,
      page INTEGER NOT NULL,
      slot_index INTEGER NOT NULL,
      waveform_id INTEGER NOT NULL$favoriteSlotForeignKey$favoriteSlotUnique
    )
  ''');
}

void _createPreV9CompatibleControllerTables(Database database) {
  database.execute('''
    CREATE TABLE waveforms (
      id INTEGER NOT NULL PRIMARY KEY,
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
  _createControllerChildTables(database);
}

Future<_V8FailureFixture> _createV8CleanupFailureFixture() async {
  configureSqliteForTests();
  final resources = TestResources();
  addTearDown(resources.dispose);
  final directory = await resources.temporaryDirectory('omao-v8-failure-');
  final databaseFile = File('${directory.path}/app.db');
  _createV8SchemaAndRecords(databaseFile);
  return _V8FailureFixture(resources, databaseFile);
}

Future<_V8Fixture> _createV8PartialV9Fixture({
  bool duplicateOfficialKey = false,
}) async {
  configureSqliteForTests();
  final resources = TestResources();
  addTearDown(resources.dispose);
  final directory = await resources.temporaryDirectory('omao-v8-partial-v9-');
  final databaseFile = File('${directory.path}/app.db');
  _createV8SchemaAndRecords(
    databaseFile,
    partialV9Schema: true,
    duplicatePartialOfficialKey: duplicateOfficialKey,
  );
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

Future<_V8FailureFixture> _createV8SchemaFailureFixture() async {
  configureSqliteForTests();
  final resources = TestResources();
  addTearDown(resources.dispose);
  final directory = await resources.temporaryDirectory('omao-v8-schema-');
  final databaseFile = File('${directory.path}/app.db');
  _createV8SchemaAndRecords(databaseFile, invalidV9Index: true);
  return _V8FailureFixture(resources, databaseFile);
}

void _createV8SchemaAndRecords(
  File databaseFile, {
  bool invalidV9Index = false,
  bool partialV9Schema = false,
  bool duplicatePartialOfficialKey = false,
  bool residualControllerTrigger = false,
}) {
  final legacy = sqlite3.open(databaseFile.path);
  try {
    legacy.execute('PRAGMA foreign_keys = ON');
    legacy.execute('PRAGMA user_version = 8');
    _createLegacyDeviceBindingsTable(legacy);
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
    if (partialV9Schema) {
      legacy.execute(
        "ALTER TABLE waveforms ADD COLUMN kind TEXT NOT NULL DEFAULT 'official'",
      );
      legacy.execute('ALTER TABLE waveforms ADD COLUMN official_key TEXT');
      legacy.execute(
        "UPDATE waveforms SET kind = 'custom' WHERE id = $_customWaveformId",
      );
      legacy.execute(
        "UPDATE waveforms SET official_key = 'legacy.partial.official' "
        'WHERE id = $_legacyOfficialId',
      );
      if (duplicatePartialOfficialKey) {
        legacy.execute(
          "UPDATE waveforms SET official_key = 'legacy.duplicate.official', "
          'updated_at = 10 WHERE id = $_legacyOfficialId',
        );
        legacy.execute(
          "UPDATE waveforms SET official_key = 'legacy.duplicate.official', "
          'updated_at = 20 WHERE id = $_correctSwingDeepSeaId',
        );
      }
    }
    if (invalidV9Index) {
      legacy.execute(
        'CREATE INDEX waveforms_official_key_unique ON waveforms(name)',
      );
    }
    if (residualControllerTrigger) {
      legacy.execute('''
        CREATE TRIGGER legacy_reject_waveform_insert
        BEFORE INSERT ON waveforms
        BEGIN
          SELECT RAISE(ABORT, 'legacy controller trigger');
        END
      ''');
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

Future<void> _expectOnlyScopeIntegrityTriggers(AppDatabase database) async {
  final names =
      (await database
              .customSelect(
                "SELECT name FROM sqlite_master WHERE type = 'trigger' ORDER BY name",
              )
              .get())
          .map((row) => row.read<String>('name'))
          .toList();
  expect(names, [
    'favorite_slots_scope_matches_waveform_insert',
    'favorite_slots_scope_matches_waveform_update',
    'waveforms_scope_matches_favorite_slots_update',
  ]);
}

Future<int> _schemaVersion(File databaseFile) async {
  final database = sqlite3.open(databaseFile.path);
  try {
    return database.select('PRAGMA user_version').single['user_version'] as int;
  } finally {
    database.dispose();
  }
}

class _V8FailureFixture {
  const _V8FailureFixture(this.resources, this.databaseFile);

  final TestResources resources;
  final File databaseFile;
}

bool _v8ColumnsAndRecordsAreUntouched(File databaseFile) {
  final database = sqlite3.open(databaseFile.path);
  try {
    final waveformColumns = database.select('PRAGMA table_info(waveforms)');
    final columnNames =
        waveformColumns.map((column) => column['name'] as String).toSet();
    return !columnNames.contains('kind') &&
        !columnNames.contains('official_key') &&
        !columnNames.contains('content_revision') &&
        database.select('SELECT id FROM waveforms').length == 7 &&
        database.select('SELECT waveform_id FROM waveform_keyframes').length ==
            8 &&
        database.select('SELECT waveform_id FROM favorite_slots').length == 7;
  } finally {
    database.dispose();
  }
}

void _expectCompletedV15Schema(File databaseFile) {
  final database = sqlite3.open(databaseFile.path);
  try {
    expect(database.select('PRAGMA user_version').single['user_version'], 15);
    final waveformColumns =
        database
            .select('PRAGMA table_info(waveforms)')
            .map((row) => row['name'])
            .toSet();
    expect(
      waveformColumns,
      containsAll(const [
        'waveform_key',
        'kind',
        'official_key',
        'content_revision',
      ]),
    );
    final waveformIndexes = database.select('PRAGMA index_list(waveforms)');
    expect(
      waveformIndexes.any((row) => row['unique'] == 1),
      isTrue,
      reason: 'waveform_key 必须有唯一索引',
    );
    final favoriteSql =
        database
                .select(
                  "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'favorite_slots'",
                )
                .single['sql']
            as String;
    expect(favoriteSql, contains('UNIQUE ("waveform_id")'));
    final deviceBindingColumns =
        database
            .select('PRAGMA table_info(device_bindings)')
            .map((row) => row['name'])
            .toSet();
    expect(
      deviceBindingColumns,
      containsAll(const [
        'device_id',
        'logical_device_id',
        'platform_device_id',
        'serial_number',
      ]),
    );
  } finally {
    database.dispose();
  }
}
