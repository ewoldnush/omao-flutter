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

void main() {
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
      final service = StoryBridgeService(unityMessages: controller.stream,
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
    final service = StoryBridgeService(unityMessages: controller.stream,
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
    final service = StoryBridgeService(unityMessages: controller.stream,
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
    final service = StoryBridgeService(unityMessages: controller.stream,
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
    final service = StoryBridgeService(unityMessages: controller.stream,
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
      final service = StoryBridgeService(unityMessages: controller.stream,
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
    final service = StoryBridgeService(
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
    final service = StoryBridgeService(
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
    final service = StoryBridgeService(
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
