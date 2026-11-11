import 'package:drift/drift.dart';
import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:uuid/uuid.dart';

import '../../features/controller/data/generated/controller_official_catalog_migration_index.dart';
import '../logging/app_logger.dart';
import '../storage/user_storage_service.dart';
import 'tables/resonance_tables.dart';
import 'tables/controller_tables.dart';
import 'tables/story_tables.dart';
import 'tables/user_tables.dart';
import 'tables/message_tables.dart';
import 'daos/resonance_dao.dart';
import 'daos/controller_dao.dart';
import 'daos/story_dao.dart';
import 'daos/user_dao.dart';
import 'daos/message_dao.dart';

part 'app_database.g.dart';

@DriftDatabase(
  tables: [
    // Resonance
    AudioEntries,
    AudioCollections,
    EntryCollectionCrossRef,
    Playlists,
    PlaylistItems,
    Subtitles,
    SignalFiles,
    ScriptFiles,
    // Controller
    Waveforms,
    WaveformKeyframes,
    FavoriteSlots,
    UsageLogs,
    WaveformConfigSyncStates,
    OfficialCatalogState,
    // Story
    StoryProgresses,
    StoryCheckpoints,
    // User
    UserPreferences,
    DeviceBindings,
    ControllerProductHistories,
    CachedPermissions,
    // Message
    Messages,
  ],
  daos: [ResonanceDao, ControllerDao, StoryDao, UserDao, MessageDao],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  @override
  int get schemaVersion => 15;

  @override
  MigrationStrategy get migration {
    return MigrationStrategy(
      beforeOpen: (details) async {
        await customStatement('PRAGMA foreign_keys = ON');
        // Some development builds stamped user databases as v15 before the
        // product-history table was included. `onUpgrade` is skipped when the
        // stored version is already 15, so repair this independent empty
        // table on open instead of leaving ControllerEntryScreen unusable.
        await _ensureControllerProductHistoryTable();
        // The same prematurely-stamped builds may also have the pre-v15
        // DeviceBindings shape. A connection becomes ready before the feature
        // persists its binding, so a missing identity column used to surface
        // as a generic connection failure and disconnect an otherwise healthy
        // BLE link.
        await _ensureV15DeviceBindingSchema();
        // Pre-release v15 development databases can lack the scope columns.
        await _ensureControllerConfigurationScopeColumns();
        await _ensureFavoriteSlotScopeTriggers();
        if (await _tableExists('device_bindings')) {
          await _normalizeDeviceBindingLogicalIdentities();
          await _ensureDeviceBindingLogicalDeviceUniqueIndex();
        }
      },
      onCreate: (m) async {
        await m.createAll();
        await _ensureDeviceBindingLogicalDeviceUniqueIndex();
      },
      onUpgrade: (m, from, to) async {
        // A user may jump across multiple schema versions in one launch. Keep
        // every schema change atomic: on failure, no newly-added structure is
        // left behind. Schema preflight makes retries safe if an older build
        // had already left a compatible subset of the v9 columns in place.
        await transaction(() async {
          await _dropUnexpectedControllerTriggers();
          // v1 → v2: 统一波形表，新增常用槽位和使用日志
          if (from < 2) {
            await m.createTable(favoriteSlots);
            await m.createTable(usageLogs);
          }
          // v2 → v3: 新增消息表
          if (from < 3) {
            await m.createTable(messages);
          }
          // v3 → v4: 新增台本文件表
          if (from < 4) {
            await m.createTable(scriptFiles);
          }
          // v4 → v5: 消息表新增服务端消息 ID，用于远端同步去重
          if (from >= 3 && from < 5) {
            await m.addColumn(messages, messages.serverId);
          }
          // v5 → v6: 控制器波形切分为单通道模型，并把蓝牙时序配置提升到波形主表
          if (from < 6) {
            await customStatement('PRAGMA foreign_keys = OFF');
            await customStatement('DROP TABLE IF EXISTS favorite_slots');
            await customStatement('DROP TABLE IF EXISTS waveform_keyframes');
            await customStatement('DROP TABLE IF EXISTS waveforms');
            await customStatement('PRAGMA foreign_keys = ON');
            await m.createTable(waveforms);
            await m.createTable(waveformKeyframes);
            await m.createTable(favoriteSlots);
          }
          // v6 → v7: 音频条目新增专辑字段，保留原文件名作为 title
          if (from < 7) {
            await m.addColumn(audioEntries, audioEntries.album);
          }
          if (from >= 2 && from < 8) {
            await customStatement(
              'ALTER TABLE usage_logs RENAME TO usage_logs_old',
            );
            await m.createTable(usageLogs);
            await customStatement(
              'INSERT INTO usage_logs '
              '(id, start_time, signal_mode, waveform_id, intensity_level, '
              'duration_ms, device_model, device_serial, is_synced) '
              'SELECT id, start_time, signal_mode, CAST(waveform_id AS TEXT), '
              'intensity_level, duration_ms, device_model, device_serial, '
              'is_synced FROM usage_logs_old',
            );
            await customStatement('DROP TABLE usage_logs_old');
          }
          // v8 → v9: 官方目录稳定身份与内容版本。
          if (from >= 6 && from < 9) {
            await _ensureV9WaveformSchema(m);
          }
          if (from < 11) {
            await m.createTable(waveformConfigSyncStates);
          }
          if (from >= 11 && from < 12) {
            await m.addColumn(
              waveformConfigSyncStates,
              waveformConfigSyncStates.localRevision,
            );
            await m.addColumn(
              waveformConfigSyncStates,
              waveformConfigSyncStates.pendingLocalUploadSnapshot,
            );
            await m.addColumn(
              waveformConfigSyncStates,
              waveformConfigSyncStates.pendingLocalUploadHash,
            );
            await m.addColumn(
              waveformConfigSyncStates,
              waveformConfigSyncStates.pendingLocalUploadRevision,
            );
          }
          // v14 → v15: the complete controller-identity release. It creates
          // the final key/identity/slot-uniqueness schema and performs all
          // data cleanup in this one transaction. It deliberately replaces
          // the former v13/v14 controller-table repair for every older
          // source version: rebuilding that intermediate schema from the
          // current table definitions would enforce v15 identity CHECKs
          // before legacy rows have stable keys.
          if (from < 15) {
            await _migrateControllerIdentityToV15(m);
            await _migrateWaveformConfigSyncStatesToV15(m);
            // This release's product-history table belongs to the same
            // v14 → v15 upgrade as the controller identity schema. v15 has
            // not shipped yet, so keeping them in one transaction avoids a
            // second migration boundary for production users.
            await m.createTable(controllerProductHistories);
            // Registry/runtime identity fields are part of the same v15
            // release. Production is currently v14, so do not introduce a
            // second schema release that users would have to cross.
            await _migrateDeviceBindingsToV15(m);
          }
          await _ensureControllerConfigurationScopeColumns();
        });
      },
    );
  }

  Future<void> _ensureControllerProductHistoryTable() async {
    if (await _tableExists('controller_product_histories')) return;
    await customStatement('''
      CREATE TABLE controller_product_histories (
        product_code TEXT NOT NULL PRIMARY KEY
          CHECK (product_code IN ('omao_one', 'omao_mio')),
        first_connected_at INTEGER NOT NULL,
        last_connected_at INTEGER NOT NULL,
        last_device_id TEXT NULL,
        last_device_name TEXT NULL
      )
    ''');
  }

  Future<void> _ensureV15DeviceBindingSchema() async {
    if (!await _tableExists('device_bindings')) {
      await customStatement('''
        CREATE TABLE device_bindings (
          id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
          device_id TEXT NOT NULL,
          logical_device_id TEXT NULL,
          platform_device_id TEXT NULL,
          serial_number TEXT NULL,
          profile_id TEXT NULL,
          capability_version INTEGER NULL,
          identity_status TEXT NOT NULL DEFAULT 'legacy'
            CHECK (identity_status IN ('resolved', 'legacy')),
          write_token TEXT NULL,
          device_name TEXT NOT NULL,
          bound_at INTEGER NOT NULL DEFAULT (strftime('%s', 'now')),
          is_active INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1))
        )
      ''');
      return;
    }

    final columns =
        await customSelect('PRAGMA table_info(device_bindings)').get();
    final names = columns.map((column) => column.read<String>('name')).toSet();
    if (!names.contains('logical_device_id')) {
      await customStatement(
        'ALTER TABLE device_bindings ADD COLUMN logical_device_id TEXT NULL',
      );
    }
    if (!names.contains('platform_device_id')) {
      await customStatement(
        'ALTER TABLE device_bindings ADD COLUMN platform_device_id TEXT NULL',
      );
    }
    if (!names.contains('serial_number')) {
      await customStatement(
        'ALTER TABLE device_bindings ADD COLUMN serial_number TEXT NULL',
      );
    }
    if (!names.contains('profile_id')) {
      await customStatement(
        'ALTER TABLE device_bindings ADD COLUMN profile_id TEXT NULL',
      );
    }
    if (!names.contains('capability_version')) {
      await customStatement(
        'ALTER TABLE device_bindings ADD COLUMN capability_version INTEGER NULL',
      );
    }
    if (!names.contains('identity_status')) {
      await customStatement(
        "ALTER TABLE device_bindings ADD COLUMN identity_status TEXT NOT NULL DEFAULT 'legacy'",
      );
    }
    if (!names.contains('write_token')) {
      await customStatement(
        'ALTER TABLE device_bindings ADD COLUMN write_token TEXT NULL',
      );
    }
  }

  /// Tags existing v14 configuration as ONE. Composite uniqueness and
  /// scoped queries are introduced separately before MIO storage is enabled.
  Future<void> _ensureControllerConfigurationScopeColumns() async {
    for (final table in const [
      'waveforms',
      'favorite_slots',
      'waveform_config_sync_states',
      'official_catalog_state',
    ]) {
      if (!await _tableExists(table)) continue;
      final columns = await customSelect('PRAGMA table_info($table)').get();
      if (columns.any(
        (column) => column.read<String>('name') == 'configuration_scope',
      )) {
        continue;
      }
      await customStatement(
        "ALTER TABLE $table ADD COLUMN configuration_scope TEXT NOT NULL DEFAULT 'omao_one'",
      );
    }
  }

  Future<void> _migrateDeviceBindingsToV15(Migrator migrator) async {
    // Some historical installations predate device binding, and a few
    // recoverable legacy databases were persisted without this table. Do not
    // make the v15 identity migration depend on its presence: preserve and
    // extend it when present, otherwise create the current empty table.
    if (await _tableExists('device_bindings')) {
      final columns = await _deviceBindingColumns();
      await _addDeviceBindingColumnIfMissing(
        migrator,
        columns,
        'logical_device_id',
        deviceBindings.logicalDeviceId,
      );
      await _addDeviceBindingColumnIfMissing(
        migrator,
        columns,
        'platform_device_id',
        deviceBindings.platformDeviceId,
      );
      await _addDeviceBindingColumnIfMissing(
        migrator,
        columns,
        'serial_number',
        deviceBindings.serialNumber,
      );
      await _addDeviceBindingColumnIfMissing(
        migrator,
        columns,
        'profile_id',
        deviceBindings.profileId,
      );
      await _addDeviceBindingColumnIfMissing(
        migrator,
        columns,
        'capability_version',
        deviceBindings.capabilityVersion,
      );
      await _addDeviceBindingColumnIfMissing(
        migrator,
        columns,
        'identity_status',
        deviceBindings.identityStatus,
      );
      await _addDeviceBindingColumnIfMissing(
        migrator,
        columns,
        'write_token',
        deviceBindings.writeToken,
      );
    } else {
      await migrator.createTable(deviceBindings);
    }
    // Prefer an existing logical identity. When a pre-release row already
    // carries profile + serial, it is the same Registry identity constructor
    // used by serial-number profiles. Anything less remains legacy; guessing
    // here could silently merge two physical devices.
    await customStatement('''
      UPDATE device_bindings
      SET identity_status = 'resolved'
      WHERE logical_device_id IS NOT NULL
        AND trim(logical_device_id) <> ''
    ''');
    await customStatement('''
      UPDATE device_bindings
      SET logical_device_id = trim(profile_id) || ':' || trim(serial_number),
          identity_status = 'resolved'
      WHERE (logical_device_id IS NULL OR trim(logical_device_id) = '')
        AND profile_id IS NOT NULL AND trim(profile_id) <> ''
        AND serial_number IS NOT NULL AND trim(serial_number) <> ''
        AND NOT EXISTS (
          SELECT 1 FROM device_bindings AS existing
          WHERE existing.logical_device_id =
            trim(device_bindings.profile_id) || ':' || trim(device_bindings.serial_number)
        )
    ''');
    // Keep the most recently bound resolved row when an unfinished pre-release
    // database already has duplicate logical IDs. Retaining the older record
    // as legacy preserves history without making it eligible for recovery.
    await customStatement('''
      UPDATE device_bindings
      SET logical_device_id = NULL, identity_status = 'legacy'
      WHERE id IN (
        SELECT older.id
        FROM device_bindings AS older
        JOIN device_bindings AS newer
          ON newer.logical_device_id = older.logical_device_id
         AND newer.logical_device_id IS NOT NULL
         AND (
           newer.bound_at > older.bound_at OR
           (newer.bound_at = older.bound_at AND newer.id > older.id)
         )
      )
    ''');
    await customStatement('''
      UPDATE device_bindings
      SET logical_device_id = NULL, identity_status = 'legacy'
      WHERE logical_device_id IS NULL OR trim(logical_device_id) = ''
    ''');
    // Legacy rows keep a null logical ID and remain outside this partial index.
    // The index lets a resolved binding be upserted by logical identity without
    // treating unknown legacy rows as the same device.
    await _ensureDeviceBindingLogicalDeviceUniqueIndex();
  }

  Future<void> _ensureDeviceBindingLogicalDeviceUniqueIndex() =>
      customStatement(
        'CREATE UNIQUE INDEX IF NOT EXISTS '
        'device_bindings_logical_device_unique '
        'ON device_bindings(logical_device_id) '
        'WHERE logical_device_id IS NOT NULL',
      );

  /// Repairs malformed pre-release v15 data before creating the partial
  /// logical-identity unique index in [beforeOpen]. The normal v14 → v15
  /// migration already performs this cleanup, but a database stamped v15
  /// before that migration would otherwise fail to open permanently.
  Future<void> _normalizeDeviceBindingLogicalIdentities() async {
    await customStatement('''
      UPDATE device_bindings
      SET logical_device_id = NULL, identity_status = 'legacy'
      WHERE id IN (
        SELECT older.id
        FROM device_bindings AS older
        JOIN device_bindings AS newer
          ON newer.logical_device_id = older.logical_device_id
         AND newer.logical_device_id IS NOT NULL
         AND (
           newer.bound_at > older.bound_at OR
           (newer.bound_at = older.bound_at AND newer.id > older.id)
         )
      )
    ''');
    await customStatement('''
      UPDATE device_bindings
      SET logical_device_id = NULL, identity_status = 'legacy'
      WHERE logical_device_id IS NULL OR trim(logical_device_id) = ''
    ''');
  }

  Future<void> _migrateControllerIdentityToV15(Migrator migrator) async {
    final waveformRows = await _readControllerTableIfPresent('waveforms');
    final keyframeRows = await _readControllerTableIfPresent(
      'waveform_keyframes',
    );
    final slotRows = await _readControllerTableIfPresent('favorite_slots');
    final catalogRows = await _readControllerTableIfPresent(
      'official_catalog_state',
    );
    // Drift stores SQLite DateTime values as Unix seconds. Raw migration SQL
    // must use the same unit; milliseconds would decode thousands of years
    // in the future when the database is reopened.
    final now =
        DateTime.now().millisecondsSinceEpoch ~/ Duration.millisecondsPerSecond;

    // A migrated v14 database can contain at most one official_key because
    // of its unique index. Prefer the most recently updated row if an
    // external writer bypassed that guarantee.
    final orderedRows = [...waveformRows]..sort((left, right) {
      final updatedComparison = _intOrDefault(
        right['updated_at'],
        0,
      ).compareTo(_intOrDefault(left['updated_at'], 0));
      if (updatedComparison != 0) return updatedComparison;
      return _intOrDefault(
        right['id'],
        0,
      ).compareTo(_intOrDefault(left['id'], 0));
    });

    final officialIdByKey = <String, int>{};
    final officialRowsByKey = <String, Map<String, Object?>>{};
    final customRows = <Map<String, Object?>>[];
    final retainedOldIds = <int>{};
    final oldIdToNewId = <int, int>{};
    for (final row in orderedRows) {
      final id = row['id'];
      final name = row['name'];
      final channel = row['channel'];
      if (id is! int || name is! String || channel is! String) continue;
      if (channel != 'swing' && channel != 'vibration') continue;
      // Empty names were formerly used by a removed remote-sync compatibility
      // path. They are not valid user waveforms, so v15 drops both the row
      // and any child references while rebuilding the controller tables.
      if (name.trim().isEmpty) continue;

      // Only an explicitly official row is eligible for bundled identity
      // mapping. Older releases could contain arbitrary `kind` strings;
      // preserve those user-authored rows as custom rather than discarding
      // them merely because a historical CHECK constraint was absent.
      final isCustom = row['kind'] != 'official' || row['is_built_in'] == 0;
      if (isCustom) {
        customRows.add(row);
        retainedOldIds.add(id);
        oldIdToNewId[id] = id;
        continue;
      }

      final storedKey = row['official_key'];
      final key =
          storedKey is String &&
                  ControllerOfficialCatalogMigrationIndex
                          .channelByOfficialKey[storedKey] ==
                      channel
              ? storedKey
              : ControllerOfficialCatalogMigrationIndex.keyForLegacyName(
                channel,
                name.trim(),
              );
      if (key == null || officialIdByKey.containsKey(key)) continue;
      officialIdByKey[key] = id;
      officialRowsByKey[key] = row;
      retainedOldIds.add(id);
      oldIdToNewId[id] = id;
    }

    // Child tables must be dropped before their parent with foreign keys on.
    await customStatement('DROP TABLE IF EXISTS favorite_slots');
    await customStatement('DROP TABLE IF EXISTS waveform_keyframes');
    await customStatement('DROP TABLE IF EXISTS waveforms');
    await customStatement('DROP TABLE IF EXISTS official_catalog_state');
    await migrator.createTable(waveforms);
    await migrator.createTable(waveformKeyframes);
    await migrator.createTable(favoriteSlots);
    await migrator.createTable(officialCatalogState);
    // v14 stores a single catalog cache record. It is necessarily ONE data
    // and must survive the table rebuild along with the waveform content.
    final catalog = catalogRows.cast<Map<String, Object?>?>().firstWhere(
      (row) => row?['id'] == 1,
      orElse: () => null,
    );
    if (catalog != null) {
      await customStatement(
        'INSERT INTO official_catalog_state '
        '(id, configuration_scope, source, catalog_revision, catalog_hash, '
        'last_successful_refresh_at, last_error) '
        'VALUES (1, ?, ?, ?, ?, ?, ?)',
        [
          'omao_one',
          catalog['source'],
          catalog['catalog_revision'],
          catalog['catalog_hash'],
          catalog['last_successful_refresh_at'],
          catalog['last_error'],
        ],
      );
    }
    final usedKeys = <String>{
      ...ControllerOfficialCatalogMigrationIndex.channelByOfficialKey.keys,
    };
    for (final entry in officialRowsByKey.entries) {
      final id = officialIdByKey[entry.key]!;
      final row = entry.value;
      await customStatement(
        'INSERT INTO waveforms '
        '(id, waveform_key, name, channel, duration_ms, signal_interval_ms, '
        'signal_delay_ms, kind, official_key, content_revision, is_built_in, '
        'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1, ?, ?)',
        [
          id,
          entry.key,
          row['name'],
          row['channel'],
          _intOrDefault(row['duration_ms'], 8000),
          _intOrDefault(row['signal_interval_ms'], 200),
          _intOrDefault(row['signal_delay_ms'], 0),
          'official',
          entry.key,
          ControllerOfficialCatalogMigrationIndex.catalogRevision,
          _timestampForId(orderedRows, id, 'created_at', now),
          _timestampForId(orderedRows, id, 'updated_at', now),
        ],
      );
    }

    for (final row in customRows) {
      final id = row['id']! as int;
      var key = 'custom:${const Uuid().v4()}';
      while (!usedKeys.add(key)) {
        key = 'custom:${const Uuid().v4()}';
      }
      await customStatement(
        'INSERT INTO waveforms '
        '(id, waveform_key, name, channel, duration_ms, signal_interval_ms, '
        'signal_delay_ms, kind, official_key, content_revision, is_built_in, '
        'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL, NULL, '
        '0, ?, ?)',
        [
          id,
          key,
          row['name'],
          row['channel'],
          _intOrDefault(row['duration_ms'], 8000),
          _intOrDefault(row['signal_interval_ms'], 200),
          _intOrDefault(row['signal_delay_ms'], 0),
          'custom',
          _intOrDefault(row['created_at'], now),
          _intOrDefault(row['updated_at'], now),
        ],
      );
    }

    // The migration cannot read Flutter assets. Insert identity-only
    // placeholders for missing official rows so v15's unique key constraint
    // is immediately effective. The first catalog initialization replaces
    // these placeholders with the validated JSON Authority content.
    for (final entry
        in ControllerOfficialCatalogMigrationIndex
            .channelByOfficialKey
            .entries) {
      if (officialIdByKey.containsKey(entry.key)) continue;
      await customStatement(
        'INSERT INTO waveforms '
        '(waveform_key, name, channel, duration_ms, signal_interval_ms, '
        'signal_delay_ms, kind, official_key, content_revision, is_built_in, '
        'created_at, updated_at) VALUES (?, ?, ?, 8000, 200, 0, ?, ?, ?, 1, ?, ?)',
        [
          entry.key,
          entry.key,
          entry.value,
          'official',
          entry.key,
          ControllerOfficialCatalogMigrationIndex.catalogRevision,
          now,
          now,
        ],
      );
    }

    final retainedKeyframes = <(int, int), Map<String, Object?>>{};
    for (final row in keyframeRows) {
      final oldId = row['waveform_id'];
      final timeMs = row['time_ms'];
      final value = row['value'];
      if (oldId is! int ||
          timeMs is! int ||
          value is! int ||
          !retainedOldIds.contains(oldId) ||
          value < 0 ||
          value > 100) {
        continue;
      }
      retainedKeyframes[(oldId, timeMs)] = row;
    }
    for (final row in retainedKeyframes.values) {
      await customStatement(
        'INSERT INTO waveform_keyframes (waveform_id, time_ms, value) '
        'VALUES (?, ?, ?)',
        [row['waveform_id'], row['time_ms'], row['value']],
      );
    }

    // A v14 database permitted the same waveform in multiple slots. Retain
    // one deterministic position before creating the final unique index.
    final orderedSlotRows = [...slotRows]..sort((left, right) {
      final channelComparison = _stringOrEmpty(
        left['channel'],
      ).compareTo(_stringOrEmpty(right['channel']));
      if (channelComparison != 0) return channelComparison;
      final pageComparison = _intOrDefault(
        left['page'],
        -1,
      ).compareTo(_intOrDefault(right['page'], -1));
      if (pageComparison != 0) return pageComparison;
      final slotComparison = _intOrDefault(
        left['slot_index'],
        -1,
      ).compareTo(_intOrDefault(right['slot_index'], -1));
      if (slotComparison != 0) return slotComparison;
      return _intOrDefault(
        left['id'],
        -1,
      ).compareTo(_intOrDefault(right['id'], -1));
    });
    final occupiedSlots = <(String, int, int)>{};
    final occupiedWaveformIds = <int>{};
    for (final row in orderedSlotRows) {
      final channel = row['channel'];
      final page = row['page'];
      final slotIndex = row['slot_index'];
      final oldId = row['waveform_id'];
      if (channel is! String ||
          page is! int ||
          slotIndex is! int ||
          oldId is! int ||
          page < 0 ||
          page >= 3 ||
          slotIndex < 0 ||
          slotIndex >= 4) {
        continue;
      }
      final newId = oldIdToNewId[oldId];
      if (newId == null) continue;
      final waveform =
          await customSelect(
            'SELECT channel FROM waveforms WHERE id = ?',
            variables: [Variable.withInt(newId)],
          ).getSingleOrNull();
      if (waveform?.readNullable<String>('channel') != channel) continue;
      final position = (channel, page, slotIndex);
      if (!occupiedSlots.add(position) || !occupiedWaveformIds.add(newId)) {
        continue;
      }
      await customStatement(
        'INSERT INTO favorite_slots (channel, page, slot_index, waveform_id) '
        'VALUES (?, ?, ?, ?)',
        [channel, page, slotIndex, newId],
      );
    }

    // Removing unmappable legacy built-ins can leave holes in a page. Keep
    // the existing v14 invariant: retained slots compact within their page.
    await _removeUnsupportedWaveformsAndNormalizeFavoriteSlots();
  }

  /// Rebuilds the sync-state table instead of merely adding the scope column.
  /// SQLite cannot change its primary key in place. Every shipped source
  /// database predates MIO, so retained rows are deterministically ONE data.
  Future<void> _migrateWaveformConfigSyncStatesToV15(Migrator migrator) async {
    final rows = await _readControllerTableIfPresent(
      'waveform_config_sync_states',
    );
    await customStatement('DROP TABLE IF EXISTS waveform_config_sync_states');
    await migrator.createTable(waveformConfigSyncStates);
    for (final row in rows) {
      final channel = row['channel'];
      if (channel is! String || channel.trim().isEmpty) continue;
      await customStatement(
        'INSERT INTO waveform_config_sync_states '
        '(configuration_scope, channel, last_seen_remote_hash, '
        'last_successful_check_at, pending_remote_hash, '
        'pending_remote_snapshot, pending_remote_fetched_at, '
        'pending_needs_reconciliation, last_sync_error, local_revision, '
        'pending_local_upload_snapshot, pending_local_upload_hash, '
        'pending_local_upload_revision) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          'omao_one',
          channel,
          row['last_seen_remote_hash'],
          row['last_successful_check_at'],
          row['pending_remote_hash'],
          row['pending_remote_snapshot'],
          row['pending_remote_fetched_at'],
          _intOrDefault(row['pending_needs_reconciliation'], 0),
          row['last_sync_error'],
          _intOrDefault(row['local_revision'], 0),
          row['pending_local_upload_snapshot'],
          row['pending_local_upload_hash'],
          row['pending_local_upload_revision'],
        ],
      );
    }
  }

  /// SQLite cannot express a foreign key from a scoped slot to the globally
  /// keyed waveform ID without changing every existing child reference.
  /// These triggers keep the stable ID relationship and enforce that both
  /// records belong to the same product scope.
  Future<void> _ensureFavoriteSlotScopeTriggers() async {
    if (!await _tableExists('favorite_slots') ||
        !await _tableExists('waveforms')) {
      return;
    }
    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS favorite_slots_scope_matches_waveform_insert
      BEFORE INSERT ON favorite_slots
      FOR EACH ROW
      WHEN NOT EXISTS (
        SELECT 1 FROM waveforms
        WHERE id = NEW.waveform_id
          AND configuration_scope = NEW.configuration_scope
      )
      BEGIN
        SELECT RAISE(ABORT, 'favorite slot scope must match waveform scope');
      END
    ''');
    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS favorite_slots_scope_matches_waveform_update
      BEFORE UPDATE OF configuration_scope, waveform_id ON favorite_slots
      FOR EACH ROW
      WHEN NOT EXISTS (
        SELECT 1 FROM waveforms
        WHERE id = NEW.waveform_id
          AND configuration_scope = NEW.configuration_scope
      )
      BEGIN
        SELECT RAISE(ABORT, 'favorite slot scope must match waveform scope');
      END
    ''');
    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS waveforms_scope_matches_favorite_slots_update
      BEFORE UPDATE OF configuration_scope ON waveforms
      FOR EACH ROW
      WHEN EXISTS (
        SELECT 1 FROM favorite_slots
        WHERE waveform_id = NEW.id
          AND configuration_scope <> NEW.configuration_scope
      )
      BEGIN
        SELECT RAISE(ABORT, 'waveform scope must match favorite slot scope');
      END
    ''');
  }

  String _stringOrEmpty(Object? value) => value is String ? value : '';

  int _timestampForId(
    List<Map<String, Object?>> rows,
    int id,
    String column,
    int fallback,
  ) => _intOrDefault(
    rows.firstWhere((row) => row['id'] == id)[column],
    fallback,
  );

  // Retained as the v9 preflight used by the historical migration fixtures.
  // v15 itself deliberately bypasses this intermediate repair.
  // ignore: unused_element
  Future<void> _repairControllerSchemaAtV13(Migrator migrator) async {
    final waveformColumns = await _waveformColumns();
    final hasCompatibleWaveforms =
        await _hasCompatibleControllerTable('waveforms', const {
          'id': 'INTEGER',
          'name': 'TEXT',
          'channel': 'TEXT',
          'duration_ms': 'INTEGER',
          'signal_interval_ms': 'INTEGER',
          'signal_delay_ms': 'INTEGER',
          'is_built_in': 'INTEGER',
          'created_at': 'INTEGER',
          'updated_at': 'INTEGER',
        });
    final hasCompatibleKeyframes = await _hasCompatibleControllerTable(
      'waveform_keyframes',
      const {
        'id': 'INTEGER',
        'waveform_id': 'INTEGER',
        'time_ms': 'INTEGER',
        'value': 'INTEGER',
      },
      requiresWaveformForeignKey: true,
      uniqueColumns: const ['waveform_id', 'time_ms'],
    );
    final hasCompatibleFavoriteSlots = await _hasCompatibleControllerTable(
      'favorite_slots',
      const {
        'id': 'INTEGER',
        'channel': 'TEXT',
        'page': 'INTEGER',
        'slot_index': 'INTEGER',
        'waveform_id': 'INTEGER',
      },
      requiresWaveformForeignKey: true,
      uniqueColumns: const ['channel', 'page', 'slot_index'],
    );
    final hasCompatibleStructure =
        hasCompatibleWaveforms &&
        _hasWaveformsPrimaryKey(waveformColumns) &&
        !_hasIncompatibleV9WaveformColumns(waveformColumns) &&
        !await _hasUnexpectedWaveformTableUniqueIndex() &&
        hasCompatibleKeyframes &&
        hasCompatibleFavoriteSlots;
    final hasSupportedChannelChecks =
        await _hasSupportedChannelCheckConstraints();
    final hasSupportedKindCheck = await _hasSupportedKindCheckConstraint();
    final hasSupportedKeyframeValueCheck =
        await _hasSupportedKeyframeValueCheckConstraint();
    final hasSupportedChecks =
        hasSupportedChannelChecks &&
        hasSupportedKindCheck &&
        hasSupportedKeyframeValueCheck;
    final mustRebuild = !hasCompatibleStructure || !hasSupportedChecks;

    if (mustRebuild) {
      // Adding a SQLite CHECK constraint requires a table rebuild. When that
      // is the only incompatibility, retain every valid supported waveform,
      // including the historical official rows that the catalog will update
      // or remove through its existing reconciliation path.
      final snapshot = await _captureRecoverableCustomControllerData(
        preserveAllSupportedWaveforms:
            hasCompatibleStructure && !hasSupportedChecks,
      );
      await customStatement('DROP TABLE IF EXISTS favorite_slots');
      await customStatement('DROP TABLE IF EXISTS waveform_keyframes');
      await customStatement('DROP TABLE IF EXISTS waveforms');
      await migrator.createTable(waveforms);
      await migrator.createTable(waveformKeyframes);
      await migrator.createTable(favoriteSlots);
      await _restoreRecoverableCustomControllerData(snapshot);
    } else {
      await _addColumnIfMissing(
        migrator,
        waveformColumns,
        'kind',
        waveforms.kind,
      );
      await _addColumnIfMissing(
        migrator,
        waveformColumns,
        'official_key',
        waveforms.officialKey,
      );
      await _addColumnIfMissing(
        migrator,
        waveformColumns,
        'content_revision',
        waveforms.contentRevision,
      );
    }

    // Foreign keys can be disabled by an external SQLite writer, so an
    // otherwise compatible schema may still contain orphaned child rows. Only
    // swing and vibration are supported waveform channels. A slot also has to
    // point to a waveform in its own channel and use a supported page/index;
    // SQLite cannot express these business rules as constraints.
    await _removeUnsupportedWaveformsAndNormalizeFavoriteSlots();
    await _normalizeUnsupportedWaveformKinds();

    // The application owns no controller-table triggers or explicit indexes
    // other than the official-key index below. Any such legacy object can
    // reject the catalog's delete/insert/slot-replacement transaction.
    await _dropUnexpectedControllerIndexes();
    await _deduplicateOfficialKeysBeforeIndex();
    await customStatement(
      'CREATE UNIQUE INDEX waveforms_official_key_unique '
      'ON waveforms(official_key)',
    );
  }

  bool _hasWaveformsPrimaryKey(Map<String, QueryRow> columns) {
    final id = columns['id'];
    return id != null && id.read<int>('pk') == 1;
  }

  bool _hasIncompatibleV9WaveformColumns(Map<String, QueryRow> columns) {
    final kind = columns['kind'];
    if (kind != null &&
        (kind.read<String>('type').toUpperCase() != 'TEXT' ||
            kind.read<int>('notnull') != 1 ||
            kind
                    .readNullable<String>('dflt_value')
                    ?.replaceAll("'", '')
                    .toLowerCase() !=
                'official')) {
      return true;
    }
    final officialKey = columns['official_key'];
    if (officialKey != null &&
        (officialKey.read<String>('type').toUpperCase() != 'TEXT' ||
            officialKey.read<int>('notnull') == 1)) {
      return true;
    }
    final contentRevision = columns['content_revision'];
    return contentRevision != null &&
        (contentRevision.read<String>('type').toUpperCase() != 'INTEGER' ||
            contentRevision.read<int>('notnull') == 1);
  }

  Future<bool> _hasUnexpectedWaveformTableUniqueIndex() async {
    final indexes = await customSelect('PRAGMA index_list(waveforms)').get();
    return indexes.any(
      (index) =>
          index.read<int>('unique') == 1 &&
          index.readNullable<String>('origin') == 'u',
    );
  }

  Future<bool> _hasSupportedChannelCheckConstraints() async {
    const expectedConstraint = "CHECK(CHANNELIN('SWING','VIBRATION'))";
    for (final table in ['waveforms', 'favorite_slots']) {
      final row =
          await customSelect(
            "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = ?",
            variables: [Variable.withString(table)],
          ).getSingleOrNull();
      final sql = row?.readNullable<String>('sql');
      if (sql == null) return false;
      final channelConstraints =
          _extractCheckConstraints(sql)
              .map(_normalizeCheckConstraint)
              .where((constraint) => constraint.contains('CHANNEL'))
              .toList();
      if (channelConstraints.length != 1 ||
          channelConstraints.single != expectedConstraint) {
        return false;
      }
    }
    return true;
  }

  Future<bool> _hasSupportedKeyframeValueCheckConstraint() async {
    const expectedConstraint = 'CHECK(VALUEBETWEEN0AND100)';
    final row =
        await customSelect(
          'SELECT sql FROM sqlite_master '
          "WHERE type = 'table' AND name = 'waveform_keyframes'",
        ).getSingleOrNull();
    final sql = row?.readNullable<String>('sql');
    if (sql == null) return false;
    final valueConstraints =
        _extractCheckConstraints(sql)
            .map(_normalizeCheckConstraint)
            .where((constraint) => constraint.contains('VALUE'))
            .toList();
    return valueConstraints.length == 1 &&
        valueConstraints.single == expectedConstraint;
  }

  Future<bool> _hasSupportedKindCheckConstraint() async {
    const expectedConstraint = "CHECK(KINDIN('OFFICIAL','CUSTOM'))";
    final row =
        await customSelect(
          "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'waveforms'",
        ).getSingleOrNull();
    final sql = row?.readNullable<String>('sql');
    if (sql == null) return false;
    final kindConstraints =
        _extractCheckConstraints(sql)
            .map(_normalizeCheckConstraint)
            .where((constraint) => constraint.contains('KIND'))
            .toList();
    return kindConstraints.length == 1 &&
        kindConstraints.single == expectedConstraint;
  }

  List<String> _extractCheckConstraints(String sql) {
    final constraints = <String>[];
    var index = 0;
    while (index < sql.length) {
      if (_isSqlCommentStart(sql, index)) {
        index = _skipSqlComment(sql, index);
        continue;
      }
      if (_isSqlQuoteStart(sql[index])) {
        index = _skipSqlQuotedValue(sql, index);
        continue;
      }
      if (!_isCheckKeywordAt(sql, index)) {
        index++;
        continue;
      }

      var openingParenthesis = index + 5;
      while (openingParenthesis < sql.length &&
          sql[openingParenthesis].trim().isEmpty) {
        openingParenthesis++;
      }
      if (openingParenthesis == sql.length || sql[openingParenthesis] != '(') {
        index++;
        continue;
      }

      var depth = 0;
      var cursor = openingParenthesis;
      for (; cursor < sql.length; cursor++) {
        if (_isSqlCommentStart(sql, cursor)) {
          cursor = _skipSqlComment(sql, cursor) - 1;
          continue;
        }
        if (_isSqlQuoteStart(sql[cursor])) {
          cursor = _skipSqlQuotedValue(sql, cursor) - 1;
          continue;
        }
        if (sql[cursor] == '(') depth++;
        if (sql[cursor] == ')') {
          depth--;
          if (depth == 0) break;
        }
      }
      if (depth != 0) return const [];
      constraints.add(sql.substring(index, cursor + 1));
      index = cursor + 1;
    }
    return constraints;
  }

  bool _isCheckKeywordAt(String sql, int index) {
    const keyword = 'CHECK';
    final end = index + keyword.length;
    if (end > sql.length ||
        sql.substring(index, end).toUpperCase() != keyword ||
        (index > 0 && _isSqlIdentifierCharacter(sql[index - 1])) ||
        (end < sql.length && _isSqlIdentifierCharacter(sql[end]))) {
      return false;
    }
    return true;
  }

  bool _isSqlIdentifierCharacter(String character) =>
      RegExp(r'[A-Za-z0-9_$]').hasMatch(character);

  bool _isSqlQuoteStart(String character) =>
      character == "'" ||
      character == '"' ||
      character == '`' ||
      character == '[';

  bool _isSqlCommentStart(String sql, int index) =>
      index + 1 < sql.length &&
      ((sql[index] == '-' && sql[index + 1] == '-') ||
          (sql[index] == '/' && sql[index + 1] == '*'));

  int _skipSqlComment(String sql, int index) {
    final isLineComment = sql[index] == '-';
    index += 2;
    while (index < sql.length) {
      if (isLineComment) {
        if (sql[index] == '\n' || sql[index] == '\r') return index + 1;
      } else if (sql[index] == '*' &&
          index + 1 < sql.length &&
          sql[index + 1] == '/') {
        return index + 2;
      }
      index++;
    }
    return index;
  }

  int _skipSqlQuotedValue(String sql, int index) {
    final opening = sql[index];
    final closing = opening == '[' ? ']' : opening;
    index++;
    while (index < sql.length) {
      if (sql[index] != closing) {
        index++;
        continue;
      }
      if (opening != '[' &&
          index + 1 < sql.length &&
          sql[index + 1] == closing) {
        index += 2;
        continue;
      }
      return index + 1;
    }
    return index;
  }

  String _normalizeCheckConstraint(String constraint) => constraint
      .toUpperCase()
      .replaceAll(RegExp(r'\s+'), '')
      .replaceAll('"', '')
      .replaceAll('`', '')
      .replaceAll('[', '')
      .replaceAll(']', '');

  Future<bool> _hasCompatibleControllerTable(
    String table,
    Map<String, String> requiredColumns, {
    bool requiresWaveformForeignKey = false,
    List<String>? uniqueColumns,
  }) async {
    final exists =
        await customSelect(
          "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
          variables: [Variable.withString(table)],
        ).getSingleOrNull();
    if (exists == null) return false;

    final columns = await customSelect('PRAGMA table_info($table)').get();
    final byName = {
      for (final column in columns) column.read<String>('name'): column,
    };
    for (final entry in requiredColumns.entries) {
      final column = byName[entry.key];
      if (column == null ||
          column.read<String>('type').toUpperCase() != entry.value) {
        return false;
      }
    }

    if (requiresWaveformForeignKey) {
      final foreignKeys =
          await customSelect('PRAGMA foreign_key_list($table)').get();
      final hasWaveformForeignKey = foreignKeys.any(
        (key) =>
            key.read<String>('table') == 'waveforms' &&
            key.read<String>('from') == 'waveform_id' &&
            key.read<String>('to') == 'id' &&
            key.read<String>('on_update') == 'NO ACTION' &&
            key.read<String>('on_delete') == 'NO ACTION' &&
            key.read<String>('match') == 'NONE',
      );
      if (!hasWaveformForeignKey) return false;
    }

    return uniqueColumns == null || await _hasUniqueIndex(table, uniqueColumns);
  }

  Future<bool> _hasUniqueIndex(String table, List<String> columns) async {
    final indexes = await customSelect('PRAGMA index_list($table)').get();
    for (final index in indexes) {
      if (index.read<int>('unique') != 1) continue;
      final name = index.read<String>('name');
      final indexedColumns =
          await customSelect('PRAGMA index_info($name)').get();
      final names =
          indexedColumns.map((column) => column.read<String>('name')).toList();
      if (names.length == columns.length &&
          names.asMap().entries.every(
            (entry) => entry.value == columns[entry.key],
          )) {
        return true;
      }
    }
    return false;
  }

  Future<_RecoverableCustomControllerData>
  _captureRecoverableCustomControllerData({
    bool preserveAllSupportedWaveforms = false,
  }) async {
    final waveformRows = await _readControllerTableIfPresent('waveforms');
    final customRows = <Map<String, Object?>>[];
    final customIds = <int>{};
    final customChannelsById = <int, String>{};
    for (final row in waveformRows) {
      final id = row['id'];
      final name = row['name'];
      final channel = row['channel'];
      final isCustom = row['kind'] == 'custom' || row['is_built_in'] == 0;
      if (id is! int ||
          name is! String ||
          channel is! String ||
          (!preserveAllSupportedWaveforms && !isCustom)) {
        continue;
      }
      if (channel != 'swing' && channel != 'vibration') continue;
      customRows.add(row);
      customIds.add(id);
      customChannelsById[id] = channel;
    }

    final keyframesByPosition = <(int, int), Map<String, Object?>>{};
    for (final row in await _readControllerTableIfPresent(
      'waveform_keyframes',
    )) {
      final waveformId = row['waveform_id'];
      final timeMs = row['time_ms'];
      final value = row['value'];
      if (waveformId is int &&
          timeMs is int &&
          value is int &&
          value >= 0 &&
          value <= 100 &&
          customIds.contains(waveformId)) {
        keyframesByPosition[(waveformId, timeMs)] = row;
      }
    }

    final slotsByPosition = <(String, int, int), Map<String, Object?>>{};
    for (final row in await _readControllerTableIfPresent('favorite_slots')) {
      final channel = row['channel'];
      final page = row['page'];
      final slotIndex = row['slot_index'];
      final waveformId = row['waveform_id'];
      if (channel is String &&
          (channel == 'swing' || channel == 'vibration') &&
          page is int &&
          page >= 0 &&
          page < 3 &&
          slotIndex is int &&
          slotIndex >= 0 &&
          slotIndex < 4 &&
          waveformId is int &&
          customIds.contains(waveformId) &&
          customChannelsById[waveformId] == channel) {
        slotsByPosition[(channel, page, slotIndex)] = row;
      }
    }
    return _RecoverableCustomControllerData(
      customRows,
      keyframesByPosition.values.toList(),
      slotsByPosition.values.toList(),
      maxWaveformId: waveformRows
          .map((row) => row['id'])
          .whereType<int>()
          .fold(0, (maximum, id) => id > maximum ? id : maximum),
      preservesAllSupportedWaveforms: preserveAllSupportedWaveforms,
    );
  }

  Future<List<Map<String, Object?>>> _readControllerTableIfPresent(
    String table,
  ) async {
    if (!await _tableExists(table)) return const [];
    return (await customSelect('SELECT * FROM $table').get())
        .map((row) => row.data)
        .toList();
  }

  Future<bool> _tableExists(String table) async {
    final exists =
        await customSelect(
          "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
          variables: [Variable.withString(table)],
        ).getSingleOrNull();
    return exists != null;
  }

  Future<Map<String, QueryRow>> _deviceBindingColumns() async {
    final rows = await customSelect('PRAGMA table_info(device_bindings)').get();
    return {for (final row in rows) row.read<String>('name'): row};
  }

  Future<void> _addDeviceBindingColumnIfMissing(
    Migrator migrator,
    Map<String, QueryRow> columns,
    String name,
    GeneratedColumn column,
  ) async {
    if (columns[name] == null) {
      await migrator.addColumn(deviceBindings, column);
    }
  }

  Future<void> _restoreRecoverableCustomControllerData(
    _RecoverableCustomControllerData snapshot,
  ) async {
    // This is inserted through raw SQL into Drift DateTime columns, whose
    // SQLite representation is Unix seconds rather than milliseconds.
    final now =
        DateTime.now().millisecondsSinceEpoch ~/ Duration.millisecondsPerSecond;
    for (final row in snapshot.waveforms) {
      final id = row['id'] as int;
      final originalKind = row['kind'];
      final hasSupportedKind =
          originalKind == 'official' || originalKind == 'custom';
      final kind = hasSupportedKind ? originalKind : 'custom';
      final preserveOfficialIdentity =
          snapshot.preservesAllSupportedWaveforms && hasSupportedKind;
      await customStatement(
        'INSERT INTO waveforms '
        '(id, waveform_key, name, channel, duration_ms, signal_interval_ms, '
        'signal_delay_ms, kind, official_key, content_revision, is_built_in, '
        'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          id,
          'legacy.repair.$id',
          row['name'],
          row['channel'],
          _intOrDefault(row['duration_ms'], 8000),
          _intOrDefault(row['signal_interval_ms'], 200),
          _intOrDefault(row['signal_delay_ms'], 0),
          kind,
          preserveOfficialIdentity && row['official_key'] is String
              ? row['official_key']
              : null,
          preserveOfficialIdentity && row['content_revision'] is int
              ? row['content_revision']
              : null,
          preserveOfficialIdentity ? _intOrDefault(row['is_built_in'], 1) : 0,
          _intOrDefault(row['created_at'], now),
          _intOrDefault(row['updated_at'], now),
        ],
      );
    }
    for (final row in snapshot.keyframes) {
      await customStatement(
        'INSERT INTO waveform_keyframes (waveform_id, time_ms, value) '
        'VALUES (?, ?, ?)',
        [row['waveform_id'], row['time_ms'], row['value']],
      );
    }
    for (final row in snapshot.slots) {
      await customStatement(
        'INSERT INTO favorite_slots (channel, page, slot_index, waveform_id) '
        'VALUES (?, ?, ?, ?)',
        [row['channel'], row['page'], row['slot_index'], row['waveform_id']],
      );
    }
    if (snapshot.maxWaveformId > 0) {
      await customStatement(
        '''UPDATE sqlite_sequence SET seq = ? WHERE name = 'waveforms' ''',
        [snapshot.maxWaveformId],
      );
      await customStatement(
        '''INSERT INTO sqlite_sequence (name, seq)
           SELECT 'waveforms', ?
           WHERE NOT EXISTS (
             SELECT 1 FROM sqlite_sequence WHERE name = 'waveforms'
           )''',
        [snapshot.maxWaveformId],
      );
    }
  }

  int _intOrDefault(Object? value, int fallback) =>
      value is int ? value : fallback;

  Future<void> _removeUnsupportedWaveformsAndNormalizeFavoriteSlots() async {
    // `value` is an absolute hardware level. Older/external writers can
    // bypass a CHECK constraint, so remove corrupt frames even when the
    // table definition itself is otherwise compatible.
    await customStatement('''
      DELETE FROM waveform_keyframes
      WHERE value < 0 OR value > 100
    ''');

    // The current foreign keys use NO ACTION, so remove dependent rows before
    // deleting an externally-written waveform with an unsupported channel.
    // This also works for older/corrupt databases where foreign-key checks
    // were disabled when the rows were written.
    await customStatement('''
      DELETE FROM favorite_slots
      WHERE waveform_id IN (
        SELECT id FROM waveforms
        WHERE channel IS NULL OR channel NOT IN ('swing', 'vibration')
      )
    ''');
    await customStatement('''
      DELETE FROM waveform_keyframes
      WHERE waveform_id IN (
        SELECT id FROM waveforms
        WHERE channel IS NULL OR channel NOT IN ('swing', 'vibration')
      )
    ''');
    await customStatement('''
      DELETE FROM waveforms
      WHERE channel IS NULL OR channel NOT IN ('swing', 'vibration')
    ''');

    await customStatement('''
      DELETE FROM favorite_slots
      WHERE page < 0 OR page >= 3
         OR slot_index < 0 OR slot_index >= 4
         OR NOT EXISTS (
           SELECT 1 FROM waveforms
           WHERE waveforms.id = favorite_slots.waveform_id
             AND waveforms.channel = favorite_slots.channel
         )
    ''');

    final slots =
        await customSelect('''
      SELECT channel, page, waveform_id
      FROM favorite_slots
      WHERE channel IN ('swing', 'vibration')
        AND page >= 0 AND page < 3
        AND slot_index >= 0 AND slot_index < 4
      ORDER BY channel, page, slot_index, id
    ''').get();
    if (slots.isEmpty) return;

    final pages = <(String, int)>{
      for (final slot in slots)
        (slot.read<String>('channel'), slot.read<int>('page')),
    };

    for (final (channel, page) in pages) {
      await customStatement(
        'DELETE FROM favorite_slots '
        'WHERE channel = ? AND page = ? AND slot_index >= 0 AND slot_index < 4',
        [channel, page],
      );
    }

    final nextSlotIndexByPage = <(String, int), int>{};
    for (final slot in slots) {
      final channel = slot.read<String>('channel');
      final page = slot.read<int>('page');
      final key = (channel, page);
      final slotIndex = nextSlotIndexByPage[key] ?? 0;
      nextSlotIndexByPage[key] = slotIndex + 1;
      await customStatement(
        'INSERT INTO favorite_slots (channel, page, slot_index, waveform_id) '
        'VALUES (?, ?, ?, ?)',
        [channel, page, slotIndex, slot.read<int>('waveform_id')],
      );
    }
  }

  Future<void> _normalizeUnsupportedWaveformKinds() async {
    // `kind` became a closed enum in v14. An external writer can still have
    // bypassed SQLite checks before this migration, so turn such rows into
    // self-contained custom waveforms before the official-key index is used.
    await customStatement('''
      UPDATE waveforms
      SET kind = 'custom',
          official_key = NULL,
          content_revision = NULL,
          is_built_in = 0
      WHERE kind IS NULL OR kind NOT IN ('official', 'custom')
    ''');
  }

  Future<void> _dropUnexpectedControllerTriggers() async {
    const tables = "'waveforms', 'waveform_keyframes', 'favorite_slots'";
    final triggers =
        await customSelect(
          'SELECT name, tbl_name FROM sqlite_master WHERE type = \'trigger\' '
          'AND tbl_name IN ($tables)',
        ).get();
    for (final trigger in triggers) {
      final name = trigger.read<String>('name');
      await customStatement('DROP TRIGGER IF EXISTS ${_quoteIdentifier(name)}');
      AppLogger().warning(
        '[DatabaseMigration] removed unexpected controller trigger '
        'table=${trigger.read<String>('tbl_name')}, name=$name',
      );
    }
  }

  Future<void> _dropUnexpectedControllerIndexes() async {
    const tables = "'waveforms', 'waveform_keyframes', 'favorite_slots'";
    final indexes =
        await customSelect(
          'SELECT name FROM sqlite_master WHERE type = \'index\' '
          'AND sql IS NOT NULL AND tbl_name IN ($tables)',
        ).get();
    for (final index in indexes) {
      await customStatement(
        'DROP INDEX IF EXISTS ${_quoteIdentifier(index.read<String>('name'))}',
      );
    }
  }

  String _quoteIdentifier(String identifier) =>
      '"${identifier.replaceAll('"', '""')}"';

  Future<void> _ensureV9WaveformSchema(Migrator migrator) async {
    final columns = await _waveformColumns();
    if (columns['kind'] == null) {
      // v9 predates the v14 closed-enum CHECK. SQLite cannot reliably add the
      // newer constrained column to arbitrary historical tables, so add the
      // original v9 shape here and let the v14 repair rebuild it atomically.
      await customStatement(
        "ALTER TABLE waveforms ADD COLUMN kind TEXT NOT NULL DEFAULT 'official'",
      );
    } else {
      await _addColumnIfMissing(migrator, columns, 'kind', waveforms.kind);
    }
    await _addColumnIfMissing(
      migrator,
      columns,
      'official_key',
      waveforms.officialKey,
    );
    await _addColumnIfMissing(
      migrator,
      columns,
      'content_revision',
      waveforms.contentRevision,
    );
    await _ensureOfficialKeyUniqueIndex();
  }

  Future<Map<String, QueryRow>> _waveformColumns() async {
    final rows = await customSelect('PRAGMA table_info(waveforms)').get();
    return {for (final row in rows) row.read<String>('name'): row};
  }

  Future<void> _addColumnIfMissing(
    Migrator migrator,
    Map<String, QueryRow> columns,
    String name,
    GeneratedColumn<Object> column,
  ) async {
    final existing = columns[name];
    if (existing == null) {
      await migrator.addColumn(waveforms, column);
      return;
    }

    final type = existing.read<String>('type').toUpperCase();
    final notNull = existing.read<int>('notnull') == 1;
    final defaultValue = existing.readNullable<String>('dflt_value');
    final isCompatible = switch (name) {
      'kind' =>
        type == 'TEXT' &&
            notNull &&
            defaultValue?.replaceAll("'", '').toLowerCase() == 'official',
      'official_key' => type == 'TEXT' && !notNull,
      'content_revision' => type == 'INTEGER' && !notNull,
      _ => false,
    };
    if (!isCompatible) {
      throw StateError('Existing waveforms.$name is incompatible with v9');
    }
  }

  Future<void> _ensureOfficialKeyUniqueIndex() async {
    const indexName = 'waveforms_official_key_unique';
    final indexes = await customSelect('PRAGMA index_list(waveforms)').get();
    QueryRow? existing;
    for (final index in indexes) {
      if (index.read<String>('name') == indexName) {
        existing = index;
        break;
      }
    }
    if (existing == null) {
      await _deduplicateOfficialKeysBeforeIndex();
      await customStatement(
        'CREATE UNIQUE INDEX $indexName ON waveforms(official_key)',
      );
      return;
    }

    final columns = await customSelect('PRAGMA index_info($indexName)').get();
    final isCompatible =
        existing.read<int>('unique') == 1 &&
        columns.length == 1 &&
        columns.single.read<String>('name') == 'official_key';
    if (!isCompatible) {
      throw StateError('Existing $indexName is incompatible with v9');
    }
  }

  Future<void> _deduplicateOfficialKeysBeforeIndex() async {
    final rows =
        await customSelect(
          'SELECT id, official_key FROM waveforms '
          'WHERE official_key IS NOT NULL '
          'ORDER BY official_key, updated_at DESC, id DESC',
        ).get();
    final survivorByKey = <String, int>{};
    for (final row in rows) {
      final key = row.read<String>('official_key');
      final id = row.read<int>('id');
      final survivor = survivorByKey[key];
      if (survivor == null) {
        survivorByKey[key] = id;
        continue;
      }
      await customStatement(
        'UPDATE favorite_slots SET waveform_id = ? WHERE waveform_id = ?',
        [survivor, id],
      );
      await customStatement(
        'DELETE FROM waveform_keyframes WHERE waveform_id = ?',
        [id],
      );
      await customStatement('DELETE FROM waveforms WHERE id = ?', [id]);
    }
  }
}

class _RecoverableCustomControllerData {
  const _RecoverableCustomControllerData(
    this.waveforms,
    this.keyframes,
    this.slots, {
    required this.maxWaveformId,
    required this.preservesAllSupportedWaveforms,
  });

  final List<Map<String, Object?>> waveforms;
  final List<Map<String, Object?>> keyframes;
  final List<Map<String, Object?>> slots;
  final int maxWaveformId;
  final bool preservesAllSupportedWaveforms;
}

/// 从 UserStorageService 获取用户专属数据库实例。
@Riverpod(keepAlive: true)
AppDatabase appDatabase(Ref ref) {
  ref.watch(userStorageEpochProvider);
  final userStorage = ref.watch(userStorageNotifierProvider).requireValue;
  return userStorage.db;
}
