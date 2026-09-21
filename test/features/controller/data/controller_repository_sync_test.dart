import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart'
    hide FavoriteSlot, Waveform;
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/models/waveform_config_snapshot.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  late TestDatabase database;
  late ControllerRepositoryImpl repository;
  late TestResources resources;

  setUp(() {
    resources = TestResources();
    database = resources.own(TestDatabase(), (database) => database.close());
    repository = ControllerRepositoryImpl(
      database.db.controllerDao,
      database.db.userDao,
    );
  });

  tearDown(() => resources.dispose());

  test(
    'controller.config.check.same-hash-records-success-without-pending',
    () async {
      final snapshot = _snapshot('same');
      await repository.recordRemoteChannelCheck(
        channel: WaveformChannel.swing,
        remoteSnapshot: snapshot,
        localHash: snapshot.hash,
      );

      final state = await database.db.controllerDao.getWaveformConfigSyncState(
        'swing',
      );
      expect(state?.lastSeenRemoteHash, snapshot.hash);
      expect(state?.lastSuccessfulCheckAt, isNotNull);
      expect(state?.pendingRemoteHash, isNull);
      expect(state?.pendingRemoteSnapshot, isNull);
    },
  );

  test(
    'controller.config.check.different-hash-persists-pending-snapshot',
    () async {
      final snapshot = _snapshot('remote');
      await repository.recordRemoteChannelCheck(
        channel: WaveformChannel.swing,
        remoteSnapshot: snapshot,
        localHash: 'local-hash',
      );

      final state = await database.db.controllerDao.getWaveformConfigSyncState(
        'swing',
      );
      expect(state?.pendingRemoteHash, snapshot.hash);
      expect(state?.pendingRemoteSnapshot, snapshot.canonicalJson);
      expect(state?.pendingRemoteFetchedAt, isNotNull);
      expect(
        await repository.getPendingRemoteChannelConfig(WaveformChannel.swing),
        isNotNull,
      );
    },
  );

  test('controller.config.check.invalid-response-keeps-local-slots', () async {
    final localId = await repository.saveWaveform(
      const Waveform(
        id: 0,
        name: 'local',
        channel: WaveformChannel.swing,
        kind: WaveformKind.custom,
        isBuiltIn: false,
      ),
    );
    await repository.setFavoriteSlot(
      FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: localId,
      ),
    );

    final decoded = await repository.decodeRemoteChannelConfigSnapshot(
      WaveformChannel.swing,
      const {
        'code': 200,
        'data': {
          'optionalWaveformsData': [
            {'waveformName': 'remote', 'officialKey': 'missing-key'},
          ],
        },
      },
    );

    expect(decoded, isNull);
    expect(await repository.getFavoriteSlotsByChannel(WaveformChannel.swing), [
      FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: localId,
      ),
    ]);
  });

  test('controller.config.startup.respects-thirty-minute-ttl', () async {
    final checkedAt = DateTime(2026, 1, 1, 12);
    final snapshot = _snapshot('ttl');
    await repository.recordRemoteChannelCheck(
      channel: WaveformChannel.swing,
      remoteSnapshot: snapshot,
      localHash: snapshot.hash,
    );
    // Replace the recorded wall-clock timestamp with a deterministic instant.
    await database.db.controllerDao.upsertWaveformConfigSyncState(
      WaveformConfigSyncStatesCompanion(
        channel: const Value('swing'),
        lastSuccessfulCheckAt: Value(checkedAt),
        lastSyncError: const Value(null),
      ),
    );

    expect(
      await repository.needsRemoteChannelCheck(
        WaveformChannel.swing,
        now: checkedAt.add(const Duration(minutes: 29)),
      ),
      isFalse,
    );
    expect(
      await repository.needsRemoteChannelCheck(
        WaveformChannel.swing,
        now: checkedAt.add(const Duration(minutes: 30)),
      ),
      isTrue,
    );

    await repository.recordRemoteChannelCheckFailure(
      WaveformChannel.swing,
      StateError('network failed'),
    );
    expect(
      await repository.needsRemoteChannelCheck(
        WaveformChannel.swing,
        now: checkedAt.add(const Duration(minutes: 1)),
      ),
      isTrue,
    );
  });

  test('controller.config.upload.coalesces-latest-local-revision', () async {
    final waveformId = await repository.saveWaveform(
      const Waveform(
        id: 0,
        name: 'local upload',
        channel: WaveformChannel.swing,
        kind: WaveformKind.custom,
        isBuiltIn: false,
      ),
    );
    await repository.setFavoriteSlot(
      FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: waveformId,
      ),
    );

    final first = await repository.enqueueLatestLocalUpload(
      WaveformChannel.swing,
    );
    final second = await repository.enqueueLatestLocalUpload(
      WaveformChannel.swing,
    );
    expect(second.revision, first.revision + 1);

    await repository.completePendingLocalUpload(
      WaveformChannel.swing,
      revision: first.revision,
      hash: first.snapshot.hash,
    );
    expect(
      await repository.getPendingLocalUpload(WaveformChannel.swing),
      isNotNull,
    );

    await repository.completePendingLocalUpload(
      WaveformChannel.swing,
      revision: second.revision,
      hash: second.snapshot.hash,
    );
    expect(
      await repository.getPendingLocalUpload(WaveformChannel.swing),
      isNull,
    );
  });
}

WaveformConfigSnapshot _snapshot(String name) => WaveformConfigSnapshot(
  channel: WaveformChannel.swing,
  slots: [
    WaveformConfigSlotSnapshot.custom(0, 0, name, const [
      [1, 0, 0, 0, 0, 0, 0, 0],
    ]),
  ],
);
