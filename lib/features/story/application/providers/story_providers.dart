import 'dart:async';

import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/bluetooth/ble_signal_arbitrator.dart';
import '../../domain/models/story_progress.dart';
import '../../domain/models/story_checkpoint.dart';
import '../../domain/repositories/story_repository.dart';
import '../../data/story_repository_impl.dart';
import '../../../../core/database/app_database.dart' hide StoryCheckpoint;
import '../../../../core/network/api_client.dart';
import '../../../../core/platform/native_bridge.dart';
import '../../../../core/platform/page_switcher.dart';
import '../../../../core/platform/unity_bridge.dart';
import '../../../resonance/application/providers/player_providers.dart';
import '../services/story_bridge_service.dart';

part 'story_providers.g.dart';

@riverpod
StoryRepository storyRepository(Ref ref) {
  final db = ref.watch(appDatabaseProvider);
  final apiClient = ref.watch(apiClientProvider);
  return StoryRepositoryImpl(db.storyDao, apiClient);
}

@riverpod
Future<StoryProgress?> storyProgress(
  Ref ref, {
  required String characterId,
  required String storyId,
}) async {
  return ref.watch(storyRepositoryProvider).getProgress(characterId, storyId);
}

@riverpod
Future<List<StoryCheckpoint>> storyCheckpoints(
  Ref ref, {
  required String storyId,
}) async {
  return ref.watch(storyRepositoryProvider).getCheckpoints(storyId);
}

@Riverpod(keepAlive: true)
StoryBridgeService storyBridgeService(Ref ref) {
  final unityBridge = ref.watch(unityBridgeProvider);
  final storyRepository = ref.watch(storyRepositoryProvider);
  final signalArbitrator = ref.watch(bleSignalArbitratorProvider);
  final bleConnectionManager = ref.watch(bleConnectionManagerProvider);
  final nativeBridge = NativeBridge();
  final pageSwitcher = PageSwitcher(nativeBridge);

  late final StoryBridgeService service;

  Future<void> syncBluetoothUiForUnity() async {
    final connected = bleConnectionManager.isConnected;
    final deviceModel =
        connected ? bleConnectionManager.connectedDevice?.name : null;
    await service.syncBluetoothState(
      connected: connected,
      deviceModel: deviceModel,
    );
    await service.publishBluetoothUiStateToUnity();
  }

  service = StoryBridgeService(
    unityMessages: unityBridge.messages,
    sendToUnity: unityBridge.sendToUnity,
    showUnity: () async {
      await pageSwitcher.showUnity();
      await syncBluetoothUiForUnity();
    },
    showFlutter: pageSwitcher.showFlutter,
    initUnityEngine: nativeBridge.initUnityEngine,
    storyRepository: storyRepository,
    signalArbitrator: signalArbitrator,
    pauseResonancePlayback: () async {
      final playerState = ref.read(playerStateNotifierProvider);
      if (!playerState.isPlaying) return;
      await ref.read(playerStateNotifierProvider.notifier).pause();
    },
    invalidateStoryProgress:
        (characterId, storyId) => ref.invalidate(
          storyProgressProvider(characterId: characterId, storyId: storyId),
        ),
    invalidateStoryCheckpoints:
        (storyId) => ref.invalidate(storyCheckpointsProvider(storyId: storyId)),
    onAfterUnityShown: syncBluetoothUiForUnity,
  );

  Future<void> syncBluetoothState(BleConnectionState state) {
    final connected = state == BleConnectionState.connected;
    final connectedDevice = bleConnectionManager.connectedDevice;
    return service.syncBluetoothState(
      connected: connected,
      deviceModel: connected ? connectedDevice?.name : null,
    );
  }

  unawaited(syncBluetoothUiForUnity());

  final bluetoothConnectionSub = bleConnectionManager.connectionStateStream
      .listen((state) {
        unawaited(syncBluetoothState(state));
      });

  ref.onDispose(() {
    bluetoothConnectionSub.cancel();
    service.dispose();
  });

  return service;
}
