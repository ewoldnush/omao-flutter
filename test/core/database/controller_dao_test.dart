import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart';
import 'package:omao_app/core/database/daos/controller_dao.dart';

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
    test('official-catalog-state.is-a-single-updatable-cache-record', () async {
      expect(await database.db.controllerDao.getOfficialCatalogState(), isNull);

      await database.db.controllerDao.upsertOfficialCatalogState(
        OfficialCatalogStateCompanion.insert(
          source: const Value('bundled'),
          catalogRevision: const Value(2),
          catalogHash: const Value('hash-1'),
          lastSuccessfulRefreshAt: Value(DateTime(2026, 1, 1)),
        ),
      );
      await database.db.controllerDao.upsertOfficialCatalogState(
        OfficialCatalogStateCompanion.insert(
          source: const Value('remote'),
          catalogRevision: const Value(3),
          catalogHash: const Value('hash-2'),
          lastSuccessfulRefreshAt: Value(DateTime(2026, 1, 2)),
        ),
      );

      final state = await database.db.controllerDao.getOfficialCatalogState();
      expect(state?.id, 1);
      expect(state?.source, 'remote');
      expect(state?.catalogRevision, 3);
      expect(state?.catalogHash, 'hash-2');
    });

    test('device.storage.scope.dao.isolates-custom-waveform-names', () async {
      final oneDao = ControllerDao.scoped(
        database.db.controllerDao,
        'omao_one',
      );
      final mioDao = ControllerDao.scoped(
        database.db.controllerDao,
        'omao_mio',
      );
      Future<void> insertCustom(ControllerDao dao, String scope) async {
        await dao.insertWaveform(
          WaveformsCompanion.insert(
            waveformKey: 'custom:$scope-shared-name',
            name: '同名自定义波形',
            channel: 'swing',
            kind: const Value('custom'),
            isBuiltIn: const Value(false),
          ),
        );
      }

      await insertCustom(oneDao, 'omao_one');
      await insertCustom(mioDao, 'omao_mio');
      await oneDao.deduplicateCustomWaveformsAndEnsureNameIndex();

      final oneWaveforms = await oneDao.getAllWaveforms();
      final mioWaveforms = await mioDao.getAllWaveforms();
      expect(oneWaveforms, hasLength(1));
      expect(mioWaveforms, hasLength(1));
      expect(
        {
          oneWaveforms.single.waveform.configurationScope,
          mioWaveforms.single.waveform.configurationScope,
        },
        {'omao_one', 'omao_mio'},
      );

      await expectLater(
        insertCustom(oneDao, 'omao_one'),
        throwsA(isA<Exception>()),
      );
    });

    test('save.persists-keyframes', () async {
      final waveformId = await database.db.controllerDao.insertWaveform(
        WaveformsCompanion.insert(
          waveformKey: 'custom:dao-keyframe-test',
          name: '测试摇摆',
          channel: 'swing',
          durationMs: const Value(3000),
          kind: const Value('custom'),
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
          waveformId: secondWaveformId,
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

    test('usage-log.sync-state-and-empty-ids', () async {
      final firstId = await _insertUsageLog(
        database,
        startTime: DateTime(2026, 1, 1, 10),
      );
      final syncedId = await _insertUsageLog(
        database,
        startTime: DateTime(2026, 1, 1, 11),
        isSynced: true,
      );
      final lastId = await _insertUsageLog(
        database,
        startTime: DateTime(2026, 1, 1, 12),
      );

      expect(
        (await database.db.controllerDao.getUnsyncedLogs()).map(
          (log) => log.id,
        ),
        [firstId, lastId],
      );

      await database.db.controllerDao.markLogsSynced(const []);
      await database.db.controllerDao.deleteUsageLogs(const []);
      expect(
        (await database.db.select(database.db.usageLogs).get()).map(
          (log) => log.id,
        ),
        containsAll([firstId, syncedId, lastId]),
      );

      await database.db.controllerDao.markLogsSynced([firstId]);
      expect(
        (await database.db.controllerDao.getUnsyncedLogs()).map(
          (log) => log.id,
        ),
        [lastId],
      );

      await database.db.controllerDao.deleteUsageLogs([firstId, lastId]);
      expect(
        (await database.db.select(database.db.usageLogs).get()).map(
          (log) => log.id,
        ),
        [syncedId],
      );
    });
  });
}

Future<int> _insertWaveform(TestDatabase database, String name) {
  return database.db.controllerDao.insertWaveform(
    WaveformsCompanion.insert(
      waveformKey: 'custom:dao-$name',
      name: name,
      channel: 'swing',
      kind: const Value('custom'),
      isBuiltIn: const Value(false),
    ),
  );
}

Future<int> _insertUsageLog(
  TestDatabase database, {
  required DateTime startTime,
  bool isSynced = false,
}) async {
  await database.db.controllerDao.insertUsageLog(
    UsageLogsCompanion.insert(
      startTime: startTime,
      signalMode: 'swing',
      waveformId: 'waveform-1',
      intensityLevel: 50,
      durationMs: 1000,
      isSynced: Value(isSynced),
    ),
  );
  return (await (database.db.select(database.db.usageLogs)
        ..where((log) => log.startTime.equals(startTime))).getSingle())
      .id;
}
