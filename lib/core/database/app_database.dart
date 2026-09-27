import 'package:drift/drift.dart';
import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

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
    // Story
    StoryProgresses,
    StoryCheckpoints,
    // User
    UserPreferences,
    DeviceBindings,
    CachedPermissions,
    // Message
    Messages,
  ],
  daos: [ResonanceDao, ControllerDao, StoryDao, UserDao, MessageDao],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  @override
  int get schemaVersion => 12;

  @override
  MigrationStrategy get migration {
    return MigrationStrategy(
      onCreate: (m) async {
        await m.createAll();
      },
      onUpgrade: (m, from, to) async {
        // A user may jump across multiple schema versions in one launch. Keep
        // every schema change atomic: on failure, no newly-added structure is
        // left behind. Schema preflight makes retries safe if an older build
        // had already left a compatible subset of the v9 columns in place.
        await transaction(() async {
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
          if (from < 9) {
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
        });
      },
    );
  }

  Future<void> _ensureV9WaveformSchema(Migrator migrator) async {
    final columns = await _waveformColumns();
    await _addColumnIfMissing(migrator, columns, 'kind', waveforms.kind);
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

/// 从 UserStorageService 获取用户专属数据库实例。
@Riverpod(keepAlive: true)
AppDatabase appDatabase(Ref ref) {
  ref.watch(userStorageEpochProvider);
  final userStorage = ref.watch(userStorageNotifierProvider).requireValue;
  return userStorage.db;
}
