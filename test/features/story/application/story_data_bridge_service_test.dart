import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/platform/unity_message.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/story/application/services/story_data_bridge_service.dart';
import 'package:omao_app/features/story/domain/models/story_catalog.dart';
import 'package:omao_app/features/story/domain/models/story_checkpoint.dart';
import 'package:omao_app/features/story/domain/models/story_progress.dart';
import 'package:omao_app/features/story/domain/repositories/story_repository.dart';

void main() {
  test('story.data-bridge.unscoped-progress.rejects-direct-send', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final sent = <UnityMessage>[];
    final repository = _FakeStoryRepository();
    final service = StoryDataBridgeService(storyRepository: repository,
      sendToUnity: (message) async { sent.add(message); }, invalidateStoryProgress: (_, __) {},
      invalidateStoryCheckpoints: (_) {}, sessionLifecycle: lifecycle);
    addTearDown(lifecycle.dispose);
    await expectLater(service.publishStoryProgress(storyId: 'story'), throwsStateError);
    await expectLater(service.publishMenuProgress(), throwsStateError);
    final pair = await service.prepareProgressPair(storyId: 'story', characterId: 'role', isCurrent: () => true);
    expect(pair?.map((message) => message.type), [FlutterToUnityMessages.userProgress,
      FlutterToUnityMessages.restoreUnlockProgress]);
    expect(sent, isEmpty);
  });

  test('story.data-bridge.scene.superseded-build-sends-nothing', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final barrier = Completer<List<StoryCheckpoint>>();
    var current = true;
    final sent = <UnityMessage>[];
    final service = StoryDataBridgeService(
      storyRepository: _FakeStoryRepository(syncOverride: (_) => barrier.future),
      sendToUnity: (message) async { sent.add(message); },
      invalidateStoryProgress: (_, __) {}, invalidateStoryCheckpoints: (_) {},
      sessionLifecycle: lifecycle,
    );
    final old = service.prepareScene(characterId: 'role', sceneId: 'scene', storyId: 'story',
      isCurrent: () => current);
    current = false;
    barrier.complete([]);
    expect(await old, isNull);
    expect(sent, isEmpty);
    lifecycle.dispose();
  });

  test('story.data-bridge.progress.revoked-read-produces-no-snapshot', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final pending = Completer<List<StoryCheckpoint>>();
    var current = true;
    final sent = <UnityMessage>[];
    final service = StoryDataBridgeService(storyRepository: _FakeStoryRepository(getOverride: (_) => pending.future),
      sendToUnity: (message) async { sent.add(message); }, invalidateStoryProgress: (_, __) {},
      invalidateStoryCheckpoints: (_) {}, sessionLifecycle: lifecycle);
    final pair = service.prepareProgressPair(storyId: 'story', characterId: 'role', isCurrent: () => current);
    current = false;
    pending.complete(const [StoryCheckpoint(storyId: 'story', checkpointId: '1', sectionId: 'old')]);
    expect(await pair, isNull);
    expect(sent, isEmpty);
    lifecycle.dispose();
  });

  test('story.data-bridge.refresh.revoked-binding-skips-invalidation', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final pending = Completer<List<StoryCheckpoint>>();
    final invalidated = <String>[];
    var current = true;
    final service = StoryDataBridgeService(storyRepository: _FakeStoryRepository(syncOverride: (_) => pending.future),
      sendToUnity: (_) async {}, invalidateStoryProgress: (_, __) {},
      invalidateStoryCheckpoints: invalidated.add, sessionLifecycle: lifecycle);
    final refresh = service.refreshSceneProgressOnce('story', isCurrent: () => current);
    current = false;
    pending.complete(const []);
    await refresh;
    expect(invalidated, isEmpty);
    lifecycle.dispose();
  });

  test('story.data-bridge.scene.builds-immutable-bootstrap-without-sending', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final sent = <UnityMessage>[];
    final service = StoryDataBridgeService(storyRepository: _FakeStoryRepository(),
      sendToUnity: (message) async { sent.add(message); }, invalidateStoryProgress: (_, __) {},
      invalidateStoryCheckpoints: (_) {}, sessionLifecycle: lifecycle);
    final permissions = ['permission'];
    final messages = await service.prepareScene(characterId: 'role', sceneId: 'scene', storyId: 'story',
      permissions: permissions, isCurrent: () => true);
    permissions.add('later');
    expect(messages!.map((message) => message.type), [FlutterToUnityMessages.enterScene,
      FlutterToUnityMessages.userProgress, FlutterToUnityMessages.restoreUnlockProgress]);
    expect(messages.first.data['permissions'], ['permission']);
    expect(() => messages.first.data['storyId'] = 'changed', throwsUnsupportedError);
    expect(sent, isEmpty);
    lifecycle.dispose();
  });

  test('story.data-bridge.progress.publishes-restore-pair', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final sent = <UnityMessage>[];
    final invalidatedCheckpoints = <String>[];
    final service = StoryDataBridgeService(enableLegacyTestTransport: true, 
      storyRepository: _FakeStoryRepository(
        checkpoints: const [
          StoryCheckpoint(
            storyId: 'story-1',
            checkpointId: '1',
            sectionId: 'section-a',
            isUnlocked: true,
          ),
        ],
      ),
      sendToUnity: (message) async => sent.add(message),
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: invalidatedCheckpoints.add,
      sessionLifecycle: lifecycle,
    );
    addTearDown(lifecycle.dispose);

    await service.publishStoryProgress(
      storyId: 'story-1',
      characterId: 'character-1',
      unityStoryId: 8,
    );

    expect(invalidatedCheckpoints, ['story-1']);
    expect(sent.map((message) => message.type), [
      FlutterToUnityMessages.userProgress,
      FlutterToUnityMessages.restoreUnlockProgress,
    ]);
    expect(sent.first.data['completedSections'], ['section-a']);
    final restorePayload =
        jsonDecode(sent.last.data['payloadJson']! as String)
            as Map<String, dynamic>;
    expect(restorePayload, containsPair('storyId', 'story-1'));
    expect(restorePayload['checkpoints'], hasLength(1));
  });

  test('story.data-bridge.session.inactive-suppresses-output', () async {
    final lifecycle = SessionLifecycle();
    final sent = <UnityMessage>[];
    final service = StoryDataBridgeService(enableLegacyTestTransport: true, 
      storyRepository: _FakeStoryRepository(),
      sendToUnity: (message) async => sent.add(message),
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
      sessionLifecycle: lifecycle,
    );
    addTearDown(lifecycle.dispose);

    await service.publishStoryProgress(storyId: 'story-1');
    final enter = await service.buildEnterSceneMessage(
      characterId: 'character-1',
      sceneId: 'scene-1',
      storyId: 'story-1',
    );

    expect(sent, isEmpty);
    expect(enter, isNull);
  });

  test(
    'story.data-bridge.progress.sync-failure-publishes-local-restore',
    () async {
      final lifecycle = SessionLifecycle()..beginSession('story-user');
      final sent = <UnityMessage>[];
      final invalidatedCheckpoints = <String>[];
      final service = StoryDataBridgeService(enableLegacyTestTransport: true, 
        storyRepository: _FakeStoryRepository(
          checkpoints: const [
            StoryCheckpoint(
              storyId: 'story-1',
              checkpointId: '1',
              sectionId: 'section-a',
            ),
          ],
          syncOverride:
              (_) => Future<List<StoryCheckpoint>>.error(StateError('offline')),
        ),
        sendToUnity: (message) async => sent.add(message),
        invalidateStoryProgress: (_, _) {},
        invalidateStoryCheckpoints: invalidatedCheckpoints.add,
        sessionLifecycle: lifecycle,
      );
      addTearDown(lifecycle.dispose);

      await service.publishStoryProgress(storyId: 'story-1');

      expect(invalidatedCheckpoints, isEmpty);
      expect(sent.map((message) => message.type), [
        FlutterToUnityMessages.userProgress,
        FlutterToUnityMessages.restoreUnlockProgress,
      ]);
    },
  );

  test(
    'story.data-bridge.session.termination-blocks-pending-publish',
    () async {
      final lifecycle = SessionLifecycle()..beginSession('story-user');
      final sync = Completer<List<StoryCheckpoint>>();
      final sent = <UnityMessage>[];
      final service = StoryDataBridgeService(enableLegacyTestTransport: true, 
        storyRepository: _FakeStoryRepository(syncOverride: (_) => sync.future),
        sendToUnity: (message) async => sent.add(message),
        invalidateStoryProgress: (_, _) {},
        invalidateStoryCheckpoints: (_) {},
        sessionLifecycle: lifecycle,
      );
      addTearDown(lifecycle.dispose);

      final publish = service.publishStoryProgress(storyId: 'story-1');
      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      sync.complete(const []);
      await publish;
      lifecycle.completeTermination(termination);

      expect(sent, isEmpty);
    },
  );

  test(
    'story.data-bridge.session.termination-blocks-restore-after-progress',
    () async {
      final lifecycle = SessionLifecycle()..beginSession('story-user');
      final releaseFirstSend = Completer<void>();
      final sent = <UnityMessage>[];
      final service = StoryDataBridgeService(enableLegacyTestTransport: true, 
        storyRepository: _FakeStoryRepository(),
        sendToUnity: (message) async {
          sent.add(message);
          if (sent.length == 1) await releaseFirstSend.future;
        },
        invalidateStoryProgress: (_, _) {},
        invalidateStoryCheckpoints: (_) {},
        sessionLifecycle: lifecycle,
      );
      addTearDown(lifecycle.dispose);

      final publish = service.publishStoryProgress(
        storyId: 'story-1',
        refreshFromServer: false,
      );
      await Future<void>.delayed(Duration.zero);
      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      releaseFirstSend.complete();
      await publish;
      lifecycle.completeTermination(termination);

      expect(sent.map((message) => message.type), [
        FlutterToUnityMessages.userProgress,
      ]);
    },
  );

  test('story.data-bridge.menu.numeric-id-resolves-catalog-story', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final sent = <UnityMessage>[];
    final service = StoryDataBridgeService(enableLegacyTestTransport: true, 
      storyRepository: _FakeStoryRepository(),
      sendToUnity: (message) async => sent.add(message),
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
      sessionLifecycle: lifecycle,
    );
    addTearDown(lifecycle.dispose);

    await service.publishMenuProgress(storyId: '1');

    expect(sent, hasLength(2));
    expect(sent.first.data['storyId'], 'ch01_v0_stage_sec01');
    expect(sent.first.data['unityStoryId'], 1);
  });

  test('story.data-bridge.menu.all-stories-publish-restore-pairs', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final sent = <UnityMessage>[];
    final service = StoryDataBridgeService(enableLegacyTestTransport: true, 
      storyRepository: _FakeStoryRepository(),
      sendToUnity: (message) async => sent.add(message),
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
      sessionLifecycle: lifecycle,
    );
    addTearDown(lifecycle.dispose);

    await service.publishMenuProgress();

    expect(sent, hasLength(StoryCatalog.entries.length * 2));
    expect(
      sent.where(
        (message) => message.type == FlutterToUnityMessages.userProgress,
      ),
      hasLength(StoryCatalog.entries.length),
    );
    expect(
      sent.where(
        (message) =>
            message.type == FlutterToUnityMessages.restoreUnlockProgress,
      ),
      hasLength(StoryCatalog.entries.length),
    );
  });

  test('story.data-bridge.entry.builds-session-guarded-bootstrap', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final service = StoryDataBridgeService(
      storyRepository: _FakeStoryRepository(
        checkpoints: const [
          StoryCheckpoint(
            storyId: 'story-1',
            checkpointId: '2',
            sectionId: 'section-b',
            isEnding: true,
          ),
        ],
      ),
      sendToUnity: (_) async {},
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
      sessionLifecycle: lifecycle,
    );
    addTearDown(lifecycle.dispose);

    final message = await service.buildEnterSceneMessage(
      characterId: 'character-1',
      sceneId: 'scene-1',
      storyId: 'story-1',
      unityStoryId: 8,
      permissions: const ['story-1'],
    );

    expect(message?.type, FlutterToUnityMessages.enterScene);
    expect(message?.data, containsPair('characterId', 'character-1'));
    expect(message?.data['permissions'], ['story-1']);
    final checkpoints = message!.data['checkpoints']! as List<dynamic>;
    expect(checkpoints, hasLength(1));
    expect(checkpoints.single, containsPair('checkpointCode', '2'));
  });

  test('story.data-bridge.entry.termination-returns-no-bootstrap', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final checkpoints = Completer<List<StoryCheckpoint>>();
    final service = StoryDataBridgeService(
      storyRepository: _FakeStoryRepository(
        getOverride: (_) => checkpoints.future,
      ),
      sendToUnity: (_) async {},
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
      sessionLifecycle: lifecycle,
    );
    addTearDown(lifecycle.dispose);

    final message = service.buildEnterSceneMessage(
      characterId: 'character-1',
      sceneId: 'scene-1',
      storyId: 'story-1',
    );
    final termination = lifecycle.beginTermination(
      SessionTerminationReason.accountSwitch,
    );
    checkpoints.complete(const []);
    expect(await message, isNull);
    lifecycle.completeTermination(termination);
  });

  test('story.data-bridge.section-complete.saves-and-invalidates', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final repository = _FakeStoryRepository();
    final invalidatedProgress = <String>[];
    final service = StoryDataBridgeService(
      storyRepository: repository,
      sendToUnity: (_) async {},
      invalidateStoryProgress:
          (characterId, storyId) =>
              invalidatedProgress.add('$characterId/$storyId'),
      invalidateStoryCheckpoints: (_) {},
      sessionLifecycle: lifecycle,
    );
    addTearDown(lifecycle.dispose);

    await service.saveSectionComplete(
      characterId: 'character-1',
      storyId: 'story-1',
      sectionId: 'section-1',
    );

    expect(repository.savedProgress, [
      const StoryProgress(
        characterId: 'character-1',
        storyId: 'story-1',
        currentSectionId: 'section-1',
      ),
    ]);
    expect(invalidatedProgress, ['character-1/story-1']);
  });

  test(
    'story.data-bridge.section-complete.invalid-input-suppresses-write',
    () async {
      final lifecycle = SessionLifecycle()..beginSession('story-user');
      final repository = _FakeStoryRepository();
      final service = StoryDataBridgeService(
        storyRepository: repository,
        sendToUnity: (_) async {},
        invalidateStoryProgress: (_, _) {},
        invalidateStoryCheckpoints: (_) {},
        sessionLifecycle: lifecycle,
      );
      addTearDown(lifecycle.dispose);

      await service.saveSectionComplete(
        characterId: 'character-1',
        storyId: 'story-1',
        sectionId: '',
      );

      expect(repository.savedProgress, isEmpty);
    },
  );

  test(
    'story.data-bridge.section-complete.inactive-session-suppresses-write',
    () async {
      final lifecycle = SessionLifecycle();
      final repository = _FakeStoryRepository();
      final service = StoryDataBridgeService(
        storyRepository: repository,
        sendToUnity: (_) async {},
        invalidateStoryProgress: (_, _) {},
        invalidateStoryCheckpoints: (_) {},
        sessionLifecycle: lifecycle,
      );
      addTearDown(lifecycle.dispose);

      await service.saveSectionComplete(
        characterId: 'character-1',
        storyId: 'story-1',
        sectionId: 'section-1',
      );

      expect(repository.savedProgress, isEmpty);
    },
  );
}

class _FakeStoryRepository implements StoryRepository {
  _FakeStoryRepository({
    this.checkpoints = const [],
    this.syncOverride,
    this.getOverride,
  });

  final List<StoryCheckpoint> checkpoints;
  final Future<List<StoryCheckpoint>> Function(String storyId)? syncOverride;
  final Future<List<StoryCheckpoint>> Function(String storyId)? getOverride;
  final List<StoryProgress> savedProgress = [];

  @override
  Future<void> cancelPendingCheckpointUploads() async {}

  @override
  Future<void> flushPendingCheckpointUploads() async {}

  @override
  Future<List<StoryCheckpoint>> getCheckpoints(String storyId) =>
      getOverride?.call(storyId) ?? Future.value(checkpoints);

  @override
  Future<StoryProgress?> getProgress(
    String characterId,
    String storyId,
  ) async => null;

  @override
  Future<void> pullAllStoryProgressFromServer() async {}

  @override
  Future<void> saveCheckpoint(StoryCheckpoint checkpoint) async {}

  @override
  Future<void> saveProgress(StoryProgress progress) async {
    savedProgress.add(progress);
  }

  @override
  Future<List<StoryCheckpoint>> syncStoryProgressFromServer(String storyId) =>
      syncOverride?.call(storyId) ?? Future.value(checkpoints);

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
