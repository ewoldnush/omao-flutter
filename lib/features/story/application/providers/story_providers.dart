import 'dart:async';

import 'package:riverpod/riverpod.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show ChangeNotifierProvider;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../../bridges/unity_device/story_unity_device_bridge.dart';
import '../../../../bridges/unity_device/unity_host_visit_lifecycle.dart';
import '../../../../bridges/unity_device/unity_communication_coordinator.dart';
import '../../../../bridges/unity_device/unity_preparation_lifecycle.dart';
import '../../../../bridges/unity_device/unity_device_bridge.dart'
    show storyUnityDeviceBridgeProvider, unityDeviceBridgeProvider;
import '../../domain/models/story_progress.dart';
import '../../domain/models/story_checkpoint.dart';
import '../../domain/repositories/story_repository.dart';
import '../../data/story_repository_impl.dart';
import '../../../../core/database/app_database.dart' hide StoryCheckpoint;
import '../../../../core/network/api_client.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/platform/native_bridge.dart';
import '../../../../core/platform/unity_bridge.dart';
import '../../../../core/platform/unity_surface_visibility.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../resonance/application/providers/player_providers.dart';
import '../services/story_bridge_service.dart';
import '../services/story_data_bridge_service.dart';
import '../services/story_entry_coordinator.dart';
import '../services/story_scene_coordinator.dart';
import '../services/story_scene_fault_coordinator.dart';
import '../../../../core/storage/user_storage_service.dart';
import '../services/story_control_lease_coordinator.dart';

part 'story_providers.g.dart';

final storyBridgeSessionStateProvider = Provider<StoryBridgeSessionState>((ref) {
  final state = StoryBridgeSessionState();
  final sessions = ref.read(sessionLifecycleProvider);
  var generation = sessions.snapshot.generation;
  final subscription = sessions.changes.listen((snapshot) {
    if (!snapshot.isActive || snapshot.generation != generation) state.clear();
    generation = snapshot.generation;
  });
  ref.onDispose(() => unawaited(subscription.cancel()));
  return state;
});

/// App-lifetime attempt identity and synchronous observed data bindings.
final storyDataBindingRegistryProvider = Provider<StoryDataBindingRegistry>((
  ref,
) {
  final registry = StoryDataBindingRegistry();
  ref.onDispose(registry.dispose);
  return registry;
});

final storyEntryCoordinatorProvider = Provider<StoryEntryCoordinator>((ref) {
  final clock = ref.read(unityDeviceBridgeProvider).clock;
  final coordinator = StoryEntryCoordinator(
    sessions: ref.read(sessionLifecycleProvider),
    nowMs: () => clock.elapsedMilliseconds,
  );
  ref.onDispose(() => unawaited(coordinator.dispose()));
  return coordinator;
});

/// Scene generations and native registration slots outlive data bindings.
final _appStorySceneRegistrationSlot = StorySceneRegistrationSlot();
final storySceneCoordinatorProvider = Provider<StorySceneCoordinator>((ref) {
  final native = ref.read(unityHostNativeBridgeProvider);
  final host = ref.read(unityHostVisitLifecycleProvider);
  final communication = ref.read(unityDeviceCommunicationProvider);
  final clock = ref.read(unityDeviceBridgeProvider).clock;
  final coordinator = StorySceneCoordinator(
    advance: native.advanceStorySceneGeneration,
    registrationSlot: _appStorySceneRegistrationSlot,
    relay: native.relayStorySceneMessage,
    catalogRelay: native.relayStoryCatalogMessage,
    nextDispatchSequence: NativeBridge.nextStoryDispatchSequence,
    nowMs: () => clock.elapsedMilliseconds,
    settleCommunication: communication.settleDueBeforeEntry,
    communicationDeadlineMs: () => communication.activeObservationDeadlineMs,
  );
  host.setHandshakeObserver((visit, entry) => coordinator.bindHost(
    (sessionGeneration: visit.sessionGeneration, visitToken: visit.token), entry));
  ref.onDispose(() {
    host.setHandshakeObserver(null);
    coordinator.dispose();
  });
  return coordinator;
});

final storySceneFaultCoordinatorProvider = ChangeNotifierProvider<StorySceneFaultCoordinator>((ref) {
  return StorySceneFaultCoordinator(
    scenes: ref.read(storySceneCoordinatorProvider),
    leases: ref.read(storyControlLeaseCoordinatorProvider),
    entries: ref.read(storyEntryCoordinatorProvider),
    host: ref.read(unityHostVisitLifecycleProvider),
    native: ref.read(unityHostNativeBridgeProvider),
    sessions: ref.read(sessionLifecycleProvider),
    bindings: ref.read(storyDataBindingRegistryProvider),
  );
});

/// A binding is registered and revoked synchronously with its provider.
/// The registry never retains this provider's Ref in an asynchronous callback.
final storyEntryDataBindingProvider = Provider<StoryDataBinding?>((ref) {
  final storage = ref.watch(userStorageNotifierProvider);
  if (storage is! AsyncData<UserStorageService> ||
      storage.isLoading ||
      storage.hasError) {
    return null;
  }
  final service = ref.watch(storyBridgeServiceProvider);
  final dataService = ref.watch(storyDataBridgeServiceProvider);
  final epoch = ref.watch(userStorageEpochProvider);
  final session = ref.read(sessionLifecycleProvider).activeLease;
  if (session == null) return null;
  final registry = ref.read(storyDataBindingRegistryProvider);
  final binding = registry.register(
    session: session,
    storageEpoch: epoch,
    service: service,
    dataService: dataService,
  );
  ref.onDispose(() => registry.revoke(binding));
  return binding;
});

final storyDataBridgeServiceProvider = Provider<StoryDataBridgeService>((ref) {
  final bridge = ref.watch(unityBridgeProvider);
  return StoryDataBridgeService(
    storyRepository: ref.watch(storyRepositoryProvider),
    sendToUnity: bridge.sendToUnity,
    invalidateStoryProgress: (characterId, storyId) => ref.invalidate(
      storyProgressProvider(characterId: characterId, storyId: storyId)),
    invalidateStoryCheckpoints: (storyId) => ref.invalidate(storyCheckpointsProvider(storyId: storyId)),
    sessionLifecycle: ref.read(sessionLifecycleProvider),
  );
});

/// Synchronously refresh the binding after Storage publishes a new value.
/// The callback is owned by this app-lifetime provider and stores no Ref in
/// the binding registry or in an asynchronous continuation.
final storyEntryBindingPublisherProvider = Provider<void>((ref) {
  final registry = ref.read(storyDataBindingRegistryProvider);
  void refresh() {
    try {
      ref.invalidate(storyEntryDataBindingProvider);
      ref.read(storyEntryDataBindingProvider);
    } catch (error, stack) {
      registry.fail(error, stack);
    }
  }

  ref.listen<AsyncValue<UserStorageService>>(userStorageNotifierProvider, (
    _,
    value,
  ) {
    if (value is AsyncData<UserStorageService> &&
        !value.isLoading &&
        !value.hasError) {
      refresh();
    } else if (value is AsyncError<UserStorageService>) {
      registry.fail(value.error, value.stackTrace);
    } else {
      registry.clear();
    }
  });
  ref.listen<int>(userStorageEpochProvider, (_, __) {
    final storage = ref.read(userStorageNotifierProvider);
    if (storage is AsyncData<UserStorageService> &&
        !storage.isLoading &&
        !storage.hasError) {
      refresh();
    } else if (storage.hasError) {
      registry.fail(storage.error!, storage.stackTrace ?? StackTrace.current);
    } else {
      registry.clear();
    }
  });
  // Also observe service/repository invalidations that do not change Storage.
  ref.listen<StoryDataBinding?>(
    storyEntryDataBindingProvider,
    (_, __) {},
    onError: registry.fail,
  );
  final sessionSubscription = ref.read(sessionLifecycleProvider).changes.listen((snapshot) {
    if (snapshot.isActive) {
      refresh();
    } else {
      registry.clear();
    }
  });
  ref.onDispose(() => unawaited(sessionSubscription.cancel()));
});

/// App-lifetime owner of Story visit identities and host operations.
final storyControlLeaseCoordinatorProvider =
    Provider<StoryControlLeaseCoordinator>((ref) {
      final deviceBridge = ref.read(storyUnityDeviceBridgeProvider);
      final host = ref.read(unityHostVisitLifecycleProvider);
      final native = ref.read(unityHostNativeBridgeProvider);
      final entryCoordinator = ref.read(storyEntryCoordinatorProvider);
      final scenes = ref.read(storySceneCoordinatorProvider);
      final storySession = ref.read(storyBridgeSessionStateProvider);
      ref.read(unityPreparationLifecycleProvider);
      final surfaceVisibility = ref.read(unitySurfaceVisibleProvider.notifier);
      final coordinator = StoryControlLeaseCoordinator(
        sessionLifecycle: ref.read(sessionLifecycleProvider),
        reserveTerminal: host.reserveTerminal,
        terminalBusy: () => host.terminalBusy,
        sceneRegistrationBusy: () => scenes.registrationBusy,
        releaseUnusedTerminal: host.releaseUnusedTerminal,
        queryHostAdmission: native.queryUnityHostAdmission,
        onLeaseRegisteredWithAdmission: (lease, admission) {
          storySession.clear();
          final visit = UnityDeviceVisit(
            sessionGeneration: lease.sessionGeneration,
            token: lease.token,
          );
          final deadline = entryCoordinator.deadlineForGeneration(
            lease.sessionGeneration,
          );
          if (!deviceBridge.beginVisit(visit, startupDeadlineMs: deadline)) {
            throw StateError('Story visit is no longer current');
          }
          if (!host.begin(visit, admission: admission)) {
            throw StateError('Unity host entry is no longer current');
          }
        },
        onLeaseReleasedWithReason: (lease, reason) {
          final visit = UnityDeviceVisit(
            sessionGeneration: lease.sessionGeneration,
            token: lease.token,
          );
          try {
            storySession.clear();
            scenes.endVisit((sessionGeneration: lease.sessionGeneration, visitToken: lease.token));
            if (surfaceVisibility.mounted) surfaceVisibility.state = false;
          } finally {
            try {
              deviceBridge.endVisit(visit);
            } finally {
              if (!host.end(visit, reason: reason)) host.releaseUnusedTerminal();
            }
          }
        },
        enterStoryControl: () {},
        exitStoryControl: () {},
      );
      host.setPresentationObserver((visit, presented) {
        final lease = coordinator.currentLease;
        if (lease == null ||
            lease.token != visit.token ||
            lease.sessionGeneration != visit.sessionGeneration) {
          return;
        }
        if (presented) unawaited(coordinator.markUnityShown(lease.token));
        if (surfaceVisibility.mounted) surfaceVisibility.state = presented;
      });
      ref.onDispose(() {
        host.setPresentationObserver(null);
        unawaited(coordinator.dispose());
      });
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
  final scenes = ref.read(storySceneCoordinatorProvider);
  final entries = ref.read(storyEntryCoordinatorProvider);
  final bindings = ref.read(storyDataBindingRegistryProvider);
  final communication = ref.read(unityDeviceCommunicationProvider);
  final sessions = ref.read(sessionLifecycleProvider);
  final sessionState = ref.read(storyBridgeSessionStateProvider);
  final clock = ref.read(unityDeviceBridgeProvider).clock;
  // Install the failure observer before accepting a scene: registration may
  // fail synchronously, including when the shared native slot is busy.
  ref.read(storySceneFaultCoordinatorProvider);
  final nativeBridge = NativeBridge();
  final unitySurfaceVisibility = ref.read(unitySurfaceVisibleProvider.notifier);
  final playerStateNotifier = ref.read(playerStateNotifierProvider.notifier);
  final service = StoryBridgeService(
    unityMessages: unityBridge.messages,
    sendToUnity: unityBridge.sendToUnity,
    showUnity: () async {
      final lease = leaseCoordinator.currentLease;
      if (lease == null ||
          !await host.showVisit(
            UnityDeviceVisit(
              sessionGeneration: lease.sessionGeneration,
              token: lease.token,
            ),
          )) {
        throw StateError('Unity host visit was invalidated before display');
      }
    },
    showFlutter: () async {
      unitySurfaceVisibility.state = false;
    },
    initUnityEngine: () async {
      AppLogger().unityEntry('initUnityEngine start');
      await nativeBridge.initUnityEngine();
      AppLogger().unityEntry('initUnityEngine returned');
    },
    storyRepository: storyRepository,
    pauseResonancePlayback: () async {
      AppLogger().unityEntry(
        'pause playback start playing=${playerStateNotifier.isPlaying}',
      );
      if (playerStateNotifier.isPlaying) await playerStateNotifier.pause();
      AppLogger().unityEntry('pause playback complete');
    },
    invalidateStoryProgress:
        (characterId, storyId) => ref.invalidate(
          storyProgressProvider(characterId: characterId, storyId: storyId),
        ),
    invalidateStoryCheckpoints:
        (storyId) => ref.invalidate(storyCheckpointsProvider(storyId: storyId)),
    onNextStoryAccepted: () {
      final lease = leaseCoordinator.currentLease;
      if (lease == null) return;
      final visit = UnityDeviceVisit(
        sessionGeneration: lease.sessionGeneration,
        token: lease.token,
      );
      host.nextStory(visit);
    },
    onNextStoryScene: (next) {
      final lease = leaseCoordinator.currentLease;
      final attempt = entries.current;
      final session = sessions.activeLease;
      if (lease == null || attempt == null || session == null ||
          !entries.owns(attempt) || lease.sessionGeneration != session.generation ||
          (attempt.completion != StoryEntryCompletion.completed &&
           attempt.completion != StoryEntryCompletion.pending)) return;
      final entryCompleted = attempt.completion == StoryEntryCompletion.completed;
      if (!entryCompleted && attempt.deadlineMs == null) return;
      final visit = UnityDeviceVisit(sessionGeneration: lease.sessionGeneration, token: lease.token);
      final task = scenes.accept(
        visit: (sessionGeneration: lease.sessionGeneration, visitToken: lease.token),
        target: StoryEntryTarget(characterId: next.characterId, sceneId: next.sceneId,
          storyId: next.storyId, unityStoryId: next.unityStoryId, permission: next.permission),
        requestKey: Object(), entryCompleted: entryCompleted,
        entryDeadlineMs: entryCompleted ? null : attempt.deadlineMs,
        isValid: () => session.isCurrent && entries.owns(attempt) &&
          leaseCoordinator.currentLease?.token == lease.token &&
          leaseCoordinator.currentLease?.sessionGeneration == lease.sessionGeneration,
      );
      // The original entry owns pending bootstrap and its 120 s deadline.
      if (!entryCompleted) return;
      final deadline = task.sceneDeadlineMs!;
      unawaited(scenes.prepareAndRelayWithBinding(task, bindings,
        waitUntilRelayReady: () => communication.waitForStoryDataRelayReady(visit, deadline, task.ended),
        canRelay: () => communication.isStoryDataRelayReadyFor(visit)));
    },
    onCatalogProgress: (targets) async {
      final lease = leaseCoordinator.currentLease;
      final session = sessions.activeLease;
      if (lease == null || session == null || lease.sessionGeneration != session.generation) return false;
      final revision = sessionState.sceneRevision;
      final visit = UnityDeviceVisit(sessionGeneration: lease.sessionGeneration, token: lease.token);
      final attempt = entries.current;
      var deadline = clock.elapsedMilliseconds + scenes.sceneTimeout.inMilliseconds;
      if (attempt != null && entries.owns(attempt) && attempt.completion == StoryEntryCompletion.pending &&
          attempt.deadlineMs != null && attempt.deadlineMs! < deadline) deadline = attempt.deadlineMs!;
      bool valid() => session.isCurrent && sessionState.sceneRevision == revision &&
        leaseCoordinator.currentLease?.token == lease.token &&
        leaseCoordinator.currentLease?.sessionGeneration == lease.sessionGeneration;
      for (final target in targets) {
        if (!valid() || clock.elapsedMilliseconds >= deadline) return false;
        final task = scenes.acceptCatalog(
          visit: (sessionGeneration: lease.sessionGeneration, visitToken: lease.token),
          requestKey: Object(), isValid: valid, deadlineMs: deadline);
        if (!await scenes.waitForCatalogHost(task) || !valid()) return false;
        final delivered = await scenes.prepareAndRelayCatalogWithBinding(task, bindings,
          storyId: target.storyId, characterId: target.characterId, unityStoryId: target.unityStoryId,
          waitUntilRelayReady: () => communication.waitForStoryDataRelayReady(visit, deadline, task.ended),
          canRelay: () => communication.isStoryDataRelayReadyFor(visit));
        if (!delivered) return false;
      }
      return valid();
    },
    onCheckpointProgress: (target) {
      final lease = leaseCoordinator.currentLease;
      final session = sessions.activeLease;
      final initialBinding = bindings.current;
      if (lease == null || session == null || initialBinding == null ||
          !initialBinding.isCurrent || lease.sessionGeneration != session.generation ||
          initialBinding.session.generation != session.generation) return null;
      final visit = UnityDeviceVisit(sessionGeneration: lease.sessionGeneration, token: lease.token);
      final attempt = entries.current;
      var deadline = clock.elapsedMilliseconds + scenes.sceneTimeout.inMilliseconds;
      if (attempt != null && entries.owns(attempt) && attempt.completion == StoryEntryCompletion.pending &&
          attempt.deadlineMs != null) deadline = attempt.deadlineMs!;
      bool valid() => session.isCurrent && leaseCoordinator.currentLease?.token == lease.token &&
          leaseCoordinator.currentLease?.sessionGeneration == lease.sessionGeneration;
      if (!valid()) return null;
      if (clock.elapsedMilliseconds >= deadline) {
        AppLogger().warning('[Story] checkpoint progress unconfirmed: deadline expired');
        return StoryCheckpointProgressRequest(isCurrent: () => false, publish: () async => false);
      }
      if (!scenes.checkpointProgressAvailable) {
        AppLogger().warning('[Story] checkpoint progress unconfirmed: capacity exhausted');
        return StoryCheckpointProgressRequest(isCurrent: () => false, publish: () async => false);
      }
      final task = scenes.acceptCatalog(
        visit: (sessionGeneration: lease.sessionGeneration, visitToken: lease.token),
        requestKey: Object(), isValid: valid, deadlineMs: deadline,
        checkpointProgress: true, initialBinding: initialBinding);
      return StoryCheckpointProgressRequest(
        isCurrent: () => scenes.isCatalogOwned(task),
        publish: () async {
          try {
            if (!await scenes.waitForCatalogHost(task)) return false;
            return await scenes.prepareAndRelayCatalogWithBinding(task, bindings,
              storyId: target.storyId, characterId: target.characterId, unityStoryId: target.unityStoryId,
              refreshFromServer: false,
              waitUntilRelayReady: () => communication.waitForStoryDataRelayReady(visit, deadline, task.ended),
              canRelay: () => communication.isStoryDataRelayReadyFor(visit));
          } finally {
            scenes.finishCheckpointProgress(task);
          }
        });
    },
    onUnitySurfaceVisibilityChanged:
        (visible) => unitySurfaceVisibility.state = visible,
    sessionLifecycle: ref.watch(sessionLifecycleProvider),
    currentVisit: () {
      final lease = leaseCoordinator.currentLease;
      return lease == null ? null : (lease.sessionGeneration, lease.token);
    },
    listenToUnityMessages: false,
    sessionState: sessionState,
  );
  ref.onDispose(service.dispose);
  return service;
}
