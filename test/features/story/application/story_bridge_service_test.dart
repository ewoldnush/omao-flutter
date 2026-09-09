import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_protocol.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/ble_signal_sender.dart';
import 'package:omao_app/core/platform/unity_message.dart';
import 'package:omao_app/features/story/application/services/story_bridge_service.dart';
import 'package:omao_app/features/story/domain/models/story_checkpoint.dart';
import 'package:omao_app/features/story/domain/models/story_progress.dart';
import 'package:omao_app/features/story/domain/repositories/story_repository.dart';

void main() {
  test('story.entry.interrupts-preset-before-first-story-signal', () async {
    final messages = StreamController<UnityMessage>();
    final manager = _FakeBleConnectionManager();
    final arbitrator = BleSignalArbitrator(
      BleSignalSender(manager, BleDeviceProtocol()),
      manager,
    );
    final calls = <String>[];
    final service = StoryBridgeService(
      unityMessages: messages.stream,
      sendToUnity: (_) async {},
      initUnityEngine: () async => calls.add('init'),
      showUnity: () async => calls.add('show'),
      showFlutter: () async {},
      storyRepository: _FakeStoryRepository(),
      signalArbitrator: arbitrator,
      pauseResonancePlayback: () async => calls.add('pause-resonance'),
      enterStoryControl: () async => calls.add('enter-story-control'),
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
    );
    addTearDown(() async {
      service.dispose();
      arbitrator.dispose();
      await messages.close();
      manager.dispose();
    });

    await service.showStoryMenu();

    expect(calls, ['init', 'pause-resonance', 'enter-story-control', 'show']);
  });
}

class _FakeBleConnectionManager extends BleConnectionManager {
  @override
  Stream<BleConnectionState> get connectionStateStream => const Stream.empty();

  @override
  bool get isConnected => true;
}

class _FakeStoryRepository implements StoryRepository {
  @override
  Future<List<StoryCheckpoint>> getCheckpoints(String storyId) async =>
      const [];

  @override
  Future<StoryProgress?> getProgress(
    String characterId,
    String storyId,
  ) async => null;

  @override
  Future<void> flushPendingCheckpointUploads() async {}

  @override
  Future<void> cancelPendingCheckpointUploads() async {}

  @override
  Future<void> pullAllStoryProgressFromServer() async {}

  @override
  Future<void> saveCheckpoint(StoryCheckpoint checkpoint) async {}

  @override
  Future<void> saveProgress(StoryProgress progress) async {}

  @override
  Future<List<StoryCheckpoint>> syncStoryProgressFromServer(
    String storyId,
  ) async => const [];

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
