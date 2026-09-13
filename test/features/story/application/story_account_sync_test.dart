import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart' hide StoryCheckpoint;
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/storage/user_storage_service.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';
import 'package:omao_app/features/story/application/providers/story_providers.dart';
import 'package:omao_app/features/story/application/services/story_account_sync.dart';
import 'package:omao_app/features/story/domain/models/story_checkpoint.dart';
import 'package:omao_app/features/story/domain/models/story_progress.dart';
import 'package:omao_app/features/story/domain/repositories/story_repository.dart';
import 'package:riverpod/riverpod.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'story-sync.flush-failure-after-termination-does-not-start-pull',
    () async {
      configureSqliteForTests();
      final resources = TestResources();
      final root = await resources.temporaryDirectory('omao_story_sync_');
      final storage = await UserStorageService.create(
        _user.id,
        dependencies: UserStorageDependencies(
          getDocumentsDirectory: () async => root,
          openDatabase: (_) => AppDatabase(NativeDatabase.memory()),
        ),
      );
      resources.own(storage, (storage) => storage.dispose());
      final repository = _BlockingStoryRepository();
      repository.cancelError = StateError('cancel unavailable');
      final container = resources.providerContainer(
        overrides: [
          authNotifierProvider.overrideWith(_TestAuthNotifier.new),
          userStorageNotifierProvider.overrideWith(
            () => _ReadyUserStorageNotifier(storage),
          ),
          storyRepositoryProvider.overrideWith((ref) => repository),
        ],
      );
      addTearDown(resources.dispose);

      final lifecycle = container.read(sessionLifecycleProvider);
      lifecycle.beginSession(_user.id);
      (container.read(authNotifierProvider.notifier) as _TestAuthNotifier)
          .setUser(_user);
      container.listen<void>(storyAccountSyncProvider, (_, __) {});
      await repository.flushStarted.future;

      final termination = lifecycle.beginTermination(
        SessionTerminationReason.userLogout,
      );
      lifecycle.completeTermination(termination);
      repository.failFlush(StateError('outbox unavailable'));
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(repository.pullCalls, 0);
      expect(repository.syncCalls, 0);
      expect(repository.cancelCalls, 1);
    },
  );
}

const _user = User(id: 'story-user', phone: '13800138000');

class _TestAuthNotifier extends AuthNotifier {
  @override
  AsyncValue<User?> build() => const AsyncData(null);

  void setUser(User? user) {
    state = AsyncData(user);
  }
}

class _ReadyUserStorageNotifier extends UserStorageNotifier {
  _ReadyUserStorageNotifier(this.storage);

  final UserStorageService storage;

  @override
  AsyncValue<UserStorageService> build() => AsyncData(storage);
}

class _BlockingStoryRepository implements StoryRepository {
  final flushStarted = Completer<void>();
  final _flushCompletion = Completer<void>();
  var pullCalls = 0;
  var syncCalls = 0;
  var cancelCalls = 0;
  Object? cancelError;

  void failFlush(Object error) {
    _flushCompletion.completeError(error);
  }

  @override
  Future<void> flushPendingCheckpointUploads() {
    flushStarted.complete();
    return _flushCompletion.future;
  }

  @override
  Future<void> cancelPendingCheckpointUploads() async {
    cancelCalls += 1;
    if (cancelError != null) throw cancelError!;
  }

  @override
  Future<void> pullAllStoryProgressFromServer() async {
    pullCalls += 1;
  }

  @override
  Future<List<StoryCheckpoint>> syncStoryProgressFromServer(
    String storyId,
  ) async {
    syncCalls += 1;
    return const [];
  }

  @override
  Future<StoryProgress?> getProgress(
    String characterId,
    String storyId,
  ) async => null;

  @override
  Future<void> saveProgress(StoryProgress progress) async {}

  @override
  Future<List<StoryCheckpoint>> getCheckpoints(String storyId) async =>
      const [];

  @override
  Future<void> saveCheckpoint(StoryCheckpoint checkpoint) async {}

  @override
  Future<void> unlockCheckpoint(String storyId, String checkpointId) async {}

  @override
  Future<void> uploadCheckpointProgress({
    required String storyId,
    required String checkpointId,
    int? checkpointOrder,
    String? roleCode,
  }) async {}
}
