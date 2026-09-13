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
  test('core.database.migration.v10-removes-known-invalid-waveforms', () async {
    configureSqliteForTests();
    final resources = TestResources();
    final directory = await resources.temporaryDirectory('omao-v9-');
    final databaseFile = File('${directory.path}/app.db');
    addTearDown(resources.dispose);

    final initialDatabase = AppDatabase(NativeDatabase(databaseFile));
    await initialDatabase.customSelect('SELECT 1').get();
    await initialDatabase.close();

    final legacy = sqlite3.open(databaseFile.path);
    legacy.execute('PRAGMA foreign_keys = ON');
    legacy.execute('PRAGMA user_version = 9');
    for (final row in const [
      (1, '丝绒摩挲', 'swing'),
      (2, '耳鬓厮磨', 'swing'),
      (3, '深海潜流', 'vibration'),
      (4, '丝绸摩挲', 'swing'),
      (5, '耳鬓斯磨', 'swing'),
      (6, '深海潜流', 'swing'),
    ]) {
      legacy.execute(
        'INSERT INTO waveforms (id, name, channel) VALUES (?, ?, ?)',
        [row.$1, row.$2, row.$3],
      );
      legacy.execute(
        'INSERT INTO waveform_keyframes (waveform_id, time_ms, value) '
        'VALUES (?, 0, 50)',
        [row.$1],
      );
      legacy.execute(
        'INSERT INTO favorite_slots (channel, page, slot_index, waveform_id) '
        'VALUES (?, 0, ?, ?)',
        [row.$3, row.$1 - 1, row.$1],
      );
    }
    legacy.execute(
      "INSERT INTO waveforms "
      "(id, name, channel, duration_ms, kind, is_built_in) "
      "VALUES (7, '升级前自定义波形', 'vibration', 2000, 'custom', 0)",
    );
    legacy.execute(
      'INSERT INTO waveform_keyframes (waveform_id, time_ms, value) '
      'VALUES (7, 0, 25), (7, 1000, 80)',
    );
    legacy.execute(
      'INSERT INTO favorite_slots (channel, page, slot_index, waveform_id) '
      "VALUES ('vibration', 1, 0, 7)",
    );
    legacy.dispose();

    final upgraded = resources.own(
      AppDatabase(NativeDatabase(databaseFile)),
      (database) => database.close(),
    );
    final repository = ControllerRepositoryImpl(
      upgraded.controllerDao,
      upgraded.userDao,
    );
    final remaining = await upgraded.customSelect(
      'SELECT id, name, channel FROM waveforms ORDER BY id',
    ).get();
    final remainingIds = remaining.map((row) => row.read<int>('id')).toList();

    expect(remainingIds, [4, 5, 6, 7]);
    expect(
      (await upgraded.customSelect(
        'SELECT waveform_id FROM waveform_keyframes ORDER BY waveform_id',
      ).get()).map((row) => row.read<int>('waveform_id')),
      [4, 5, 6, 7, 7],
    );
    expect(
      (await upgraded.customSelect(
        'SELECT waveform_id FROM favorite_slots ORDER BY waveform_id',
      ).get()).map((row) => row.read<int>('waveform_id')),
      [4, 5, 6, 7],
    );

    final custom = await repository.getWaveformById(7);
    expect(custom, isNotNull);
    expect(custom!.name, '升级前自定义波形');
    expect(custom.channel, WaveformChannel.vibration);
    expect(custom.durationMs, 2000);
    expect(custom.kind, WaveformKind.custom);
    expect(custom.isBuiltIn, isFalse);
    expect(custom.keyframes, const [
      WaveformKeyframe(timeMs: 0, value: 25),
      WaveformKeyframe(timeMs: 1000, value: 80),
    ]);
    expect(
      await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
      contains(
        isA<dynamic>()
            .having((slot) => slot.page, 'page', 1)
            .having((slot) => slot.index, 'index', 0)
            .having((slot) => slot.waveformId, 'waveformId', 7),
      ),
    );
  });
}
