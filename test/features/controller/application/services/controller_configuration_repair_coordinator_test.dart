import 'package:drift/drift.dart' show Value, Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart'
    hide FavoriteSlot, Waveform, WaveformKeyframe;
import 'package:omao_app/features/controller/application/services/controller_configuration_repair_coordinator.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/official_catalog_snapshot_validator.dart';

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
    'controller.configuration-repair.reconciles-authority-removes-wrong-channel-row-and-restores-slots',
    () async {
      final authority = _authority();
      final wrongId = await _insert(
        database,
        _official(
          id: 0,
          key: 'official.swing.one',
          channel: WaveformChannel.vibration,
          name: 'wrong channel',
        ),
      );
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'vibration',
          page: 0,
          slotIndex: 0,
          waveformId: wrongId,
        ),
      );
      final coordinator = ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      );

      final summary = await coordinator.repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: authority,
          slotPolicy:
              ControllerConfigurationSlotPolicy
                  .ensureAuthorityDefaultsWhenEmpty,
          targetChannels: WaveformChannel.values.toSet(),
          authorityDefaultWaveformKeysByChannel: const {
            WaveformChannel.swing: ['official.swing.one'],
            WaveformChannel.vibration: ['official.vibration.one'],
          },
          catalogState: const OfficialCatalogStateWrite(
            source: 'bundled',
            catalogRevision: 1,
            catalogHash: 'catalog-hash',
          ),
        ),
      );

      expect(
        await database.controllerDaoFor().getWaveformById(wrongId),
        isNull,
      );
      final swing = await database.controllerDaoFor().getWaveformsByChannel(
        'swing',
      );
      final vibration = await database.controllerDaoFor().getWaveformsByChannel(
        'vibration',
      );
      expect(swing.single.waveform.waveformKey, 'official.swing.one');
      expect(vibration.single.waveform.waveformKey, 'official.vibration.one');
      expect(
        (await database.controllerDaoFor().getFavoriteSlotsByChannel(
          'swing',
        )).single.waveformId,
        swing.single.waveform.id,
      );
      expect(
        (await database.controllerDaoFor().getFavoriteSlotsByChannel(
          'vibration',
        )).single.waveformId,
        vibration.single.waveform.id,
      );
      expect(
        summary.usedAuthorityDefaultChannels,
        WaveformChannel.values.toSet(),
      );
      expect(summary.catalogStateWritten, isTrue);
      expect(
        (await database.controllerDaoFor().getOfficialCatalogState())!
            .catalogHash,
        'catalog-hash',
      );
    },
  );

  test(
    'controller.configuration-repair.disabled-catalog-cleans-invalid-target-slots-without-touching-other-channel',
    () async {
      final vibrationId = await _insert(
        database,
        _custom(
          id: 0,
          key: 'custom:vibration',
          channel: WaveformChannel.vibration,
        ),
      );
      final swingId = await _insert(
        database,
        _custom(id: 0, key: 'custom:swing', channel: WaveformChannel.swing),
      );
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'swing',
          page: 0,
          slotIndex: 0,
          waveformId: vibrationId,
        ),
      );
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'vibration',
          page: 0,
          slotIndex: 0,
          waveformId: swingId,
        ),
      );
      final coordinator = ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      );

      final summary = await coordinator.repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: false,
          slotPolicy: ControllerConfigurationSlotPolicy.preserveIfPossible,
          targetChannels: {WaveformChannel.swing},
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
        swingId,
      );
      expect(
        await database.controllerDaoFor().getWaveformById(swingId),
        isNotNull,
      );
      expect(summary.catalogPlan, isNull);
      expect(summary.repairedChannels, {WaveformChannel.swing});
    },
  );

  test(
    'controller.configuration-repair.repairs-deleted-waveform-references-in-a-channel-outside-the-request-target',
    () async {
      final wrongId = await _insert(
        database,
        _official(
          id: 0,
          key: 'official.swing.one',
          channel: WaveformChannel.vibration,
          name: 'wrong channel',
        ),
      );
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'vibration',
          page: 0,
          slotIndex: 0,
          waveformId: wrongId,
        ),
      );
      final coordinator = ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      );

      final summary = await coordinator.repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: _authority(),
          slotPolicy: ControllerConfigurationSlotPolicy.preserveIfPossible,
          targetChannels: {WaveformChannel.swing},
        ),
      );

      expect(
        await database.controllerDaoFor().getWaveformById(wrongId),
        isNull,
      );
      expect(
        await database.controllerDaoFor().getFavoriteSlotsByChannel(
          'vibration',
        ),
        isEmpty,
      );
      expect(summary.repairedChannels, {
        WaveformChannel.swing,
        WaveformChannel.vibration,
      });
    },
  );

  test(
    'controller.configuration-repair.updates-an-existing-official-row-in-place-and-keeps-its-slot-id',
    () async {
      final localId = await _insert(
        database,
        _official(
          id: 0,
          key: 'official.swing.one',
          channel: WaveformChannel.swing,
          name: 'outdated name',
        ),
      );
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'swing',
          page: 0,
          slotIndex: 0,
          waveformId: localId,
        ),
      );
      final coordinator = ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      );

      final summary = await coordinator.repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: _authority(),
          slotPolicy: ControllerConfigurationSlotPolicy.preserveIfPossible,
          targetChannels: WaveformChannel.values.toSet(),
        ),
      );

      final updated = await database.controllerDaoFor().getWaveformById(
        localId,
      );
      expect(updated!.waveform.name, 'swing one');
      expect(
        (await database.controllerDaoFor().getFavoriteSlotsByChannel(
          'swing',
        )).single.waveformId,
        localId,
      );
      expect(summary.catalogPlan!.updateInPlace.single.waveformId, localId);
    },
  );

  test(
    'controller.configuration-repair.fails-when-empty-and-keeps-transaction-unchanged',
    () async {
      final id = await _insert(
        database,
        _custom(id: 0, key: 'custom:swing', channel: WaveformChannel.swing),
      );
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'swing',
          page: 0,
          slotIndex: 0,
          waveformId: id,
        ),
      );
      final coordinator = ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      );

      await expectLater(
        coordinator.repairInTransaction(
          ControllerConfigurationRepairRequest(
            catalogReconciliation: false,
            slotPolicy: ControllerConfigurationSlotPolicy.failWhenEmpty,
            targetChannels: {WaveformChannel.vibration},
          ),
        ),
        throwsStateError,
      );

      expect(
        (await database.controllerDaoFor().getFavoriteSlotsByChannel(
          'swing',
        )).single.waveformId,
        id,
      );
      expect(
        await database.controllerDaoFor().getWaveformsByChannel('vibration'),
        isEmpty,
      );
    },
  );

  test(
    'controller.configuration-repair.explicit-reset-requires-authorization-before-opening-a-transaction',
    () async {
      expect(
        () => ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: _authority(),
          slotPolicy:
              ControllerConfigurationSlotPolicy
                  .explicitResetToAuthorityDefaults,
          targetChannels: WaveformChannel.values.toSet(),
        ),
        throwsArgumentError,
      );
    },
  );

  test(
    'controller.configuration-repair.ensure-authority-defaults-when-empty-requires-an-authority',
    () {
      expect(
        () => ControllerConfigurationRepairRequest(
          catalogReconciliation: false,
          slotPolicy:
              ControllerConfigurationSlotPolicy
                  .ensureAuthorityDefaultsWhenEmpty,
          targetChannels: {WaveformChannel.swing},
        ),
        throwsArgumentError,
      );
    },
  );

  test(
    'controller.configuration-repair.explicit-reset-rebuilds-only-target-channel-from-authority-default-order',
    () async {
      final authority = _authority(twoSwing: true);
      final vibrationId = await _insert(
        database,
        _custom(
          id: 0,
          key: 'custom:vibration',
          channel: WaveformChannel.vibration,
        ),
      );
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'vibration',
          page: 0,
          slotIndex: 0,
          waveformId: vibrationId,
        ),
      );
      final coordinator = ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      );

      final summary = await coordinator.repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: authority,
          slotPolicy:
              ControllerConfigurationSlotPolicy
                  .explicitResetToAuthorityDefaults,
          targetChannels: {WaveformChannel.swing},
          resetAuthorized: true,
        ),
      );

      final swingSlots = await database
          .controllerDaoFor()
          .getFavoriteSlotsByChannel('swing');
      expect(swingSlots.map((slot) => slot.slotIndex), [0, 1]);
      expect(
        (await database.controllerDaoFor().getFavoriteSlotsByChannel(
          'vibration',
        )).single.waveformId,
        vibrationId,
      );
      expect(summary.repairedChannels, {WaveformChannel.swing});
    },
  );

  test(
    'controller.configuration-repair.request.rejects-incompatible-catalog-and-reset-combinations',
    () {
      final authority = _authority();
      expect(
        () => ControllerConfigurationRepairRequest(
          catalogReconciliation: false,
          slotPolicy: ControllerConfigurationSlotPolicy.preserveIfPossible,
          targetChannels: const {},
        ),
        throwsArgumentError,
      );
      expect(
        () => ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          slotPolicy: ControllerConfigurationSlotPolicy.preserveIfPossible,
          targetChannels: {WaveformChannel.swing},
        ),
        throwsArgumentError,
      );
      expect(
        () => ControllerConfigurationRepairRequest(
          catalogReconciliation: false,
          authority: authority,
          slotPolicy: ControllerConfigurationSlotPolicy.preserveIfPossible,
          targetChannels: {WaveformChannel.swing},
        ),
        throwsArgumentError,
      );
      expect(
        () => ControllerConfigurationRepairRequest(
          catalogReconciliation: false,
          catalogState: const OfficialCatalogStateWrite(
            source: 'x',
            catalogRevision: 1,
            catalogHash: 'h',
          ),
          slotPolicy: ControllerConfigurationSlotPolicy.preserveIfPossible,
          targetChannels: {WaveformChannel.swing},
        ),
        throwsArgumentError,
      );
      expect(
        () => ControllerConfigurationRepairRequest(
          catalogReconciliation: false,
          resetAuthorized: true,
          slotPolicy:
              ControllerConfigurationSlotPolicy
                  .explicitResetToAuthorityDefaults,
          targetChannels: {WaveformChannel.swing},
        ),
        throwsArgumentError,
      );
    },
  );

  test(
    'controller.configuration-repair.request-and-summary.snapshot-mutable-inputs',
    () async {
      final channels = {WaveformChannel.swing};
      final defaults = <WaveformChannel, List<String>>{};
      final aliases = <String, String>{};
      final request = ControllerConfigurationRepairRequest(
        catalogReconciliation: false,
        slotPolicy: ControllerConfigurationSlotPolicy.preserveIfPossible,
        targetChannels: channels,
        authorityDefaultWaveformKeysByChannel: defaults,
        legacyOfficialKeyAliases: aliases,
      );
      channels.add(WaveformChannel.vibration);
      defaults[WaveformChannel.swing] = ['x'];
      aliases['x'] = 'y';
      expect(request.targetChannels, {WaveformChannel.swing});
      expect(request.authorityDefaultWaveformKeysByChannel, isEmpty);
      expect(request.legacyOfficialKeyAliases, isEmpty);
      final summary = await ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      ).repairInTransaction(request);
      expect(() => summary.waveformIdsByKey['x'] = 1, throwsUnsupportedError);
      expect(
        () => summary.repairedChannels.add(WaveformChannel.vibration),
        throwsUnsupportedError,
      );
    },
  );

  test(
    'controller.configuration-repair.catalog-reconciliation.inserts-all-missing-authority-rows',
    () async {
      final customId = await _insert(
        database,
        _custom(id: 0, key: 'custom:kept', channel: WaveformChannel.swing),
      );
      final summary = await ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      ).repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: _authority(),
          slotPolicy: ControllerConfigurationSlotPolicy.preserveIfPossible,
          targetChannels: {WaveformChannel.swing},
        ),
      );
      expect(
        summary.waveformIdsByKey.keys,
        containsAll([
          'official.swing.one',
          'official.vibration.one',
          'custom:kept',
        ]),
      );
      expect(
        await database.controllerDaoFor().getWaveformById(customId),
        isNotNull,
      );
      expect(
        await database.controllerDaoFor().getFavoriteSlotsByChannel(
          'vibration',
        ),
        isEmpty,
      );
    },
  );

  test(
    'controller.configuration-repair.ensure-authority-defaults-when-empty.rejects-missing-or-unknown-defaults',
    () async {
      final coordinator = ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      );
      for (final defaults in const [
        <WaveformChannel, List<String>>{},
        {
          WaveformChannel.swing: ['official.swing.missing'],
        },
      ]) {
        await expectLater(
          coordinator.repairInTransaction(
            ControllerConfigurationRepairRequest(
              catalogReconciliation: true,
              authority: _authority(),
              slotPolicy:
                  ControllerConfigurationSlotPolicy
                      .ensureAuthorityDefaultsWhenEmpty,
              targetChannels: {WaveformChannel.swing},
              authorityDefaultWaveformKeysByChannel: defaults,
            ),
          ),
          throwsStateError,
        );
        expect(await database.controllerDaoFor().getAllWaveforms(), isEmpty);
      }
    },
  );

  test(
    'controller.configuration-repair.ensure-authority-defaults-when-empty.rejects-cross-channel-defaults',
    () async {
      await expectLater(
        ControllerConfigurationRepairCoordinator(
          database.controllerDaoFor(),
        ).repairInTransaction(
          ControllerConfigurationRepairRequest(
            catalogReconciliation: true,
            authority: _authority(),
            slotPolicy:
                ControllerConfigurationSlotPolicy
                    .ensureAuthorityDefaultsWhenEmpty,
            targetChannels: {WaveformChannel.swing},
            authorityDefaultWaveformKeysByChannel: const {
              WaveformChannel.swing: ['official.vibration.one'],
            },
          ),
        ),
        throwsStateError,
      );
      expect(await database.controllerDaoFor().getAllWaveforms(), isEmpty);
    },
  );

  test(
    'controller.configuration-repair.fail-when-empty.rolls-back-prior-catalog-writes',
    () async {
      await expectLater(
        ControllerConfigurationRepairCoordinator(
          database.controllerDaoFor(),
        ).repairInTransaction(
          ControllerConfigurationRepairRequest(
            catalogReconciliation: true,
            authority: _authority(),
            slotPolicy: ControllerConfigurationSlotPolicy.failWhenEmpty,
            targetChannels: {WaveformChannel.swing},
            catalogState: const OfficialCatalogStateWrite(
              source: 'bundled',
              catalogRevision: 1,
              catalogHash: 'hash',
            ),
          ),
        ),
        throwsStateError,
      );
      expect(await database.controllerDaoFor().getAllWaveforms(), isEmpty);
      expect(
        await database.controllerDaoFor().getOfficialCatalogState(),
        isNull,
      );
    },
  );

  test(
    'controller.configuration-repair.catalog-state.writes-when-applied-identity-changes-or-catalog-mutates',
    () async {
      final coordinator = ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      );
      final base = ControllerConfigurationRepairRequest(
        catalogReconciliation: true,
        authority: _authority(),
        slotPolicy: ControllerConfigurationSlotPolicy.preserveIfPossible,
        targetChannels: WaveformChannel.values.toSet(),
      );
      expect(
        (await coordinator.repairInTransaction(base)).catalogStateWritten,
        isFalse,
      );
      expect(
        await database.controllerDaoFor().getOfficialCatalogState(),
        isNull,
      );
      final metadataOnlySummary = await coordinator.repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: _authority(),
          slotPolicy: ControllerConfigurationSlotPolicy.preserveIfPossible,
          targetChannels: WaveformChannel.values.toSet(),
          catalogState: const OfficialCatalogStateWrite(
            source: 'remote',
            catalogRevision: 2,
            catalogHash: 'h2',
          ),
        ),
      );
      expect(metadataOnlySummary.catalogStateWritten, isTrue);
      final swingId =
          (await database.controllerDaoFor().getWaveformsByChannel(
            WaveformChannel.swing.name,
          )).single.waveform.id;
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: WaveformChannel.swing.name,
          page: 0,
          slotIndex: 2,
          waveformId: swingId,
        ),
      );
      final noChangeSummary = await coordinator.repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: _authority(),
          slotPolicy: ControllerConfigurationSlotPolicy.preserveIfPossible,
          targetChannels: WaveformChannel.values.toSet(),
          catalogState: const OfficialCatalogStateWrite(
            source: 'remote',
            catalogRevision: 2,
            catalogHash: 'h2',
          ),
        ),
      );
      expect(noChangeSummary.catalogStateWritten, isFalse);
      expect(
        (await database.controllerDaoFor().getOfficialCatalogState())!
            .catalogHash,
        'h2',
      );
      expect(
        (await database.controllerDaoFor().getFavoriteSlotsByChannel(
          WaveformChannel.swing.name,
        )).single.slotIndex,
        0,
      );
      final summary = await coordinator.repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: _authority(swingName: 'updated swing one'),
          slotPolicy: ControllerConfigurationSlotPolicy.preserveIfPossible,
          targetChannels: WaveformChannel.values.toSet(),
          catalogState: const OfficialCatalogStateWrite(
            source: 'remote',
            catalogRevision: 2,
            catalogHash: 'h2',
          ),
        ),
      );
      expect(summary.catalogStateWritten, isTrue);
      final state = await database.controllerDaoFor().getOfficialCatalogState();
      expect(
        (state!.source, state.catalogRevision, state.catalogHash),
        ('remote', 2, 'h2'),
      );
    },
  );

  test(
    'controller.configuration-repair.catalog-state.invalid-metadata-rolls-back-all-writes',
    () async {
      await expectLater(
        ControllerConfigurationRepairCoordinator(
          database.controllerDaoFor(),
        ).repairInTransaction(
          ControllerConfigurationRepairRequest(
            catalogReconciliation: true,
            authority: _authority(),
            slotPolicy: ControllerConfigurationSlotPolicy.preserveIfPossible,
            targetChannels: WaveformChannel.values.toSet(),
            catalogState: const OfficialCatalogStateWrite(
              source: '',
              catalogRevision: 0,
              catalogHash: '',
            ),
          ),
        ),
        throwsArgumentError,
      );
      expect(await database.controllerDaoFor().getAllWaveforms(), isEmpty);
    },
  );

  test(
    'controller.configuration-repair.catalog-reconciliation.applies-legacy-key-alias-before-diff',
    () async {
      final id = await _insertHistorical(
        database,
        waveformKey: 'official.swing.retired',
      );
      await ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      ).repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: _authority(),
          legacyOfficialKeyAliases: const {
            'official.swing.retired': 'official.swing.one',
          },
          slotPolicy: ControllerConfigurationSlotPolicy.preserveIfPossible,
          targetChannels: {WaveformChannel.swing},
        ),
      );
      final row = await database.controllerDaoFor().getWaveformById(id);
      expect(
        (row!.waveform.waveformKey, row.waveform.kind),
        ('official.swing.one', 'official'),
      );
    },
  );

  test(
    'controller.configuration-repair.catalog-reconciliation.deletes-unrecognized-official-history-and-its-slots',
    () async {
      final id = await _insertHistorical(
        database,
        waveformKey: 'official.swing.removed',
      );
      final customId = await _insert(
        database,
        _custom(id: 0, key: 'custom:kept', channel: WaveformChannel.swing),
      );
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'swing',
          page: 0,
          slotIndex: 0,
          waveformId: id,
        ),
      );
      await ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      ).repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: _authority(),
          slotPolicy: ControllerConfigurationSlotPolicy.preserveIfPossible,
          targetChannels: {WaveformChannel.swing},
        ),
      );
      expect(await database.controllerDaoFor().getWaveformById(id), isNull);
      expect(
        await database.controllerDaoFor().getWaveformById(customId),
        isNotNull,
      );
      expect(
        await database.controllerDaoFor().getFavoriteSlotsByChannel('swing'),
        isEmpty,
      );
    },
  );

  test(
    'controller.configuration-repair.catalog-reconciliation.remaps-same-channel-duplicate-slots-before-delete',
    () async {
      final first = await _insertHistorical(
        database,
        waveformKey: 'custom:old-one',
        officialKey: 'official.swing.one',
      );
      final second = await _insertHistorical(
        database,
        waveformKey: 'custom:old-two',
        officialKey: 'official.swing.one',
      );
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'swing',
          page: 0,
          slotIndex: 0,
          waveformId: first,
        ),
      );
      await ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      ).repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: _authority(),
          slotPolicy: ControllerConfigurationSlotPolicy.preserveIfPossible,
          targetChannels: {WaveformChannel.swing},
        ),
      );
      expect(await database.controllerDaoFor().getWaveformById(first), isNull);
      expect(
        (await database.controllerDaoFor().getWaveformById(
          second,
        ))!.waveform.waveformKey,
        'official.swing.one',
      );
      expect(
        (await database.controllerDaoFor().getFavoriteSlotsByChannel(
          'swing',
        )).single.waveformId,
        second,
      );
    },
  );

  test(
    'controller.configuration-repair.preserve-normalizes-valid-target-slots',
    () async {
      final a = await _insert(
        database,
        _custom(id: 0, key: 'custom:a', channel: WaveformChannel.swing),
      );
      final b = await _insert(
        database,
        _custom(id: 0, key: 'custom:b', channel: WaveformChannel.swing),
      );
      final vibration = await _insert(
        database,
        _custom(id: 0, key: 'custom:v', channel: WaveformChannel.vibration),
      );
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'swing',
          page: 0,
          slotIndex: 1,
          waveformId: a,
        ),
      );
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'swing',
          page: 0,
          slotIndex: 3,
          waveformId: b,
        ),
      );
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'vibration',
          page: 0,
          slotIndex: 2,
          waveformId: vibration,
        ),
      );
      await ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      ).repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: false,
          slotPolicy: ControllerConfigurationSlotPolicy.preserveIfPossible,
          targetChannels: {WaveformChannel.swing},
        ),
      );
      final slots = await database.controllerDaoFor().getFavoriteSlotsByChannel(
        'swing',
      );
      expect(slots.map((slot) => (slot.slotIndex, slot.waveformId)), [
        (0, a),
        (1, b),
      ]);
      expect(
        (await database.controllerDaoFor().getFavoriteSlotsByChannel(
          'vibration',
        )).single.slotIndex,
        2,
      );
    },
  );

  test(
    'controller.configuration-repair.transaction.rolls-back-on-mid-write-database-failure',
    () async {
      await database.db.customStatement(
        "CREATE TRIGGER fail_repair_slot BEFORE INSERT ON favorite_slots BEGIN SELECT RAISE(ABORT, 'fail'); END",
      );
      await expectLater(
        ControllerConfigurationRepairCoordinator(
          database.controllerDaoFor(),
        ).repairInTransaction(
          ControllerConfigurationRepairRequest(
            catalogReconciliation: true,
            authority: _authority(),
            slotPolicy:
                ControllerConfigurationSlotPolicy
                    .ensureAuthorityDefaultsWhenEmpty,
            targetChannels: WaveformChannel.values.toSet(),
            authorityDefaultWaveformKeysByChannel: const {
              WaveformChannel.swing: ['official.swing.one'],
              WaveformChannel.vibration: ['official.vibration.one'],
            },
            catalogState: const OfficialCatalogStateWrite(
              source: 'bundled',
              catalogRevision: 1,
              catalogHash: 'h',
            ),
          ),
        ),
        throwsA(isA<Exception>()),
      );
      expect(await database.controllerDaoFor().getAllWaveforms(), isEmpty);
      expect(
        await database.controllerDaoFor().getOfficialCatalogState(),
        isNull,
      );
    },
  );

  test(
    'controller.configuration-repair.summary.reports-final-plans-and-authority-default-channels',
    () async {
      final summary = await ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      ).repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: _authority(),
          slotPolicy:
              ControllerConfigurationSlotPolicy
                  .ensureAuthorityDefaultsWhenEmpty,
          targetChannels: WaveformChannel.values.toSet(),
          authorityDefaultWaveformKeysByChannel: const {
            WaveformChannel.swing: ['official.swing.one'],
            WaveformChannel.vibration: ['official.vibration.one'],
          },
        ),
      );
      expect(summary.catalogPlan, isNotNull);
      expect(
        summary.waveformIdsByKey.keys,
        containsAll(['official.swing.one', 'official.vibration.one']),
      );
      expect(summary.repairedChannels, WaveformChannel.values.toSet());
      expect(
        summary.usedAuthorityDefaultChannels,
        WaveformChannel.values.toSet(),
      );
    },
  );

  test(
    'controller.configuration-repair.empty-channel-restores-full-authority-default-layout-without-touching-valid-other-channel',
    () async {
      final authority = _authority(swingCount: 12);
      final vibrationId = await _insert(
        database,
        _custom(
          id: 0,
          key: 'custom:vibration',
          channel: WaveformChannel.vibration,
        ),
      );
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'vibration',
          page: 0,
          slotIndex: 0,
          waveformId: vibrationId,
        ),
      );

      final summary = await ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      ).repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: authority,
          slotPolicy:
              ControllerConfigurationSlotPolicy
                  .ensureAuthorityDefaultsWhenEmpty,
          targetChannels: WaveformChannel.values.toSet(),
          authorityDefaultWaveformKeysByChannel: {
            WaveformChannel.swing: [
              for (var index = 1; index <= 12; index++)
                index == 1 ? 'official.swing.one' : 'official.swing.$index',
            ],
            WaveformChannel.vibration: const ['official.vibration.one'],
          },
        ),
      );

      final swing = await database.controllerDaoFor().getFavoriteSlotsByChannel(
        'swing',
      );
      expect(swing, hasLength(12));
      expect(swing.map((slot) => (slot.page, slot.slotIndex)), [
        for (var index = 0; index < 12; index++) (index ~/ 4, index % 4),
      ]);
      expect(
        await database.controllerDaoFor().getFavoriteSlotsByChannel(
          'vibration',
        ),
        hasLength(1),
      );
      expect(summary.usedAuthorityDefaultChannels, {WaveformChannel.swing});
    },
  );

  test(
    'controller.configuration-repair.explicit-reset-compacts-authority-defaults-across-pages',
    () async {
      await ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      ).repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: _authority(swingCount: 5),
          slotPolicy:
              ControllerConfigurationSlotPolicy
                  .explicitResetToAuthorityDefaults,
          targetChannels: {WaveformChannel.swing},
          resetAuthorized: true,
        ),
      );
      final slots = await database.controllerDaoFor().getFavoriteSlotsByChannel(
        'swing',
      );
      expect(slots.map((slot) => (slot.page, slot.slotIndex)), [
        (0, 0),
        (0, 1),
        (0, 2),
        (0, 3),
        (1, 0),
      ]);
    },
  );

  test(
    'controller.configuration-repair.custom-audit-deletes-invalid-custom-and-plans-slots-after-its-impact',
    () async {
      final invalidCustomId = await _insert(
        database,
        _custom(
          id: 0,
          key: 'custom:invalid',
          channel: WaveformChannel.swing,
        ).copyWith(name: ' '),
      );
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'swing',
          page: 0,
          slotIndex: 0,
          waveformId: invalidCustomId,
        ),
      );

      final summary = await ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      ).repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: false,
          customIntegrityAudit: true,
          slotPolicy: ControllerConfigurationSlotPolicy.preserveIfPossible,
          targetChannels: {WaveformChannel.swing},
        ),
      );

      expect(
        await database.controllerDaoFor().getWaveformById(invalidCustomId),
        isNull,
      );
      expect(
        await database.controllerDaoFor().getFavoriteSlotsByChannel('swing'),
        isEmpty,
      );
      expect(summary.customIntegrityPlan!.deleteWaveformIds, {invalidCustomId});
      expect(summary.slotPlansByChannel[WaveformChannel.swing]!.slots, isEmpty);
    },
  );

  test(
    'controller.configuration-repair.audits-unknown-persisted-enums-before-domain-mapping',
    () async {
      final unknownKindId = await _insertHistorical(
        database,
        waveformKey: 'custom:unknown-kind',
        kind: 'legacy',
      );
      final unknownChannelId = await _insertHistorical(
        database,
        waveformKey: 'custom:unknown-channel',
        channel: 'pulse',
      );
      final validId = await _insert(
        database,
        _custom(id: 0, key: 'custom:valid', channel: WaveformChannel.vibration),
      );
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'swing',
          page: 0,
          slotIndex: 0,
          waveformId: unknownKindId,
        ),
      );
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'vibration',
          page: 0,
          slotIndex: 0,
          waveformId: validId,
        ),
      );

      final summary = await ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      ).repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: false,
          slotPolicy: ControllerConfigurationSlotPolicy.preserveIfPossible,
          targetChannels: WaveformChannel.values.toSet(),
        ),
      );

      expect(
        await database.controllerDaoFor().getWaveformById(unknownKindId),
        isNull,
      );
      expect(
        await database.controllerDaoFor().getWaveformById(unknownChannelId),
        isNull,
      );
      expect(
        await database.controllerDaoFor().getWaveformById(validId),
        isNotNull,
      );
      expect(
        await database.controllerDaoFor().getFavoriteSlotsByChannel('swing'),
        isEmpty,
      );
      expect(
        (await database.controllerDaoFor().getFavoriteSlotsByChannel(
          'vibration',
        )).single.waveformId,
        validId,
      );
      expect(summary.repairedChannels, WaveformChannel.values.toSet());
    },
  );

  test(
    'controller.configuration-repair.audits-unknown-persisted-slot-channel-by-id',
    () async {
      final waveformId = await _insert(
        database,
        _custom(
          id: 0,
          key: 'custom:referenced-by-rejected-slot',
          channel: WaveformChannel.swing,
        ),
      );
      final keptSlotWaveformId = await _insert(
        database,
        _custom(
          id: 0,
          key: 'custom:kept-slot',
          channel: WaveformChannel.vibration,
        ),
      );
      final rejectedSlotId = await _insertHistoricalSlot(
        database,
        channel: 'pulse',
        waveformId: waveformId,
      );
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'vibration',
          page: 0,
          slotIndex: 0,
          waveformId: keptSlotWaveformId,
        ),
      );

      await ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      ).repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: false,
          slotPolicy: ControllerConfigurationSlotPolicy.preserveIfPossible,
          targetChannels: {WaveformChannel.swing},
        ),
      );

      final rejectedSlot =
          await database.db
              .customSelect(
                'SELECT id FROM favorite_slots WHERE id = ?',
                variables: [Variable.withInt(rejectedSlotId)],
              )
              .getSingleOrNull();
      expect(rejectedSlot, isNull);
      expect(
        await database.controllerDaoFor().getWaveformById(waveformId),
        isNotNull,
      );
      expect(
        (await database.controllerDaoFor().getFavoriteSlotsByChannel(
          'vibration',
        )).single.waveformId,
        keptSlotWaveformId,
      );
    },
  );

  test(
    'controller.configuration-repair.audit-deleted-waveform-restores-authority-defaults',
    () async {
      final badId = await _insertHistorical(
        database,
        waveformKey: 'custom:unknown-kind',
        kind: 'legacy',
      );
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'swing',
          page: 0,
          slotIndex: 0,
          waveformId: badId,
        ),
      );

      final summary = await ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      ).repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: _authority(),
          slotPolicy:
              ControllerConfigurationSlotPolicy
                  .ensureAuthorityDefaultsWhenEmpty,
          targetChannels: WaveformChannel.values.toSet(),
          authorityDefaultWaveformKeysByChannel: const {
            WaveformChannel.swing: ['official.swing.one'],
            WaveformChannel.vibration: ['official.vibration.one'],
          },
        ),
      );

      expect(await database.controllerDaoFor().getWaveformById(badId), isNull);
      final swing = await database.controllerDaoFor().getWaveformsByChannel(
        'swing',
      );
      expect(
        (await database.controllerDaoFor().getFavoriteSlotsByChannel(
          'swing',
        )).single.waveformId,
        swing.single.waveform.id,
      );
      expect(
        summary.usedAuthorityDefaultChannels,
        WaveformChannel.values.toSet(),
      );
    },
  );

  test(
    'controller.configuration-repair.audit-cleanup-rolls-back-when-later-slot-planning-fails',
    () async {
      final badId = await _insertHistorical(
        database,
        waveformKey: 'custom:unknown-kind',
        kind: 'legacy',
      );
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'swing',
          page: 0,
          slotIndex: 0,
          waveformId: badId,
        ),
      );

      await expectLater(
        ControllerConfigurationRepairCoordinator(
          database.controllerDaoFor(),
        ).repairInTransaction(
          ControllerConfigurationRepairRequest(
            catalogReconciliation: false,
            slotPolicy: ControllerConfigurationSlotPolicy.failWhenEmpty,
            targetChannels: {WaveformChannel.swing},
          ),
        ),
        throwsStateError,
      );

      expect(
        await database.controllerDaoFor().getWaveformById(badId),
        isNotNull,
      );
      expect(
        (await database.controllerDaoFor().getFavoriteSlotsByChannel(
          'swing',
        )).single.waveformId,
        badId,
      );
    },
  );

  test(
    'controller.configuration-repair.full-reset-replaces-all-controller-configuration-with-authority-defaults',
    () async {
      final oldCustomId = await _insert(
        database,
        _custom(id: 0, key: 'custom:remove', channel: WaveformChannel.swing),
      );
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'swing',
          page: 0,
          slotIndex: 0,
          waveformId: oldCustomId,
        ),
      );
      await database.controllerDaoFor().upsertWaveformConfigSyncState(
        WaveformConfigSyncStatesCompanion.insert(channel: 'swing'),
      );
      await database.controllerDaoFor().upsertOfficialCatalogState(
        OfficialCatalogStateCompanion.insert(
          source: const Value('old'),
          catalogRevision: const Value(1),
          catalogHash: const Value('old-hash'),
          lastSuccessfulRefreshAt: Value(DateTime.utc(2025)),
        ),
      );
      final authority = _authority(twoSwing: true);

      final summary = await ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      ).repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: authority,
          customIntegrityAudit: false,
          slotPolicy:
              ControllerConfigurationSlotPolicy
                  .explicitResetToAuthorityDefaults,
          targetChannels: WaveformChannel.values.toSet(),
          catalogState: const OfficialCatalogStateWrite(
            source: 'remoteCache',
            catalogRevision: 9,
            catalogHash: 'authority-hash',
          ),
          resetMode:
              ControllerConfigurationResetMode.rebuildAllToAuthorityDefaults,
          resetAuthorized: true,
        ),
      );

      expect(
        await database.controllerDaoFor().getWaveformById(oldCustomId),
        isNull,
      );
      final waveforms = await database.controllerDaoFor().getAllWaveforms();
      expect(waveforms.map((row) => row.waveform.waveformKey), {
        'official.swing.one',
        'official.swing.2',
        'official.vibration.one',
      });
      expect(
        await database.controllerDaoFor().getWaveformConfigSyncState('swing'),
        isNull,
      );
      final swingSlots = await database
          .controllerDaoFor()
          .getFavoriteSlotsByChannel('swing');
      expect(swingSlots.map((slot) => (slot.page, slot.slotIndex)), [
        (0, 0),
        (0, 1),
      ]);
      final state = await database.controllerDaoFor().getOfficialCatalogState();
      expect(state?.source, 'remoteCache');
      expect(state?.catalogRevision, 9);
      expect(state?.catalogHash, 'authority-hash');
      expect(summary.catalogPlan, isNull);
      expect(summary.customIntegrityPlan, isNull);
      expect(
        summary.usedAuthorityDefaultChannels,
        WaveformChannel.values.toSet(),
      );
      expect(summary.catalogStateWritten, isTrue);
    },
  );

  test(
    'controller.configuration-repair.full-reset-rolls-back-every-deletion-when-authority-write-fails',
    () async {
      final customId = await _insert(
        database,
        _custom(
          id: 0,
          key: 'custom:keep-on-failure',
          channel: WaveformChannel.swing,
        ),
      );
      await database.controllerDaoFor().upsertFavoriteSlot(
        FavoriteSlotsCompanion.insert(
          channel: 'swing',
          page: 0,
          slotIndex: 0,
          waveformId: customId,
        ),
      );
      await database.db.customStatement('''
        CREATE TRIGGER abort_full_reset
        BEFORE INSERT ON waveforms
        WHEN NEW.official_key IS NOT NULL
        BEGIN
          SELECT RAISE(ABORT, 'injected full reset failure');
        END
      ''');

      await expectLater(
        ControllerConfigurationRepairCoordinator(
          database.controllerDaoFor(),
        ).repairInTransaction(
          ControllerConfigurationRepairRequest(
            catalogReconciliation: true,
            authority: _authority(),
            slotPolicy:
                ControllerConfigurationSlotPolicy
                    .explicitResetToAuthorityDefaults,
            targetChannels: WaveformChannel.values.toSet(),
            catalogState: const OfficialCatalogStateWrite(
              source: 'bundled',
              catalogRevision: 1,
              catalogHash: 'hash',
            ),
            resetMode:
                ControllerConfigurationResetMode.rebuildAllToAuthorityDefaults,
            resetAuthorized: true,
          ),
        ),
        throwsA(anything),
      );

      expect(
        await database.controllerDaoFor().getWaveformById(customId),
        isNotNull,
      );
      expect(
        (await database.controllerDaoFor().getFavoriteSlotsByChannel(
          'swing',
        )).single.waveformId,
        customId,
      );
    },
  );

  test(
    'controller.configuration-repair.full-reset-request-allows-complete-authorized-scope-input',
    () {
      const catalogState = OfficialCatalogStateWrite(
        source: 'bundled',
        catalogRevision: 1,
        catalogHash: 'hash',
      );
      expect(
        () => ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: _authority(),
          slotPolicy:
              ControllerConfigurationSlotPolicy
                  .explicitResetToAuthorityDefaults,
          targetChannels: {WaveformChannel.swing},
          catalogState: catalogState,
          resetMode:
              ControllerConfigurationResetMode.rebuildAllToAuthorityDefaults,
          resetAuthorized: true,
        ),
        returnsNormally,
      );
      expect(
        () => ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: _authority(),
          slotPolicy:
              ControllerConfigurationSlotPolicy
                  .explicitResetToAuthorityDefaults,
          targetChannels: WaveformChannel.values.toSet(),
          resetMode:
              ControllerConfigurationResetMode.rebuildAllToAuthorityDefaults,
          resetAuthorized: true,
        ),
        throwsArgumentError,
      );
      expect(
        () => ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: _authority(),
          slotPolicy: ControllerConfigurationSlotPolicy.preserveIfPossible,
          targetChannels: WaveformChannel.values.toSet(),
          catalogState: catalogState,
          resetMode:
              ControllerConfigurationResetMode.rebuildAllToAuthorityDefaults,
          resetAuthorized: true,
        ),
        throwsArgumentError,
      );
      expect(
        () => ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: _authority(),
          slotPolicy:
              ControllerConfigurationSlotPolicy
                  .explicitResetToAuthorityDefaults,
          targetChannels: WaveformChannel.values.toSet(),
          catalogState: catalogState,
          resetMode:
              ControllerConfigurationResetMode.rebuildAllToAuthorityDefaults,
          resetAuthorized: false,
        ),
        throwsArgumentError,
      );
      expect(
        () => ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          slotPolicy:
              ControllerConfigurationSlotPolicy
                  .explicitResetToAuthorityDefaults,
          targetChannels: WaveformChannel.values.toSet(),
          catalogState: catalogState,
          resetMode:
              ControllerConfigurationResetMode.rebuildAllToAuthorityDefaults,
          resetAuthorized: true,
        ),
        throwsArgumentError,
      );
    },
  );

  test(
    'controller.configuration-repair.full-reset-recovers-undecodable-historical-waveform-rows',
    () async {
      await _insertHistorical(
        database,
        waveformKey: 'custom:unknown-channel-before-reset',
        channel: 'pulse',
      );

      await ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      ).repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: _authority(),
          customIntegrityAudit: false,
          slotPolicy:
              ControllerConfigurationSlotPolicy
                  .explicitResetToAuthorityDefaults,
          targetChannels: WaveformChannel.values.toSet(),
          catalogState: const OfficialCatalogStateWrite(
            source: 'bundled',
            catalogRevision: 1,
            catalogHash: 'hash',
          ),
          resetMode:
              ControllerConfigurationResetMode.rebuildAllToAuthorityDefaults,
          resetAuthorized: true,
        ),
      );

      expect(
        (await database.controllerDaoFor().getAllWaveforms()).map(
          (row) => row.waveform.waveformKey,
        ),
        {'official.swing.one', 'official.vibration.one'},
      );
    },
  );

  test(
    'controller.configuration-repair.full-reset-preserves-unrelated-data',
    () async {
      await database.controllerDaoFor().insertUsageLog(
        UsageLogsCompanion.insert(
          startTime: DateTime.utc(2026),
          signalMode: 'swing',
          waveformId: 'historical-waveform-snapshot',
          intensityLevel: 50,
          durationMs: 1000,
        ),
      );
      await database.db.userDao.saveDeviceBinding(
        DeviceBindingsCompanion.insert(
          deviceId: 'device-id',
          deviceName: 'device name',
          boundAt: Value(DateTime.utc(2026)),
        ),
      );

      await ControllerConfigurationRepairCoordinator(
        database.controllerDaoFor(),
      ).repairInTransaction(
        ControllerConfigurationRepairRequest(
          catalogReconciliation: true,
          authority: _authority(),
          customIntegrityAudit: false,
          slotPolicy:
              ControllerConfigurationSlotPolicy
                  .explicitResetToAuthorityDefaults,
          targetChannels: WaveformChannel.values.toSet(),
          catalogState: const OfficialCatalogStateWrite(
            source: 'bundled',
            catalogRevision: 1,
            catalogHash: 'hash',
          ),
          resetMode:
              ControllerConfigurationResetMode.rebuildAllToAuthorityDefaults,
          resetAuthorized: true,
        ),
      );

      final logs = await database.controllerDaoFor().getUnsyncedLogs();
      expect(logs, hasLength(1));
      expect(logs.single.waveformId, 'historical-waveform-snapshot');
      final bindings = await database.db.userDao.getAllDeviceBindings();
      expect(bindings, hasLength(1));
      expect(bindings.single.deviceId, 'device-id');
    },
  );
}

ValidOfficialCatalogSnapshot _authority({
  bool twoSwing = false,
  int? swingCount,
  String swingName = 'swing one',
}) {
  final count = swingCount ?? (twoSwing ? 2 : 1);
  final result = const OfficialCatalogSnapshotValidator().validate([
    for (var index = 0; index < count; index++)
      _official(
        id: 0,
        key: index == 0 ? 'official.swing.one' : 'official.swing.${index + 1}',
        channel: WaveformChannel.swing,
        name: index == 0 ? swingName : 'swing ${index + 1}',
      ),
    _official(
      id: 0,
      key: 'official.vibration.one',
      channel: WaveformChannel.vibration,
      name: 'vibration one',
    ),
  ]);
  return result as ValidOfficialCatalogSnapshot;
}

Waveform _official({
  required int id,
  required String key,
  required WaveformChannel channel,
  required String name,
}) => Waveform(
  id: id,
  waveformKey: key,
  officialKey: key,
  name: name,
  channel: channel,
  contentRevision: 1,
  keyframes: const [WaveformKeyframe(timeMs: 0, value: 50)],
);

Waveform _custom({
  required int id,
  required String key,
  required WaveformChannel channel,
}) => Waveform(
  id: id,
  waveformKey: key,
  name: key,
  channel: channel,
  kind: WaveformKind.custom,
  isBuiltIn: false,
  keyframes: const [WaveformKeyframe(timeMs: 0, value: 50)],
);

Future<int> _insert(TestDatabase database, Waveform waveform) =>
    database.controllerDaoFor().insertWaveform(
      WaveformsCompanion.insert(
        waveformKey: waveform.waveformKey,
        name: waveform.name,
        channel: waveform.channel.name,
        durationMs: Value(waveform.durationMs),
        signalIntervalMs: Value(waveform.signalIntervalMs),
        signalDelayMs: Value(waveform.signalDelayMs),
        kind: Value(waveform.kind.name),
        officialKey: Value(waveform.officialKey),
        contentRevision: Value(waveform.contentRevision),
        isBuiltIn: Value(waveform.isBuiltIn),
      ),
    );

Future<int> _insertHistorical(
  TestDatabase database, {
  required String waveformKey,
  String? officialKey,
  String channel = 'swing',
  String kind = 'custom',
}) async {
  await database.db.customStatement('PRAGMA ignore_check_constraints = ON');
  try {
    await database.db.customStatement(
      "INSERT INTO waveforms (waveform_key, name, channel, kind, official_key, content_revision, is_built_in) VALUES ('$waveformKey', 'historical', '$channel', '$kind', ${officialKey == null ? 'NULL' : "'$officialKey'"}, NULL, 0)",
    );
    final row =
        await database.db
            .customSelect('SELECT last_insert_rowid() AS id')
            .getSingle();
    return row.read<int>('id');
  } finally {
    await database.db.customStatement('PRAGMA ignore_check_constraints = OFF');
  }
}

Future<int> _insertHistoricalSlot(
  TestDatabase database, {
  required String channel,
  required int waveformId,
}) async {
  await database.db.customStatement('PRAGMA ignore_check_constraints = ON');
  try {
    await database.db.customStatement(
      "INSERT INTO favorite_slots (channel, page, slot_index, waveform_id) VALUES ('$channel', 0, 0, $waveformId)",
    );
    final row =
        await database.db
            .customSelect('SELECT last_insert_rowid() AS id')
            .getSingle();
    return row.read<int>('id');
  } finally {
    await database.db.customStatement('PRAGMA ignore_check_constraints = OFF');
  }
}
