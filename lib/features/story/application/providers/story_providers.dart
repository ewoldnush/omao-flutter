import 'dart:async';

import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../../bridges/unity_device/story_unity_device_bridge.dart';
import '../../../../bridges/unity_device/unity_host_visit_lifecycle.dart';
import '../../../../bridges/unity_device/unity_preparation_lifecycle.dart';
import '../../../../bridges/unity_device/unity_device_bridge.dart'
    show storyUnityDeviceBridgeProvider;
import '../../domain/models/story_progress.dart';
import '../../domain/models/story_checkpoint.dart';
import '../../domain/repositories/story_repository.dart';
import '../../data/story_repository_impl.dart';
import '../../../../core/database/app_database.dart' hide StoryCheckpoint;
import '../../../../core/network/api_client.dart';
import '../../../../core/platform/native_bridge.dart';
import '../../../../core/platform/unity_bridge.dart';
import '../../../../core/platform/unity_surface_visibility.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../resonance/application/providers/player_providers.dart';
import '../services/story_bridge_service.dart';
import '../services/story_control_lease_coordinator.dart';

part 'story_providers.g.dart';

/// App-lifetime owner of Story visit identities and host operations.
final storyControlLeaseCoordinatorProvider = Provider<StoryControlLeaseCoordinator>((ref) {
  final deviceBridge = ref.read(storyUnityDeviceBridgeProvider);
  final host = ref.read(unityHostVisitLifecycleProvider);
  ref.read(unityPreparationLifecycleProvider);
  final coordinator = StoryControlLeaseCoordinator(
    sessionLifecycle: ref.read(sessionLifecycleProvider),
    onLeaseRegistered: (lease) {
      final visit = UnityDeviceVisit(sessionGeneration: lease.sessionGeneration, token: lease.token);
      if (!deviceBridge.beginVisit(visit)) throw StateError('Story visit is no longer current');
      if (!host.begin(visit)) throw StateError('Unity host entry is no longer current');
    },
    onLeaseReleased: (lease) {
      final visit = UnityDeviceVisit(sessionGeneration: lease.sessionGeneration, token: lease.token);
      deviceBridge.endVisit(visit);
      host.end(visit);
    },
    enterStoryControl: () {},
    exitStoryControl: () {},
  );
  ref.onDispose(() => unawaited(coordinator.dispose()));
  return coordinator;
});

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
  final leaseCoordinator = ref.read(storyControlLeaseCoordinatorProvider);
  final host = ref.read(unityHostVisitLifecycleProvider);
  final nativeBridge = NativeBridge();
  final unitySurfaceVisibility = ref.read(unitySurfaceVisibleProvider.notifier);
  final playerStateNotifier = ref.read(playerStateNotifierProvider.notifier);
  final service = StoryBridgeService(
    unityMessages: unityBridge.messages,
    sendToUnity: unityBridge.sendToUnity,
    showUnity: () async {
      final lease = leaseCoordinator.currentLease;
      if (lease == null || !await host.showVisit(UnityDeviceVisit(
        sessionGeneration: lease.sessionGeneration, token: lease.token))) {
        throw StateError('Unity host visit was invalidated before display');
      }
    },
    showFlutter: () async { unitySurfaceVisibility.state = false; },
    initUnityEngine: nativeBridge.initUnityEngine,
    storyRepository: storyRepository,
    pauseResonancePlayback: () async {
      if (playerStateNotifier.isPlaying) await playerStateNotifier.pause();
    },
    invalidateStoryProgress: (characterId, storyId) => ref.invalidate(
      storyProgressProvider(characterId: characterId, storyId: storyId)),
    invalidateStoryCheckpoints: (storyId) => ref.invalidate(storyCheckpointsProvider(storyId: storyId)),
    onNextStoryAccepted: () {
      final lease = leaseCoordinator.currentLease;
      if (lease == null) return;
      final visit = UnityDeviceVisit(sessionGeneration: lease.sessionGeneration, token: lease.token);
      host.nextStory(visit);
    },
    onUnitySurfaceVisibilityChanged: (visible) => unitySurfaceVisibility.state = visible,
    sessionLifecycle: ref.watch(sessionLifecycleProvider),
    currentVisit: () {
      final lease = leaseCoordinator.currentLease;
      return lease == null ? null : (lease.sessionGeneration, lease.token);
    },
    listenToUnityMessages: false,
  );
  ref.onDispose(service.dispose);
  return service;
}
