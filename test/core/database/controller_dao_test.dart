import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart';

import '../../support/test_database.dart';
import '../../support/test_resources.dart';

void main() {
  late TestDatabase database;
  late TestResources resources;

  setUp(() {
    resources = TestResources();
    database = resources.own(TestDatabase(), (database) => database.close());
  });

  tearDown(() => resources.dispose());

  group('core.database.waveform', () {
    test('save.persists-keyframes', () async {
      final waveformId = await database.db.controllerDao.insertWaveform(
        WaveformsCompanion.insert(
          name: '测试摇摆',
          channel: 'swing',
          durationMs: const Value(3000),
          isBuiltIn: const Value(false),
        ),
      );
      await database.db.controllerDao.insertKeyframes([
        WaveformKeyframesCompanion.insert(
          waveformId: waveformId,
          timeMs: 3000,
          value: 60,
        ),
        WaveformKeyframesCompanion.insert(
          waveformId: waveformId,
          timeMs: 1000,
          value: 20,
        ),
      ]);

      final stored = await database.db.controllerDao.getWaveformById(
        waveformId,
      );

      expect(stored, isNotNull);
      expect(stored!.waveform.name, '测试摇摆');
      expect(stored.waveform.channel, 'swing');
      expect(stored.waveform.isBuiltIn, isFalse);
      expect(stored.keyframes.map((frame) => (frame.timeMs, frame.value)), [
        (1000, 20),
        (3000, 60),
      ]);
    });

    test('favorite-slot.page-update.preserves-other-pages', () async {
      final firstWaveformId = await _insertWaveform(database, '第一条');
      final secondWaveformId = await _insertWaveform(database, '第二条');
      await database.db.controllerDao.upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'swing',
          page: 1,
          slotIndex: 0,
          waveformId: firstWaveformId,
        ),
      );
      await database.db.controllerDao.upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'swing',
          page: 0,
          slotIndex: 0,
          waveformId: firstWaveformId,
        ),
      );

      await database.db.controllerDao.updateSlotsOnPage('swing', 0, [
        FavoriteSlotsCompanion.insert(
          channel: 'swing',
          page: 0,
          slotIndex: 0,
          waveformId: secondWaveformId,
        ),
      ]);

      final slots = await database.db.controllerDao.getFavoriteSlotsByChannel(
        'swing',
      );
      expect(
        slots.map((slot) => (slot.page, slot.slotIndex, slot.waveformId)),
        [(0, 0, secondWaveformId), (1, 0, firstWaveformId)],
      );
    });

    test('delete.cleans-dependents', () async {
      final waveformId = await _insertWaveform(database, '待删除');
      await database.db.controllerDao.insertKeyframes([
        WaveformKeyframesCompanion.insert(
          waveformId: waveformId,
          timeMs: 1000,
          value: 50,
        ),
      ]);
      await database.db.controllerDao.upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'swing',
          page: 0,
          slotIndex: 0,
          waveformId: waveformId,
        ),
      );

      await database.db.controllerDao.deleteWaveform(waveformId);

      expect(
        await database.db.controllerDao.getWaveformById(waveformId),
        isNull,
      );
      final remainingKeyframes =
          await (database.db.select(database.db.waveformKeyframes)
            ..where((frame) => frame.waveformId.equals(waveformId))).get();
      expect(remainingKeyframes, isEmpty);
      expect(
        await database.db.controllerDao.getFavoriteSlotsByChannel('swing'),
        isEmpty,
      );
    });
  });
}

Future<int> _insertWaveform(TestDatabase database, String name) {
  return database.db.controllerDao.insertWaveform(
    WaveformsCompanion.insert(name: name, channel: 'swing'),
  );
}
