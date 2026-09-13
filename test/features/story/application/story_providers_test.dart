import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_protocol.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/ble_signal_sender.dart';
import 'package:omao_app/core/platform/unity_bridge.dart';
import 'package:omao_app/core/platform/unity_message.dart';
import 'package:omao_app/features/story/application/providers/story_providers.dart';
import 'package:omao_app/features/story/domain/models/story_checkpoint.dart';
import 'package:omao_app/features/story/domain/models/story_progress.dart';
import 'package:omao_app/features/story/domain/repositories/story_repository.dart';

import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const unityChannel = MethodChannel('com.omao/unity');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(unityChannel, null);
  });

  test('story.bridge.unity-ready-prepares-one-ble-session-per-visit', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(unityChannel, (_) async => null);
    final bridge = UnityBridge();
    final manager = _CountingBleConnectionManager();
    final arbitrator = BleSignalArbitrator(
      BleSignalSender(manager, BleDeviceProtocol()),
      manager,
    );
    final container = _container(
      bridge: bridge,
      manager: manager,
      arbitrator: arbitrator,
    );

    final service = container.read(storyBridgeServiceProvider);
    service.onUnitySurfaceShown();
    await _emitUnityMessage(
      messenger,
      const UnityMessage(type: UnityToFlutterMessages.unityReady),
    );
    await _emitUnityMessage(
      messenger,
      const UnityMessage(type: UnityToFlutterMessages.unityReady),
    );

    expect(manager.ensureReadyCalls, 1);
  });

  test('story.bridge.unity-ready-retries-a-failed-ble-preparation', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(unityChannel, (_) async => null);
    final bridge = UnityBridge();
    final manager = _CountingBleConnectionManager(results: [false, true]);
    final arbitrator = BleSignalArbitrator(
      BleSignalSender(manager, BleDeviceProtocol()),
      manager,
    );
    final container = _container(
      bridge: bridge,
      manager: manager,
      arbitrator: arbitrator,
    );

    final service = container.read(storyBridgeServiceProvider);
    service.onUnitySurfaceShown();
    await _emitUnityMessage(
      messenger,
      const UnityMessage(type: UnityToFlutterMessages.unityReady),
    );
    await _emitUnityMessage(
      messenger,
      const UnityMessage(type: UnityToFlutterMessages.unityReady),
    );

    expect(manager.ensureReadyCalls, 2);
  });
}

ProviderContainer _container({
  required UnityBridge bridge,
  required _CountingBleConnectionManager manager,
  required BleSignalArbitrator arbitrator,
}) {
  final resources = TestResources();
  // Preserve the previous disposal order: container → bridge → arbitrator →
  // connection manager.
  resources.own(manager, (manager) => manager.dispose());
  resources.own(arbitrator, (arbitrator) => arbitrator.dispose());
  resources.own(bridge, (bridge) => bridge.dispose());
  addTearDown(resources.dispose);
  return resources.providerContainer(
    overrides: [
      unityBridgeProvider.overrideWithValue(bridge),
      storyRepositoryProvider.overrideWithValue(_FakeStoryRepository()),
      bleConnectionManagerProvider.overrideWithValue(manager),
      bleSignalArbitratorProvider.overrideWithValue(arbitrator),
    ],
  );
}

Future<void> _emitUnityMessage(
  BinaryMessenger messenger,
  UnityMessage message,
) async {
  await messenger.handlePlatformMessage(
    'com.omao/unity',
    const StandardMethodCodec().encodeMethodCall(
      MethodCall('onUnityMessage', jsonEncode(message.toJson())),
    ),
    (_) {},
  );
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

class _CountingBleConnectionManager extends BleConnectionManager {
  _CountingBleConnectionManager({List<bool> results = const [true]})
    : _results = List<bool>.from(results);

  final List<bool> _results;
  int ensureReadyCalls = 0;

  @override
  Stream<BleConnectionState> get connectionStateStream => const Stream.empty();

  @override
  bool get isConnected => true;

  @override
  Future<bool> ensureReadyForSignals() async {
    ensureReadyCalls += 1;
    return _results.isEmpty ? true : _results.removeAt(0);
  }
}

class _FakeStoryRepository implements StoryRepository {
  @override
  Future<void> cancelPendingCheckpointUploads() async {}

  @override
  Future<void> flushPendingCheckpointUploads() async {}

  @override
  Future<List<StoryCheckpoint>> getCheckpoints(String storyId) async =>
      const [];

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
