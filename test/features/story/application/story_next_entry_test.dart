import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/platform/unity_message.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/story/application/services/story_bridge_service.dart';
import 'package:omao_app/features/story/domain/models/story_checkpoint.dart';
import 'package:omao_app/features/story/domain/repositories/story_repository.dart';

class _Repository implements StoryRepository {
  final syncBarriers = <String, Completer<void>>{};
  final checkpointBarriers = <String, Completer<void>>{};
  @override
  Future<List<StoryCheckpoint>> getCheckpoints(String storyId) async {
    final barrier = checkpointBarriers[storyId];
    if (barrier != null) await barrier.future;
    return [];
  }

  @override
  Future<List<StoryCheckpoint>> syncStoryProgressFromServer(
    String storyId,
  ) async {
    final barrier = syncBarriers[storyId];
    if (barrier != null) await barrier.future;
    return [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CheckpointRepository implements StoryRepository {
  final saveStarted = Completer<void>();
  final finishSave = Completer<void>();
  final uploads = <String>[];
  @override
  Future<void> saveCheckpoint(StoryCheckpoint checkpoint) async {
    if (!saveStarted.isCompleted) saveStarted.complete();
    await finishSave.future;
  }
  @override
  Future<void> uploadCheckpointProgress({required String storyId, required String checkpointId,
      int? checkpointOrder, String? roleCode}) async { uploads.add(storyId); }
  @override
  Future<List<StoryCheckpoint>> syncStoryProgressFromServer(String storyId) async => [];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('story.entry.unscoped-legacy.rejects-before-host-and-send', () async {
    var initialized = 0;
    var shown = 0;
    final sent = <UnityMessage>[];
    final service = StoryBridgeService(unityMessages: const Stream.empty(),
      sendToUnity: (message) async { sent.add(message); },
      showUnity: () async { shown++; }, showFlutter: () async {},
      initUnityEngine: () async { initialized++; }, storyRepository: _Repository(),
      invalidateStoryProgress: (_, __) {}, invalidateStoryCheckpoints: (_) {}, listenToUnityMessages: false);
    expect((await service.showStoryMenu()).status, StoryEntryStatus.failed);
    expect((await service.enterScene(characterId: 'role', sceneId: 'scene', storyId: 'story')).status,
      StoryEntryStatus.failed);
    await expectLater(service.syncUserProgress(storyId: 'story'), throwsStateError);
    await expectLater(service.exitScene(), throwsStateError);
    expect(await service.handleUnityMessage(const UnityMessage(type: UnityToFlutterMessages.requestNextStory,
      data: {'storyId': 'ch01_v0_stage_sec01'})), isFalse);
    expect(initialized, 0);
    expect(shown, 0);
    expect(sent, isEmpty);
    service.dispose();
  });

  test('story.checkpoint-progress.same-visit-cutover-retains-original-target', () async {
    final sessions = SessionLifecycle()..beginSession('account');
    final repository = _CheckpointRepository();
    final published = <StoryCatalogProgressTarget>[];
    var visit = 1;
    final service = StoryBridgeService(unityMessages: const Stream.empty(), sendToUnity: (_) async {},
      showUnity: () async {}, showFlutter: () async {}, initUnityEngine: () async {},
      storyRepository: repository, invalidateStoryProgress: (_, __) {}, invalidateStoryCheckpoints: (_) {},
      sessionLifecycle: sessions, currentVisit: () => visit, listenToUnityMessages: false,
      onNextStoryScene: (_) {}, onCheckpointProgress: (target) {
        final originalVisit = visit;
        final account = sessions.activeLease!;
        return StoryCheckpointProgressRequest(isCurrent: () => account.isCurrent && visit == originalVisit,
          publish: () async { published.add(target); return true; });
      });
    service.acceptStartedScene(characterId: 'doctorOrven', sceneId: 'BattleScene',
      storyId: 'ch01_v0_stage_sec01', unityStoryId: 1);
    final checkpoint = service.handleUnityMessage(const UnityMessage(type: UnityToFlutterMessages.checkpointReached,
      data: {'checkpointId': 'cp1'}));
    await repository.saveStarted.future;
    await service.handleUnityMessage(const UnityMessage(type: UnityToFlutterMessages.requestNextStory));
    repository.finishSave.complete();
    await checkpoint;
    expect(repository.uploads, ['ch01_v0_stage_sec01']);
    expect(published.single.storyId, 'ch01_v0_stage_sec01');
    expect(published.single.unityStoryId, 1);
    service.dispose(); sessions.dispose();
  });

  test('story.checkpoint-progress.old-visit-cannot-upload-or-publish', () async {
    final sessions = SessionLifecycle()..beginSession('account');
    final repository = _CheckpointRepository();
    var visit = 1;
    var sends = 0;
    final service = StoryBridgeService(unityMessages: const Stream.empty(), sendToUnity: (_) async {},
      showUnity: () async {}, showFlutter: () async {}, initUnityEngine: () async {},
      storyRepository: repository, invalidateStoryProgress: (_, __) {}, invalidateStoryCheckpoints: (_) {},
      sessionLifecycle: sessions, currentVisit: () => visit, listenToUnityMessages: false,
      onCheckpointProgress: (_) {
        final originalVisit = visit;
        return StoryCheckpointProgressRequest(isCurrent: () => visit == originalVisit,
          publish: () async { sends++; return true; });
      });
    service.acceptStartedScene(characterId: 'doctorOrven', sceneId: 'BattleScene',
      storyId: 'ch01_v0_stage_sec01', unityStoryId: 1);
    final checkpoint = service.handleUnityMessage(const UnityMessage(type: UnityToFlutterMessages.checkpointProgress,
      data: {'checkpointCode': 'cp1'}));
    await repository.saveStarted.future;
    visit = 2;
    repository.finishSave.complete();
    await checkpoint;
    expect(repository.uploads, isEmpty);
    expect(sends, 0);
    service.dispose(); sessions.dispose();
  });

  test('story.checkpoint-progress.account-switch-cannot-publish-to-new-account', () async {
    final sessions = SessionLifecycle()..beginSession('account');
    final repository = _CheckpointRepository();
    var sends = 0;
    final service = StoryBridgeService(unityMessages: const Stream.empty(), sendToUnity: (_) async {},
      showUnity: () async {}, showFlutter: () async {}, initUnityEngine: () async {},
      storyRepository: repository, invalidateStoryProgress: (_, __) {}, invalidateStoryCheckpoints: (_) {},
      sessionLifecycle: sessions, currentVisit: () => 1, listenToUnityMessages: false,
      onCheckpointProgress: (_) {
        final account = sessions.activeLease!;
        return StoryCheckpointProgressRequest(isCurrent: () => account.isCurrent,
          publish: () async { sends++; return true; });
      });
    service.acceptStartedScene(characterId: 'doctorOrven', sceneId: 'BattleScene',
      storyId: 'ch01_v0_stage_sec01', unityStoryId: 1);
    final checkpoint = service.handleUnityMessage(const UnityMessage(type: UnityToFlutterMessages.checkpointReached,
      data: {'checkpointId': 'cp1'}));
    await repository.saveStarted.future;
    final termination = sessions.beginTermination(SessionTerminationReason.accountSwitch);
    sessions.completeTermination(termination);
    sessions.beginSession('different-account');
    repository.finishSave.complete();
    await checkpoint;
    expect(repository.uploads, isEmpty);
    expect(sends, 0);
    service.dispose(); sessions.dispose();
  });

  test('story.checkpoint-progress.same-account-reentry-rejects-old-work', () async {
    final sessions = SessionLifecycle()..beginSession('account');
    final repository = _CheckpointRepository();
    var sends = 0;
    final service = StoryBridgeService(unityMessages: const Stream.empty(), sendToUnity: (_) async {},
      showUnity: () async {}, showFlutter: () async {}, initUnityEngine: () async {},
      storyRepository: repository, invalidateStoryProgress: (_, __) {}, invalidateStoryCheckpoints: (_) {},
      sessionLifecycle: sessions, currentVisit: () => 1, listenToUnityMessages: false,
      onCheckpointProgress: (_) {
        final account = sessions.activeLease!;
        return StoryCheckpointProgressRequest(isCurrent: () => account.isCurrent,
          publish: () async { sends++; return true; });
      });
    service.acceptStartedScene(characterId: 'doctorOrven', sceneId: 'BattleScene',
      storyId: 'ch01_v0_stage_sec01', unityStoryId: 1);
    final checkpoint = service.handleUnityMessage(const UnityMessage(type: UnityToFlutterMessages.checkpointReached,
      data: {'checkpointId': 'cp1'}));
    await repository.saveStarted.future;
    final termination = sessions.beginTermination(SessionTerminationReason.accountSwitch);
    sessions.completeTermination(termination);
    sessions.beginSession('account');
    repository.finishSave.complete();
    await checkpoint;
    expect(repository.uploads, isEmpty);
    expect(sends, 0);
    service.dispose(); sessions.dispose();
  });

  test('story.checkpoint-progress.capacity-rejection-keeps-checkpoint-write', () async {
    final sessions = SessionLifecycle()..beginSession('account');
    final repository = _CheckpointRepository();
    var sends = 0;
    final service = StoryBridgeService(unityMessages: const Stream.empty(), sendToUnity: (_) async { sends++; },
      showUnity: () async {}, showFlutter: () async {}, initUnityEngine: () async {},
      storyRepository: repository, invalidateStoryProgress: (_, __) {}, invalidateStoryCheckpoints: (_) {},
      sessionLifecycle: sessions, currentVisit: () => 1, listenToUnityMessages: false,
      onCheckpointProgress: (_) => StoryCheckpointProgressRequest(
        isCurrent: () => false, publish: () async { sends++; return true; }));
    service.acceptStartedScene(characterId: 'doctorOrven', sceneId: 'BattleScene',
      storyId: 'ch01_v0_stage_sec01', unityStoryId: 1);
    final checkpoint = service.handleUnityMessage(const UnityMessage(type: UnityToFlutterMessages.checkpointReached,
      data: {'checkpointId': 'cp1'}));
    await repository.saveStarted.future;
    repository.finishSave.complete();
    expect(await checkpoint, isTrue);
    expect(repository.uploads, ['ch01_v0_stage_sec01']);
    expect(sends, 0);
    service.dispose(); sessions.dispose();
  });
  test('story.catalog-progress.production-callback.captures-menu-and-entered-targets', () async {
    final requests = <List<StoryCatalogProgressTarget>>[];
    final generic = <UnityMessage>[];
    final service = StoryBridgeService(unityMessages: const Stream.empty(),
      sendToUnity: (message) async { generic.add(message); },
      showUnity: () async {}, showFlutter: () async {}, initUnityEngine: () async {},
      storyRepository: _Repository(), invalidateStoryProgress: (_, __) {},
      invalidateStoryCheckpoints: (_) {}, listenToUnityMessages: false,
      onCatalogProgress: (targets) async { requests.add(targets); return true; });
    await service.handleUnityMessage(const UnityMessage(type: UnityToFlutterMessages.configReady));
    expect(requests.single.length, 6);
    await service.handleUnityMessage(const UnityMessage(type: UnityToFlutterMessages.storyEntered,
      data: {'storyId': 'ch01_v0_stage_sec02'}));
    expect(requests.last.single.storyId, 'ch01_v0_stage_sec02');
    expect(generic, isEmpty);
    service.dispose();
  });

  test('story.next-entry.stable-scene-owner.receives-target-before-async-work', () async {
    final events = <String>[];
    final service = StoryBridgeService(unityMessages: const Stream.empty(),
      sendToUnity: (message) async { events.add('generic:${message.type}'); },
      showUnity: () async {}, showFlutter: () async {}, initUnityEngine: () async {},
      storyRepository: _Repository(), invalidateStoryProgress: (_, __) {},
      invalidateStoryCheckpoints: (_) {}, listenToUnityMessages: false,
      onNextStoryAccepted: () => events.add('bridge'),
      onNextStoryScene: (target) => events.add(target.storyId));
    final first = service.handleUnityMessage(const UnityMessage(
      type: UnityToFlutterMessages.requestNextStory, data: {'storyId': 'ch01_v0_stage_sec01'}));
    expect(events, ['bridge', 'ch01_v0_stage_sec02']);
    await first;
    await service.handleUnityMessage(const UnityMessage(type: UnityToFlutterMessages.requestNextStory));
    expect(events, ['bridge', 'ch01_v0_stage_sec02', 'bridge', 'ch02_v0_stage_sec01']);
    service.dispose();
  });

  test('story.next-entry.superseded-task.never-sends-old-scene', () async {
    for (final blockCheckpoints in [false, true]) {
      final repo = _Repository();
      const oldStory = 'ch01_v0_stage_sec02';
      const newestStory = 'ch02_v0_stage_sec01';
      final barrier = Completer<void>();
      if (blockCheckpoints) {
        repo.checkpointBarriers[oldStory] = barrier;
      } else {
        repo.syncBarriers[oldStory] = barrier;
      }
      final controller = StreamController<UnityMessage>.broadcast();
      final messages = <UnityMessage>[];
      final service = StoryBridgeService(enableLegacyTestTransport: true, unityMessages: controller.stream,
        sendToUnity: (message) async { messages.add(message); },
        showUnity: () async {}, showFlutter: () async {}, initUnityEngine: () async {},
        storyRepository: repo, invalidateStoryProgress: (_, __) {},
        invalidateStoryCheckpoints: (_) {}, listenToUnityMessages: false);
      final old = service.handleUnityMessage(const UnityMessage(
        type: UnityToFlutterMessages.requestNextStory, data: {'storyId': 'ch01_v0_stage_sec01'}));
      await Future<void>.value();
      await Future<void>.value();
      final next = service.handleUnityMessage(const UnityMessage(type: UnityToFlutterMessages.requestNextStory));
      await next;
      barrier.complete();
      await old;
      final entries = messages.where((message) => message.type == FlutterToUnityMessages.enterScene).toList();
      expect(entries, hasLength(1));
      expect(entries.single.data['storyId'], newestStory);
      expect(messages.where((message) => message.data['storyId'] == oldStory), isEmpty);
      service.dispose();
      await controller.close();
    }
  });

  test('story.next-entry.superseded-send.skips-old-progress', () async {
    final controller = StreamController<UnityMessage>.broadcast();
    final messages = <UnityMessage>[];
    final oldSend = Completer<void>();
    final oldSubmitted = Completer<void>();
    const oldStory = 'ch01_v0_stage_sec02';
    const newestStory = 'ch02_v0_stage_sec01';
    final service = StoryBridgeService(enableLegacyTestTransport: true, unityMessages: controller.stream,
      sendToUnity: (message) {
        messages.add(message);
        if (message.type == FlutterToUnityMessages.enterScene && message.data['storyId'] == oldStory) {
          oldSubmitted.complete();
          return oldSend.future;
        }
        return Future<void>.value();
      }, showUnity: () async {}, showFlutter: () async {}, initUnityEngine: () async {},
      storyRepository: _Repository(), invalidateStoryProgress: (_, __) {},
      invalidateStoryCheckpoints: (_) {}, listenToUnityMessages: false);
    final old = service.handleUnityMessage(const UnityMessage(
      type: UnityToFlutterMessages.requestNextStory, data: {'storyId': 'ch01_v0_stage_sec01'}));
    await oldSubmitted.future;
    await service.handleUnityMessage(const UnityMessage(type: UnityToFlutterMessages.requestNextStory));
    oldSend.complete();
    await old;
    expect(messages.where((message) => message.type == FlutterToUnityMessages.enterScene)
      .map((message) => message.data['storyId']), [oldStory, newestStory]);
    expect(messages.where((message) => message.type == FlutterToUnityMessages.userProgress &&
      message.data['storyId'] == oldStory), isEmpty);
    service.dispose();
    await controller.close();
  });

  test('story.next-entry.exit.cancels-unsubmitted-scene', () async {
    final repo = _Repository();
    final barrier = Completer<void>();
    repo.syncBarriers['ch01_v0_stage_sec02'] = barrier;
    final controller = StreamController<UnityMessage>.broadcast();
    final messages = <UnityMessage>[];
    final service = StoryBridgeService(enableLegacyTestTransport: true, unityMessages: controller.stream,
      sendToUnity: (message) async { messages.add(message); },
      showUnity: () async {}, showFlutter: () async {}, initUnityEngine: () async {},
      storyRepository: repo, invalidateStoryProgress: (_, __) {},
      invalidateStoryCheckpoints: (_) {}, listenToUnityMessages: false);
    final next = service.handleUnityMessage(const UnityMessage(
      type: UnityToFlutterMessages.requestNextStory, data: {'storyId': 'ch01_v0_stage_sec01'}));
    await Future<void>.value();
    await service.exitScene(notifyUnity: false, releaseStoryControl: false);
    barrier.complete();
    await next;
    expect(messages.where((message) => message.type == FlutterToUnityMessages.enterScene), isEmpty);
    service.dispose();
    await controller.close();
  });

  test('story.next-entry.superseded-progress.skips-old-restore', () async {
    final controller = StreamController<UnityMessage>.broadcast();
    final messages = <UnityMessage>[];
    final blocked = Completer<void>();
    final submitted = Completer<void>();
    const oldStory = 'ch01_v0_stage_sec02';
    final service = StoryBridgeService(enableLegacyTestTransport: true, unityMessages: controller.stream,
      sendToUnity: (message) {
        messages.add(message);
        if (message.type == FlutterToUnityMessages.userProgress && message.data['storyId'] == oldStory) {
          submitted.complete();
          return blocked.future;
        }
        return Future<void>.value();
      }, showUnity: () async {}, showFlutter: () async {}, initUnityEngine: () async {},
      storyRepository: _Repository(), invalidateStoryProgress: (_, __) {},
      invalidateStoryCheckpoints: (_) {}, listenToUnityMessages: false);
    final old = service.handleUnityMessage(const UnityMessage(
      type: UnityToFlutterMessages.requestNextStory, data: {'storyId': 'ch01_v0_stage_sec01'}));
    await submitted.future;
    await service.handleUnityMessage(const UnityMessage(type: UnityToFlutterMessages.requestNextStory));
    blocked.complete();
    await old;
    expect(messages.where((message) => message.type == FlutterToUnityMessages.restoreUnlockProgress &&
      message.data['storyId'] == oldStory), isEmpty);
    service.dispose();
    await controller.close();
  });

  test('story.entry.same-story.newer-task-suppresses-old', () async {
    final controller = StreamController<UnityMessage>.broadcast();
    final messages = <UnityMessage>[];
    final firstInit = Completer<void>();
    var initCount = 0;
    final service = StoryBridgeService(enableLegacyTestTransport: true, unityMessages: controller.stream,
      sendToUnity: (message) async { messages.add(message); },
      showUnity: () async {}, showFlutter: () async {},
      initUnityEngine: () => ++initCount == 1 ? firstInit.future : Future<void>.value(),
      storyRepository: _Repository(), invalidateStoryProgress: (_, __) {},
      invalidateStoryCheckpoints: (_) {}, listenToUnityMessages: false);
    final old = service.enterScene(characterId: 'role', sceneId: 'scene', storyId: 'story');
    await service.enterScene(characterId: 'role', sceneId: 'scene', storyId: 'story');
    firstInit.complete();
    await old;
    expect(messages.where((message) => message.type == FlutterToUnityMessages.enterScene), hasLength(1));
    service.dispose();
    await controller.close();
  });

  test('story.next-entry.lifecycle-change.suppresses-stale-scene', () async {
    for (final change in ['visit', 'account', 'dispose']) {
      final account = SessionLifecycle()..beginSession('first');
      Object? visit = (1, 1);
      final repo = _Repository();
      final barrier = Completer<void>();
      repo.syncBarriers['ch01_v0_stage_sec02'] = barrier;
      final controller = StreamController<UnityMessage>.broadcast();
      final messages = <UnityMessage>[];
      final service = StoryBridgeService(enableLegacyTestTransport: true, unityMessages: controller.stream,
        sendToUnity: (message) async { messages.add(message); },
        showUnity: () async {}, showFlutter: () async {}, initUnityEngine: () async {},
        storyRepository: repo, invalidateStoryProgress: (_, __) {}, invalidateStoryCheckpoints: (_) {},
        sessionLifecycle: account, currentVisit: () => visit, listenToUnityMessages: false);
      final old = service.handleUnityMessage(const UnityMessage(
        type: UnityToFlutterMessages.requestNextStory, data: {'storyId': 'ch01_v0_stage_sec01'}));
      await Future<void>.value();
      if (change == 'visit') visit = (1, 2);
      if (change == 'account') account.beginSession('second');
      if (change == 'dispose') service.dispose();
      barrier.complete();
      await old;
      expect(messages.where((message) => message.type == FlutterToUnityMessages.enterScene), isEmpty,
        reason: change);
      if (change != 'dispose') service.dispose();
      await controller.close();
      account.dispose();
    }
  });

  test('story.entry.scene-bootstrap.sends-progress-without-device-state', () async {
    final messages = <UnityMessage>[];
    final controller = StreamController<UnityMessage>.broadcast();
    final service = StoryBridgeService(enableLegacyTestTransport: true, 
      unityMessages: controller.stream,
      sendToUnity: (message) async { messages.add(message); },
      showUnity: () async {}, showFlutter: () async {}, initUnityEngine: () async {},
      storyRepository: _Repository(), invalidateStoryProgress: (_, __) {},
      invalidateStoryCheckpoints: (_) {}, listenToUnityMessages: false,
    );
    addTearDown(() async { service.dispose(); await controller.close(); });
    await service.enterScene(characterId: 'role', sceneId: 'scene', storyId: 'story');
    expect(messages.map((message) => message.type), [
      FlutterToUnityMessages.enterScene,
      FlutterToUnityMessages.userProgress,
      FlutterToUnityMessages.restoreUnlockProgress,
    ]);
  });

  test('story.exit.stale-after-send.does-not-hide-new-visit', () async {
    final controller = StreamController<UnityMessage>.broadcast();
    final send = Completer<void>();
    var canFinish = true;
    var hidden = 0;
    final service = StoryBridgeService(enableLegacyTestTransport: true, 
      unityMessages: controller.stream,
      sendToUnity: (_) => send.future,
      showUnity: () async {},
      showFlutter: () async { hidden++; },
      initUnityEngine: () async {},
      storyRepository: _Repository(),
      invalidateStoryProgress: (_, __) {},
      invalidateStoryCheckpoints: (_) {},
      listenToUnityMessages: false,
    );
    addTearDown(() async { service.dispose(); await controller.close(); });
    final exit = service.exitScene(releaseStoryControl: false, canFinishExit: () => canFinish);
    canFinish = false;
    send.complete();
    await exit;
    expect(hidden, 0);
  });

  test('story.next-entry.accepted.notifies-before-enter', () async {
    final events = <String>[];
    final controller = StreamController<UnityMessage>.broadcast();
    final service = StoryBridgeService(enableLegacyTestTransport: true, 
      unityMessages: controller.stream,
      sendToUnity: (message) async => events.add(message.type),
      showUnity: () async {},
      showFlutter: () async {},
      initUnityEngine: () async {},
      storyRepository: _Repository(),
      invalidateStoryProgress: (_, __) {},
      invalidateStoryCheckpoints: (_) {},
      onNextStoryAccepted: () => events.add('accepted'),
      listenToUnityMessages: false,
    );
    addTearDown(() async {
      service.dispose();
      await controller.close();
    });
    await service.handleUnityMessage(
      const UnityMessage(
        type: UnityToFlutterMessages.requestNextStory,
        data: {'storyId': 'unknown'},
      ),
    );
    expect(events, isEmpty);
    await service.handleUnityMessage(
      const UnityMessage(
        type: UnityToFlutterMessages.requestNextStory,
        data: {'storyId': 'ch01_v0_stage_sec01'},
      ),
    );
    expect(events.first, 'accepted');
    expect(events, contains(FlutterToUnityMessages.enterScene));
  });
}
