import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/platform/unity_message.dart';
import 'package:omao_app/features/story/application/services/story_bridge_service.dart';
import 'package:omao_app/features/story/domain/models/story_checkpoint.dart';
import 'package:omao_app/features/story/domain/repositories/story_repository.dart';

class _Repository implements StoryRepository {
  @override
  Future<List<StoryCheckpoint>> getCheckpoints(String storyId) async => [];

  @override
  Future<List<StoryCheckpoint>> syncStoryProgressFromServer(
    String storyId,
  ) async => [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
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
