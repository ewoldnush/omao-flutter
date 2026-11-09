import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart'
    hide Waveform, WaveformKeyframe;
import 'package:sqlite3/sqlite3.dart';

import '../../support/test_database.dart';
import '../../support/test_resources.dart';

void main() {
  test('v14-to-v15.keeps-mapped-official-id-and-creates-custom-key', () async {
    configureSqliteForTests();
    final resources = TestResources();
    addTearDown(resources.dispose);
    final directory = await resources.temporaryDirectory('omao-v15-migration-');
    final databaseFile = File('${directory.path}/app.db');
    final legacy = sqlite3.open(databaseFile.path);
    try {
      legacy.execute('PRAGMA user_version = 14');
      legacy.execute('''
        CREATE TABLE waveforms (
          id INTEGER NOT NULL PRIMARY KEY,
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
          id INTEGER NOT NULL PRIMARY KEY,
          waveform_id INTEGER NOT NULL,
          time_ms INTEGER NOT NULL,
          value INTEGER NOT NULL
        )
      ''');
      legacy.execute('''
        CREATE TABLE favorite_slots (
          id INTEGER NOT NULL PRIMARY KEY,
          channel TEXT NOT NULL,
          page INTEGER NOT NULL,
          slot_index INTEGER NOT NULL,
          waveform_id INTEGER NOT NULL
        )
      ''');
      legacy.execute('''
        INSERT INTO waveforms (
          id, name, channel, kind, official_key, is_built_in, created_at, updated_at
        ) VALUES
          (10, '羽毛轻扫', 'swing', 'official', NULL, 1, 1, 2),
          (11, '我的历史自定义', 'swing', 'custom', NULL, 0, 3, 4)
      ''');
      legacy.execute('''
        INSERT INTO waveform_keyframes (id, waveform_id, time_ms, value)
        VALUES (1, 11, 1000, 66)
      ''');
      legacy.execute('''
        INSERT INTO favorite_slots (id, channel, page, slot_index, waveform_id)
        VALUES
          (1, 'swing', 0, 0, 10),
          (2, 'swing', 0, 1, 11),
          (3, 'swing', 0, 2, 11)
      ''');
    } finally {
      legacy.dispose();
    }

    final database = AppDatabase(NativeDatabase(databaseFile));
    addTearDown(database.close);
    await database.customSelect('SELECT 1').get();

    final official = await database.controllerDao.getWaveformById(10);
    final custom = await database.controllerDao.getWaveformById(11);
    expect(official?.waveform.waveformKey, 'official.swing.1');
    expect(official?.waveform.kind, 'official');
    expect(
      official!.waveform.updatedAt.year,
      lessThanOrEqualTo(DateTime.now().year + 1),
      reason: '迁移补写时间必须使用 Drift 的 Unix 秒存储单位',
    );
    expect(custom?.waveform.waveformKey, startsWith('custom:'));
    expect(official?.waveform.configurationScope, 'omao_one');
    expect(custom?.waveform.configurationScope, 'omao_one');
    expect(custom?.waveform.kind, 'custom');
    expect(custom?.keyframes.single.value, 66);
    expect(
      (await database.controllerDao.getFavoriteSlotsByChannel(
        'swing',
      )).map((slot) => slot.waveformId),
      orderedEquals([10, 11]),
      reason: 'v15 retains the first v14 slot when a waveform was repeated',
    );
    expect(
      await database.controllerDao.getOfficialCatalogState(),
      isNull,
      reason: 'v15 迁移只能补写官方波形身份占位；目录状态由后续初始化读取并校验 Flutter asset 后发布。',
    );
    final version = await database.customSelect('PRAGMA user_version').get();
    expect(version.single.read<int>('user_version'), 15);
  });
}
