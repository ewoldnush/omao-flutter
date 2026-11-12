import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart' hide FavoriteSlot;
import 'package:omao_app/features/controller/data/components/favorite_slot_plan_applier.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/favorite_slot_normalizer.dart';

import '../../../../support/test_database.dart';
import '../../../../support/test_resources.dart';

void main() {
  late TestDatabase database;
  late TestResources resources;

  setUp(() {
    resources = TestResources();
    database = resources.own(TestDatabase(), (database) => database.close());
  });
  tearDown(() => resources.dispose());

  test(
    'controller.favorite-slot-applier.replaces-only-the-planned-channel',
    () async {
      final swingOld = await _insertWaveform(
        database,
        WaveformChannel.swing,
        'old',
      );
      final swingNew = await _insertWaveform(
        database,
        WaveformChannel.swing,
        'new',
      );
      final vibration = await _insertWaveform(
        database,
        WaveformChannel.vibration,
        'vibration',
      );
      await _insertSlot(database, WaveformChannel.swing, swingOld);
      await _insertSlot(database, WaveformChannel.vibration, vibration);
      final applier = FavoriteSlotPlanApplier(database.controllerDaoFor());

      await database.controllerDaoFor().runInTransaction(
        () => applier.applyInTransaction(
          _appliedPlan(WaveformChannel.swing, [
            FavoriteSlot(
              channel: WaveformChannel.swing,
              page: 1,
              index: 2,
              waveformId: swingNew,
            ),
          ]),
        ),
      );

      final swing = await database.controllerDaoFor().getFavoriteSlotsByChannel(
        'swing',
      );
      final vibrationSlots = await database
          .controllerDaoFor()
          .getFavoriteSlotsByChannel('vibration');
      expect(swing, hasLength(1));
      expect(swing.single.waveformId, swingNew);
      expect(swing.single.page, 1);
      expect(swing.single.slotIndex, 2);
      expect(vibrationSlots.single.waveformId, vibration);
    },
  );

  test(
    'controller.favorite-slot-applier.applies-empty-plan-to-its-channel',
    () async {
      final swing = await _insertWaveform(
        database,
        WaveformChannel.swing,
        'empty',
      );
      final vibration = await _insertWaveform(
        database,
        WaveformChannel.vibration,
        'kept',
      );
      await _insertSlot(database, WaveformChannel.swing, swing);
      await _insertSlot(database, WaveformChannel.vibration, vibration);
      final applier = FavoriteSlotPlanApplier(database.controllerDaoFor());

      await database.controllerDaoFor().runInTransaction(
        () => applier.applyInTransaction(
          _appliedPlan(WaveformChannel.swing, const []),
        ),
      );

      expect(
        await database.controllerDaoFor().getFavoriteSlotsByChannel('swing'),
        isEmpty,
      );
      expect(
        (await database.controllerDaoFor().getFavoriteSlotsByChannel(
          'vibration',
        )).single.waveformId,
        vibration,
      );
    },
  );

  test(
    'controller.favorite-slot-applier.applies-two-channels-in-one-batch',
    () async {
      final swingOld = await _insertWaveform(
        database,
        WaveformChannel.swing,
        'batch-old',
      );
      final swingNew = await _insertWaveform(
        database,
        WaveformChannel.swing,
        'batch-new',
      );
      final vibrationOld = await _insertWaveform(
        database,
        WaveformChannel.vibration,
        'batch-old',
      );
      final vibrationNew = await _insertWaveform(
        database,
        WaveformChannel.vibration,
        'batch-new',
      );
      await _insertSlot(database, WaveformChannel.swing, swingOld);
      await _insertSlot(database, WaveformChannel.vibration, vibrationOld);
      final applier = FavoriteSlotPlanApplier(database.controllerDaoFor());

      await database.controllerDaoFor().runInTransaction(
        () => applier.applyAllInTransaction([
          _appliedPlan(WaveformChannel.swing, [
            FavoriteSlot(
              channel: WaveformChannel.swing,
              page: 0,
              index: 0,
              waveformId: swingNew,
            ),
          ]),
          _appliedPlan(WaveformChannel.vibration, [
            FavoriteSlot(
              channel: WaveformChannel.vibration,
              page: 0,
              index: 0,
              waveformId: vibrationNew,
            ),
          ]),
        ]),
      );

      expect(
        (await database.controllerDaoFor().getFavoriteSlotsByChannel(
          'swing',
        )).single.waveformId,
        swingNew,
      );
      expect(
        (await database.controllerDaoFor().getFavoriteSlotsByChannel(
          'vibration',
        )).single.waveformId,
        vibrationNew,
      );
    },
  );

  test('controller.favorite-slot-applier.empty-batch-is-a-no-op', () async {
    final swing = await _insertWaveform(
      database,
      WaveformChannel.swing,
      'no-op',
    );
    final vibration = await _insertWaveform(
      database,
      WaveformChannel.vibration,
      'no-op',
    );
    await _insertSlot(database, WaveformChannel.swing, swing);
    await _insertSlot(database, WaveformChannel.vibration, vibration);
    final applier = FavoriteSlotPlanApplier(database.controllerDaoFor());

    await database.controllerDaoFor().runInTransaction(
      () => applier.applyAllInTransaction(const []),
    );

    expect(
      (await database.controllerDaoFor().getFavoriteSlotsByChannel(
        'swing',
      )).single.waveformId,
      swing,
    );
    expect(
      (await database.controllerDaoFor().getFavoriteSlotsByChannel(
        'vibration',
      )).single.waveformId,
      vibration,
    );
  });

  test(
    'controller.favorite-slot-applier.rejects-invalid-plans-before-write',
    () async {
      final swing = await _insertWaveform(
        database,
        WaveformChannel.swing,
        'old',
      );
      await _insertSlot(database, WaveformChannel.swing, swing);
      final applier = FavoriteSlotPlanApplier(database.controllerDaoFor());
      final rejected = FavoriteSlotPlan(
        channel: WaveformChannel.swing,
        slots: const [],
        outcome: FavoriteSlotPlanOutcome.minimumSlotUnresolved,
      );
      final duplicateChannel = _appliedPlan(WaveformChannel.swing, const []);
      final mixedChannel = _appliedPlan(WaveformChannel.swing, [
        FavoriteSlot(
          channel: WaveformChannel.vibration,
          page: 0,
          index: 0,
          waveformId: swing,
        ),
      ]);

      await expectLater(
        database.controllerDaoFor().runInTransaction(
          () => applier.applyInTransaction(rejected),
        ),
        throwsStateError,
      );
      await expectLater(
        database.controllerDaoFor().runInTransaction(
          () => applier.applyAllInTransaction([
            _appliedPlan(WaveformChannel.swing, const []),
            duplicateChannel,
          ]),
        ),
        throwsArgumentError,
      );
      await expectLater(
        database.controllerDaoFor().runInTransaction(
          () => applier.applyInTransaction(mixedChannel),
        ),
        throwsArgumentError,
      );

      final stored = await database
          .controllerDaoFor()
          .getFavoriteSlotsByChannel('swing');
      expect(stored.single.waveformId, swing);
    },
  );

  test(
    'controller.favorite-slot-applier.database-failure-rolls-back-batch',
    () async {
      final swingOld = await _insertWaveform(
        database,
        WaveformChannel.swing,
        'old',
      );
      final swingNew = await _insertWaveform(
        database,
        WaveformChannel.swing,
        'new',
      );
      await _insertSlot(database, WaveformChannel.swing, swingOld);
      final applier = FavoriteSlotPlanApplier(database.controllerDaoFor());

      await expectLater(
        database.controllerDaoFor().runInTransaction(
          () => applier.applyAllInTransaction([
            _appliedPlan(WaveformChannel.swing, [
              FavoriteSlot(
                channel: WaveformChannel.swing,
                page: 0,
                index: 0,
                waveformId: swingNew,
              ),
            ]),
            _appliedPlan(WaveformChannel.vibration, const [
              FavoriteSlot(
                channel: WaveformChannel.vibration,
                page: 0,
                index: 0,
                waveformId: 999999,
              ),
            ]),
          ]),
        ),
        throwsA(isA<Exception>()),
      );

      final swing = await database.controllerDaoFor().getFavoriteSlotsByChannel(
        'swing',
      );
      expect(swing.single.waveformId, swingOld);
    },
  );
}

FavoriteSlotPlan _appliedPlan(
  WaveformChannel channel,
  Iterable<FavoriteSlot> slots,
) => FavoriteSlotPlan(
  channel: channel,
  slots: slots,
  outcome: FavoriteSlotPlanOutcome.applied,
);

Future<int> _insertWaveform(
  TestDatabase database,
  WaveformChannel channel,
  String suffix,
) => database.controllerDaoFor().insertWaveform(
  WaveformsCompanion.insert(
    waveformKey: 'official.${channel.name}.$suffix',
    name: '$suffix-${channel.name}',
    channel: channel.name,
    officialKey: Value('official.${channel.name}.$suffix'),
    contentRevision: const Value(1),
    isBuiltIn: const Value(true),
  ),
);

Future<void> _insertSlot(
  TestDatabase database,
  WaveformChannel channel,
  int waveformId,
) => database.controllerDaoFor().upsertFavoriteSlot(
  FavoriteSlotsCompanion.insert(
    channel: channel.name,
    page: 0,
    slotIndex: 0,
    waveformId: waveformId,
  ),
);
