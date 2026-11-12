import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/application/services/waveform_mutation_coordinator.dart';
import 'package:omao_app/features/controller/application/services/waveform_playback_registry.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot_configuration_commit.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/favorite_slot_normalizer.dart';

import '../../../../support/test_database.dart';
import '../../../../support/test_resources.dart';

void main() {
  late TestResources resources;
  late TestDatabase database;
  late WaveformPlaybackRegistry playbackRegistry;

  setUp(() {
    resources = TestResources();
    database = resources.own(TestDatabase(), (item) => item.close());
    playbackRegistry = resources.own(
      WaveformPlaybackRegistry(),
      (item) => item.dispose(),
    );
  });

  tearDown(() => resources.dispose());

  test(
    'controller.waveform-mutation.favorite-slots.changed-commit-publishes-read-refresh-once',
    () async {
      final repository = _RepositoryStub(
        database,
        result: FavoriteSlotConfigurationCommitResult(
          changedChannels: {WaveformChannel.swing, WaveformChannel.vibration},
        ),
      );
      var publications = 0;
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => ++publications,
      );

      final outcome = await coordinator.commitFavoriteSlotConfiguration(
        _request(),
      );

      final success = outcome as WaveformMutationSucceeded;
      expect(success.commitResult.changedChannels, {
        WaveformChannel.swing,
        WaveformChannel.vibration,
      });
      expect(success.readRefreshRevision, 1);
      expect(publications, 1);
      expect(repository.commitRequests, hasLength(1));
    },
  );

  test(
    'controller.waveform-mutation.favorite-slots.waits-for-async-publication-before-success',
    () async {
      final repository = _RepositoryStub(
        database,
        result: FavoriteSlotConfigurationCommitResult(
          changedChannels: {WaveformChannel.swing},
        ),
      );
      final publication = Completer<int>();
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => publication.future,
      );

      var completed = false;
      final future = coordinator.commitFavoriteSlotConfiguration(_request());
      unawaited(future.whenComplete(() => completed = true));
      await Future<void>.delayed(Duration.zero);

      expect(completed, isFalse);
      publication.complete(9);

      final outcome = await future;
      expect(outcome, isA<WaveformMutationSucceeded>());
      expect((outcome as WaveformMutationSucceeded).readRefreshRevision, 9);
    },
  );

  test(
    'controller.waveform-mutation.favorite-slots.no-change-does-not-publish-read-refresh',
    () async {
      final repository = _RepositoryStub(
        database,
        result: FavoriteSlotConfigurationCommitResult(
          changedChannels: const [],
        ),
      );
      var publications = 0;
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => ++publications,
      );

      final outcome = await coordinator.commitFavoriteSlotConfiguration(
        _request(),
      );

      final success = outcome as WaveformMutationSucceeded;
      expect(success.readRefreshRevision, isNull);
      expect(publications, 0);
    },
  );

  test(
    'controller.waveform-mutation.favorite-slots.commit-failure-is-not-published',
    () async {
      final failure = StateError('transaction failed');
      final repository = _RepositoryStub(database, error: failure);
      var publications = 0;
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => ++publications,
      );

      final outcome = await coordinator.commitFavoriteSlotConfiguration(
        _request(),
      );

      expect(outcome, isA<WaveformMutationFailed>());
      expect((outcome as WaveformMutationFailed).error, same(failure));
      expect(publications, 0);
    },
  );

  test(
    'controller.waveform-mutation.favorite-slots.publication-failure-keeps-committed-result',
    () async {
      final result = FavoriteSlotConfigurationCommitResult(
        changedChannels: {WaveformChannel.vibration},
      );
      final publicationFailure = StateError('version publication failed');
      final repository = _RepositoryStub(database, result: result);
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => throw publicationFailure,
      );

      final outcome = await coordinator.commitFavoriteSlotConfiguration(
        _request(),
      );

      final committed = outcome as WaveformMutationCommittedButUnpublished;
      expect(committed.commitResult, same(result));
      expect(committed.error, same(publicationFailure));
    },
  );

  test(
    'controller.waveform-mutation.favorite-slots.blocks-removal-of-an-actively-playing-waveform',
    () async {
      final repository = _RepositoryStub(
        database,
        result: FavoriteSlotConfigurationCommitResult(
          changedChannels: {WaveformChannel.swing},
        ),
      );
      expect(
        playbackRegistry.tryRegister(
          WaveformPlaybackActivity(
            source: WaveformPlaybackSource.controllerPreset,
            channel: WaveformChannel.swing,
            identity: WaveformPlaybackIdentity(waveformId: 7),
            outputActive: true,
            intensity: 50,
          ),
        ),
        isTrue,
      );
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => fail('must not publish'),
      );

      final outcome = await coordinator.commitFavoriteSlotConfiguration(
        _requestWithPlan(WaveformChannel.swing, const [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: 8,
          ),
        ]),
      );

      final blocked = outcome as WaveformMutationBlocked;
      expect(blocked.blockingActivities, hasLength(1));
      expect(blocked.blockingActivities.single.identity?.waveformId, 7);
      expect(repository.commitRequests, isEmpty);
    },
  );

  test(
    'controller.waveform-mutation.favorite-slots.allows-an-actively-playing-waveform-that-remains-referenced',
    () async {
      final repository = _RepositoryStub(
        database,
        result: FavoriteSlotConfigurationCommitResult(
          changedChannels: {WaveformChannel.swing},
        ),
      );
      expect(
        playbackRegistry.tryRegister(
          WaveformPlaybackActivity(
            source: WaveformPlaybackSource.controllerPreset,
            channel: WaveformChannel.swing,
            identity: WaveformPlaybackIdentity(waveformId: 7),
            outputActive: true,
            intensity: 50,
          ),
        ),
        isTrue,
      );
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => 1,
      );

      final outcome = await coordinator.commitFavoriteSlotConfiguration(
        _requestWithPlan(WaveformChannel.swing, const [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 1,
            index: 0,
            waveformId: 7,
          ),
        ]),
      );

      expect(outcome, isA<WaveformMutationSucceeded>());
      expect(repository.commitRequests, hasLength(1));
    },
  );

  test(
    'controller.waveform-mutation.favorite-slots.ignores-active-waveform-in-a-channel-not-written-by-the-request',
    () async {
      final repository = _RepositoryStub(
        database,
        result: FavoriteSlotConfigurationCommitResult(
          changedChannels: {WaveformChannel.swing},
        ),
      );
      expect(
        playbackRegistry.tryRegister(
          WaveformPlaybackActivity(
            source: WaveformPlaybackSource.controllerPreset,
            channel: WaveformChannel.vibration,
            identity: WaveformPlaybackIdentity(waveformId: 9),
            outputActive: true,
            intensity: 50,
          ),
        ),
        isTrue,
      );
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => 1,
      );

      final outcome = await coordinator.commitFavoriteSlotConfiguration(
        _requestWithPlan(WaveformChannel.swing, const [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: 7,
          ),
        ]),
      );

      expect(outcome, isA<WaveformMutationSucceeded>());
      expect(repository.commitRequests, hasLength(1));
    },
  );

  test(
    'controller.waveform-mutation.favorite-slots.resolves-a-key-only-active-waveform-before-protecting-the-plan',
    () async {
      final repository = _RepositoryStub(
        database,
        waveforms: const [
          Waveform(
            id: 7,
            waveformKey: 'custom:playing',
            name: '播放中',
            channel: WaveformChannel.swing,
            kind: WaveformKind.custom,
            isBuiltIn: false,
          ),
        ],
        result: FavoriteSlotConfigurationCommitResult(
          changedChannels: {WaveformChannel.swing},
        ),
      );
      expect(
        playbackRegistry.tryRegister(
          WaveformPlaybackActivity(
            source: WaveformPlaybackSource.resonance,
            channel: WaveformChannel.swing,
            identity: WaveformPlaybackIdentity(waveformKey: 'custom:playing'),
            outputActive: true,
            intensity: 50,
          ),
        ),
        isTrue,
      );
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => fail('must not publish'),
      );

      final outcome = await coordinator.commitFavoriteSlotConfiguration(
        _requestWithPlan(WaveformChannel.swing, const [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: 8,
          ),
        ]),
      );

      expect(outcome, isA<WaveformMutationBlocked>());
      expect(repository.commitRequests, isEmpty);
    },
  );

  test(
    'controller.waveform-mutation.favorite-slots.blocks-an-unresolved-key-only-active-waveform',
    () async {
      final repository = _RepositoryStub(
        database,
        result: FavoriteSlotConfigurationCommitResult(
          changedChannels: {WaveformChannel.swing},
        ),
      );
      expect(
        playbackRegistry.tryRegister(
          WaveformPlaybackActivity(
            source: WaveformPlaybackSource.resonance,
            channel: WaveformChannel.swing,
            identity: WaveformPlaybackIdentity(waveformKey: 'custom:missing'),
            outputActive: true,
            intensity: 50,
          ),
        ),
        isTrue,
      );
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => fail('must not publish'),
      );

      final outcome = await coordinator.commitFavoriteSlotConfiguration(
        _requestWithPlan(WaveformChannel.swing, const [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: 8,
          ),
        ]),
      );

      expect(outcome, isA<WaveformMutationBlocked>());
      expect(repository.commitRequests, isEmpty);
    },
  );

  test(
    'controller.waveform-mutation.favorite-slots.allows-a-key-only-active-waveform-that-remains-referenced',
    () async {
      final repository = _RepositoryStub(
        database,
        waveforms: const [
          Waveform(
            id: 7,
            waveformKey: 'custom:playing',
            name: '播放中',
            channel: WaveformChannel.swing,
            kind: WaveformKind.custom,
            isBuiltIn: false,
          ),
        ],
        result: FavoriteSlotConfigurationCommitResult(
          changedChannels: {WaveformChannel.swing},
        ),
      );
      expect(
        playbackRegistry.tryRegister(
          WaveformPlaybackActivity(
            source: WaveformPlaybackSource.resonance,
            channel: WaveformChannel.swing,
            identity: WaveformPlaybackIdentity(waveformKey: 'custom:playing'),
            outputActive: true,
            intensity: 50,
          ),
        ),
        isTrue,
      );
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => 1,
      );

      final outcome = await coordinator.commitFavoriteSlotConfiguration(
        _requestWithPlan(WaveformChannel.swing, const [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 1,
            index: 0,
            waveformId: 7,
          ),
        ]),
      );

      expect(outcome, isA<WaveformMutationSucceeded>());
      expect(repository.commitRequests, hasLength(1));
    },
  );

  test(
    'controller.waveform-mutation.favorite-slots.key-resolution-failure-is-not-committed-or-published',
    () async {
      final failure = StateError('waveform lookup failed');
      final repository = _RepositoryStub(
        database,
        getAllWaveformsError: failure,
        result: FavoriteSlotConfigurationCommitResult(
          changedChannels: {WaveformChannel.swing},
        ),
      );
      expect(
        playbackRegistry.tryRegister(
          WaveformPlaybackActivity(
            source: WaveformPlaybackSource.resonance,
            channel: WaveformChannel.swing,
            identity: WaveformPlaybackIdentity(waveformKey: 'custom:playing'),
            outputActive: true,
            intensity: 50,
          ),
        ),
        isTrue,
      );
      var publications = 0;
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => ++publications,
      );

      final outcome = await coordinator.commitFavoriteSlotConfiguration(
        _requestWithPlan(WaveformChannel.swing, const [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: 8,
          ),
        ]),
      );

      expect((outcome as WaveformMutationFailed).error, same(failure));
      expect(repository.commitRequests, isEmpty);
      expect(publications, 0);
    },
  );

  test(
    'controller.waveform-mutation.favorite-slots.blocks-an-ambiguous-key-only-active-waveform',
    () async {
      final repository = _RepositoryStub(
        database,
        waveforms: const [
          Waveform(
            id: 7,
            waveformKey: 'custom:duplicate',
            name: '重复甲',
            channel: WaveformChannel.swing,
            kind: WaveformKind.custom,
            isBuiltIn: false,
          ),
          Waveform(
            id: 8,
            waveformKey: 'custom:duplicate',
            name: '重复乙',
            channel: WaveformChannel.swing,
            kind: WaveformKind.custom,
            isBuiltIn: false,
          ),
        ],
        result: FavoriteSlotConfigurationCommitResult(
          changedChannels: {WaveformChannel.swing},
        ),
      );
      expect(
        playbackRegistry.tryRegister(
          WaveformPlaybackActivity(
            source: WaveformPlaybackSource.resonance,
            channel: WaveformChannel.swing,
            identity: WaveformPlaybackIdentity(waveformKey: 'custom:duplicate'),
            outputActive: true,
            intensity: 50,
          ),
        ),
        isTrue,
      );
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => fail('must not publish'),
      );

      final outcome = await coordinator.commitFavoriteSlotConfiguration(
        _requestWithPlan(WaveformChannel.swing, const [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: 9,
          ),
        ]),
      );

      expect(outcome, isA<WaveformMutationBlocked>());
      expect(repository.commitRequests, isEmpty);
    },
  );

  test(
    'controller.waveform-mutation.favorite-slots.ignores-zero-strength-and-unidentified-activity',
    () async {
      final repository = _RepositoryStub(
        database,
        result: FavoriteSlotConfigurationCommitResult(
          changedChannels: {WaveformChannel.swing},
        ),
      );
      expect(
        playbackRegistry.tryRegister(
          WaveformPlaybackActivity(
            source: WaveformPlaybackSource.controllerPreset,
            channel: WaveformChannel.swing,
            identity: WaveformPlaybackIdentity(waveformId: 7),
            outputActive: true,
            intensity: 0,
          ),
        ),
        isTrue,
      );
      expect(
        playbackRegistry.tryRegister(
          WaveformPlaybackActivity(
            source: WaveformPlaybackSource.resonance,
            channel: WaveformChannel.swing,
            outputActive: true,
            intensity: 50,
          ),
        ),
        isTrue,
      );
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => 1,
      );

      final outcome = await coordinator.commitFavoriteSlotConfiguration(
        _requestWithPlan(WaveformChannel.swing, const [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: 8,
          ),
        ]),
      );

      expect(outcome, isA<WaveformMutationSucceeded>());
      expect(repository.commitRequests, hasLength(1));
    },
  );

  test(
    'controller.waveform-mutation.favorite-slots.reports-every-active-waveform-removed-by-the-plan',
    () async {
      final repository = _RepositoryStub(
        database,
        result: FavoriteSlotConfigurationCommitResult(
          changedChannels: {WaveformChannel.swing},
        ),
      );
      for (final activity in [
        WaveformPlaybackActivity(
          source: WaveformPlaybackSource.controllerPreset,
          channel: WaveformChannel.swing,
          identity: WaveformPlaybackIdentity(waveformId: 7),
          outputActive: true,
          intensity: 20,
        ),
        WaveformPlaybackActivity(
          source: WaveformPlaybackSource.resonance,
          channel: WaveformChannel.swing,
          identity: WaveformPlaybackIdentity(waveformId: 8),
          outputActive: true,
          intensity: 50,
        ),
      ]) {
        expect(playbackRegistry.tryRegister(activity), isTrue);
      }
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => fail('must not publish'),
      );

      final outcome = await coordinator.commitFavoriteSlotConfiguration(
        _requestWithPlan(WaveformChannel.swing, const [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: 9,
          ),
        ]),
      );

      expect(
        (outcome as WaveformMutationBlocked).blockingActivities.map(
          (activity) => activity.identity?.waveformId,
        ),
        [7, 8],
      );
      expect(repository.commitRequests, isEmpty);
    },
  );

  test(
    'controller.waveform-mutation.custom.existing-active-is-blocked-without-write-or-publication',
    () async {
      final repository = _RepositoryStub(database);
      final waveform = _customWaveform(id: 7, key: 'custom:playing');
      expect(
        playbackRegistry.tryRegister(
          WaveformPlaybackActivity(
            source: WaveformPlaybackSource.resonance,
            channel: waveform.channel,
            identity: WaveformPlaybackIdentity(
              waveformId: waveform.id,
              waveformKey: waveform.waveformKey,
            ),
            outputActive: true,
            intensity: 50,
          ),
        ),
        isTrue,
      );
      var publications = 0;
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => ++publications,
      );

      final outcome = await coordinator.commitCustomWaveform(waveform);

      final blocked = outcome as CustomWaveformMutationBlocked;
      expect(blocked.reason, WaveformMutationLeaseDenial.playbackActive);
      expect(blocked.activities, hasLength(1));
      expect(blocked.activities.single.identity?.waveformId, waveform.id);
      expect(repository.savedWaveforms, isEmpty);
      expect(publications, 0);
    },
  );

  test(
    'controller.waveform-mutation.custom.save-success-publishes-refresh-and-releases-lease',
    () async {
      final repository = _RepositoryStub(database, saveResult: 7);
      final waveform = _customWaveform(id: 7, key: 'custom:editable');
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => 4,
      );

      final outcome = await coordinator.commitCustomWaveform(waveform);

      final success = outcome as CustomWaveformMutationSucceeded;
      expect(success.waveformId, 7);
      expect(success.readRefreshRevision, 4);
      expect(repository.savedWaveforms, [waveform]);
      final acquisition = playbackRegistry.tryAcquireMutationLease([
        WaveformPlaybackIdentity(
          waveformId: waveform.id,
          waveformKey: waveform.waveformKey,
        ),
      ]);
      expect(acquisition, isA<WaveformMutationLeaseGranted>());
      (acquisition as WaveformMutationLeaseGranted).lease.release();
    },
  );

  test(
    'controller.waveform-mutation.custom.new-save-uses-no-existing-waveform-lease',
    () async {
      final repository = _RepositoryStub(database, saveResult: 31);
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => 2,
      );

      final outcome = await coordinator.commitCustomWaveform(
        _customWaveform(id: 0, key: ''),
      );

      expect(outcome, isA<CustomWaveformMutationSucceeded>());
      expect((outcome as CustomWaveformMutationSucceeded).waveformId, 31);
      expect(repository.savedWaveforms, hasLength(1));
    },
  );

  test(
    'controller.waveform-mutation.custom.delete-success-publishes-refresh-and-releases-lease',
    () async {
      final repository = _RepositoryStub(database);
      final waveform = _customWaveform(id: 8, key: 'custom:delete');
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => 6,
      );

      final outcome = await coordinator.deleteCustomWaveform(waveform);

      final success = outcome as CustomWaveformMutationSucceeded;
      expect(success.waveformId, waveform.id);
      expect(success.readRefreshRevision, 6);
      expect(repository.deletedWaveformIds, [waveform.id]);
      expect(
        playbackRegistry.tryRegister(
          WaveformPlaybackActivity(
            source: WaveformPlaybackSource.controllerPreset,
            channel: waveform.channel,
            identity: WaveformPlaybackIdentity(
              waveformId: waveform.id,
              waveformKey: waveform.waveformKey,
            ),
            outputActive: true,
            intensity: 40,
          ),
        ),
        isTrue,
      );
    },
  );

  test(
    'controller.waveform-mutation.custom.write-failure-is-not-published-and-releases-lease',
    () async {
      final failure = StateError('waveform write failed');
      final repository = _RepositoryStub(database, saveError: failure);
      final waveform = _customWaveform(id: 9, key: 'custom:failure');
      var publications = 0;
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => ++publications,
      );

      final outcome = await coordinator.commitCustomWaveform(waveform);

      expect((outcome as CustomWaveformMutationFailed).error, same(failure));
      expect(publications, 0);
      final acquisition = playbackRegistry.tryAcquireMutationLease([
        WaveformPlaybackIdentity(
          waveformId: waveform.id,
          waveformKey: waveform.waveformKey,
        ),
      ]);
      expect(acquisition, isA<WaveformMutationLeaseGranted>());
      (acquisition as WaveformMutationLeaseGranted).lease.release();
    },
  );

  test(
    'controller.waveform-mutation.custom.delete-failure-is-not-published-and-releases-lease',
    () async {
      final failure = StateError('waveform delete failed');
      final repository = _RepositoryStub(database, deleteError: failure);
      final waveform = _customWaveform(id: 12, key: 'custom:delete-failure');
      var publications = 0;
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => ++publications,
      );

      final outcome = await coordinator.deleteCustomWaveform(waveform);

      expect((outcome as CustomWaveformMutationFailed).error, same(failure));
      expect(repository.deletedWaveformIds, [waveform.id]);
      expect(publications, 0);
      final acquisition = playbackRegistry.tryAcquireMutationLease([
        WaveformPlaybackIdentity(
          waveformId: waveform.id,
          waveformKey: waveform.waveformKey,
        ),
      ]);
      expect(acquisition, isA<WaveformMutationLeaseGranted>());
      (acquisition as WaveformMutationLeaseGranted).lease.release();
    },
  );

  test(
    'controller.waveform-mutation.custom.publication-failure-keeps-commit-and-releases-lease',
    () async {
      final publicationFailure = StateError('refresh failed');
      final repository = _RepositoryStub(database, saveResult: 10);
      final waveform = _customWaveform(id: 10, key: 'custom:published');
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => throw publicationFailure,
      );

      final outcome = await coordinator.commitCustomWaveform(waveform);

      final committed =
          outcome as CustomWaveformMutationCommittedButUnpublished;
      expect(committed.waveformId, waveform.id);
      expect(committed.error, same(publicationFailure));
      expect(repository.savedWaveforms, [waveform]);
      final acquisition = playbackRegistry.tryAcquireMutationLease([
        WaveformPlaybackIdentity(
          waveformId: waveform.id,
          waveformKey: waveform.waveformKey,
        ),
      ]);
      expect(acquisition, isA<WaveformMutationLeaseGranted>());
      (acquisition as WaveformMutationLeaseGranted).lease.release();
    },
  );

  test(
    'controller.waveform-mutation.custom.concurrent-mutation-is-blocked-until-the-first-write-finishes',
    () async {
      final saveCompleter = Completer<int>();
      final repository = _RepositoryStub(
        database,
        onSave: (_) => saveCompleter.future,
      );
      final waveform = _customWaveform(id: 11, key: 'custom:serialized');
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => 1,
      );

      final firstCommit = coordinator.commitCustomWaveform(waveform);
      await Future<void>.delayed(Duration.zero);
      final secondOutcome = await coordinator.deleteCustomWaveform(waveform);

      final blocked = secondOutcome as CustomWaveformMutationBlocked;
      expect(blocked.reason, WaveformMutationLeaseDenial.mutationInProgress);
      expect(blocked.activities, isEmpty);
      expect(repository.deletedWaveformIds, isEmpty);
      saveCompleter.complete(waveform.id);
      expect(await firstCommit, isA<CustomWaveformMutationSucceeded>());
    },
  );

  test(
    'controller.waveform-mutation.custom.disposed-registry-is-blocked-without-write',
    () async {
      final repository = _RepositoryStub(database);
      final waveform = _customWaveform(id: 13, key: 'custom:disposed');
      final disposedRegistry = WaveformPlaybackRegistry()..dispose();
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: disposedRegistry,
        publishReadRefresh: () => fail('must not publish'),
      );

      final outcome = await coordinator.commitCustomWaveform(waveform);

      final blocked = outcome as CustomWaveformMutationBlocked;
      expect(blocked.reason, WaveformMutationLeaseDenial.disposed);
      expect(blocked.activities, isEmpty);
      expect(repository.savedWaveforms, isEmpty);
    },
  );

  test(
    'controller.waveform-mutation.custom.repository-rejection-is-not-published-and-preserves-draft',
    () async {
      final repository = _RepositoryStub(
        database,
        saveError: const CustomWaveformConfigurationRejected(
          CustomWaveformConfigurationRejection.invalidCollection,
        ),
      );
      var publications = 0;
      final waveform = _customWaveform(id: 17, key: 'custom:rejected');
      final coordinator = WaveformMutationCoordinator(
        repository: repository,
        playbackRegistry: playbackRegistry,
        publishReadRefresh: () => ++publications,
      );

      final outcome = await coordinator.commitCustomWaveform(waveform);

      expect(
        (outcome as CustomWaveformMutationRejected).reason,
        CustomWaveformConfigurationRejection.invalidCollection,
      );
      expect(publications, 0);
      expect(repository.savedWaveforms, [waveform]);
      final retry = await coordinator.commitCustomWaveform(waveform);
      expect(retry, isA<CustomWaveformMutationRejected>());
    },
  );
}

Waveform _customWaveform({required int id, required String key}) {
  return Waveform(
    id: id,
    waveformKey: key,
    name: '自定义 $id',
    channel: WaveformChannel.swing,
    kind: WaveformKind.custom,
    isBuiltIn: false,
  );
}

FavoriteSlotConfigurationCommitRequest _request() {
  return FavoriteSlotConfigurationCommitRequest(plansByChannel: const {});
}

FavoriteSlotConfigurationCommitRequest _requestWithPlan(
  WaveformChannel channel,
  List<FavoriteSlot> slots,
) {
  return FavoriteSlotConfigurationCommitRequest(
    plansByChannel: {
      channel: FavoriteSlotPlan(
        channel: channel,
        slots: slots,
        outcome: FavoriteSlotPlanOutcome.applied,
      ),
    },
  );
}

class _RepositoryStub extends ControllerRepositoryImpl {
  _RepositoryStub(
    TestDatabase database, {
    this.result,
    this.error,
    this.getAllWaveformsError,
    this.saveResult = 1,
    this.saveError,
    this.deleteError,
    this.onSave,
    Iterable<Waveform> waveforms = const [],
  }) : _waveforms = List.unmodifiable(waveforms),
       super(database.controllerDaoFor(), database.db.userDao);

  final FavoriteSlotConfigurationCommitResult? result;
  final Object? error;
  final Object? getAllWaveformsError;
  final int saveResult;
  final Object? saveError;
  final Object? deleteError;
  final Future<int> Function(Waveform waveform)? onSave;
  final List<Waveform> _waveforms;
  final List<FavoriteSlotConfigurationCommitRequest> commitRequests = [];
  final List<Waveform> savedWaveforms = [];
  final List<int> deletedWaveformIds = [];

  @override
  Future<List<Waveform>> getAllWaveforms() async {
    if (getAllWaveformsError case final Object error) throw error;
    return _waveforms;
  }

  @override
  Future<FavoriteSlotConfigurationCommitResult> commitFavoriteSlotConfiguration(
    FavoriteSlotConfigurationCommitRequest request,
  ) async {
    commitRequests.add(request);
    if (error case final Object failure) throw failure;
    return result!;
  }

  @override
  Future<CustomWaveformConfigurationCommitResult>
  commitCustomWaveformConfiguration(Waveform waveform) async {
    savedWaveforms.add(waveform);
    if (saveError case final Object failure) throw failure;
    final handler = onSave;
    final waveformId = handler != null ? await handler(waveform) : saveResult;
    return CustomWaveformConfigurationCommitResult(
      waveformId: waveformId,
      changedConfigurationChannels: const [],
    );
  }

  @override
  Future<CustomWaveformConfigurationCommitResult>
  deleteCustomWaveformConfiguration(Waveform waveform) async {
    deletedWaveformIds.add(waveform.id);
    if (deleteError case final Object failure) throw failure;
    return CustomWaveformConfigurationCommitResult(
      waveformId: waveform.id,
      changedConfigurationChannels: const [],
    );
  }
}
