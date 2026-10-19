import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/application/services/waveform_mutation_coordinator.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot_configuration_commit.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';

import '../../../../support/test_database.dart';
import '../../../../support/test_resources.dart';

void main() {
  late TestResources resources;
  late TestDatabase database;

  setUp(() {
    resources = TestResources();
    database = resources.own(TestDatabase(), (item) => item.close());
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
}

FavoriteSlotConfigurationCommitRequest _request() {
  return FavoriteSlotConfigurationCommitRequest(plansByChannel: const {});
}

class _RepositoryStub extends ControllerRepositoryImpl {
  _RepositoryStub(TestDatabase database, {this.result, this.error})
    : super(database.db.controllerDao, database.db.userDao);

  final FavoriteSlotConfigurationCommitResult? result;
  final Object? error;
  final List<FavoriteSlotConfigurationCommitRequest> commitRequests = [];

  @override
  Future<FavoriteSlotConfigurationCommitResult> commitFavoriteSlotConfiguration(
    FavoriteSlotConfigurationCommitRequest request,
  ) async {
    commitRequests.add(request);
    if (error case final Object failure) throw failure;
    return result!;
  }
}
