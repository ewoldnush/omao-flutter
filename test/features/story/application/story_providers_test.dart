import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:omao_app/app.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/platform/unity_bridge.dart';
import 'package:omao_app/core/platform/unity_message.dart';
import 'package:omao_app/core/router/app_router.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/storage/user_storage_service.dart';
import 'package:omao_app/features/story/application/providers/story_providers.dart';
import 'package:omao_app/features/story/application/services/story_bridge_service.dart';
import 'package:omao_app/features/story/application/services/story_control_lease_coordinator.dart';
import 'package:omao_app/features/story/application/services/story_unity_sync_coordinator.dart';
import 'package:omao_app/features/resonance/application/providers/signal_providers.dart';
import 'package:omao_app/features/device/application/control/device_control_providers.dart';
import 'package:omao_app/features/resonance/domain/models/player_state.dart';
import 'package:omao_app/features/story/domain/models/story_checkpoint.dart';
import 'package:omao_app/features/story/domain/models/story_progress.dart';
import 'package:omao_app/features/story/domain/repositories/story_repository.dart';

import '../../../support/test_resources.dart';
import '../../../support/fake_user_storage.dart';

const _unityChannel = MethodChannel('com.omao/unity');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const unityChannel = _unityChannel;

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(unityChannel, null);
  });

  test('story.bridge.startup.defers-user-storage-service', () {
    SharedPreferences.setMockInitialValues(const {});
    final bridge = UnityBridge();
    final lifecycle = SessionLifecycle();
    final container = ProviderContainer(
      overrides: [
        unityBridgeProvider.overrideWithValue(bridge),
        sessionLifecycleProvider.overrideWithValue(lifecycle),
      ],
    );
    addTearDown(() {
      container.dispose();
      bridge.dispose();
      lifecycle.dispose();
    });

    expect(
      () => container.read(storyUnitySyncCoordinatorProvider),
      returnsNormally,
    );
  });

  test('story.control.provider.owns-session-lifetime-ble-handoff', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final calls = _StoryControlCalls();
    final container = ProviderContainer(
      overrides: [
        sessionLifecycleProvider.overrideWithValue(lifecycle),
        signalModeNotifierProvider.overrideWith(
          () => _TrackingStorySignalModeNotifier(calls),
        ),
      ],
    );
    addTearDown(() {
      container.dispose();
      lifecycle.dispose();
    });

    final coordinator = container.read(storyControlLeaseCoordinatorProvider);
    final lease = await coordinator.acquire();
    expect(lease, isNotNull);
    expect(calls.enterCalls, 1);

    final termination = lifecycle.beginTermination(
      SessionTerminationReason.accountSwitch,
    );
    await _flush();
    lifecycle.completeTermination(termination);

    expect(calls.exitCalls, 1);
    expect(coordinator.currentLease, isNull);
  });

  test(
    'story.control.account-switch.old-termination-cannot-release-new-session-lease',
    () async {
      final lifecycle = SessionLifecycle()..beginSession('account-a');
      final calls = _StoryControlCalls();
      final container = ProviderContainer(
        overrides: [
          sessionLifecycleProvider.overrideWithValue(lifecycle),
          signalModeNotifierProvider.overrideWith(
            () => _TrackingStorySignalModeNotifier(calls),
          ),
        ],
      );
      addTearDown(() {
        container.dispose();
        lifecycle.dispose();
      });

      final coordinator = container.read(storyControlLeaseCoordinatorProvider);
      final accountALease = await coordinator.acquire();
      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      await _flush();
      lifecycle.completeTermination(termination);
      lifecycle.beginSession('account-b');
      final accountBLease = await coordinator.acquire();

      // Simulates an old asynchronous termination continuation arriving after
      // B is active. It must not reclaim B's newly acquired control lease.
      expect(
        await coordinator.forceReleaseForSessionTermination(
          invalidatedSessionGeneration: termination.invalidatedGeneration!,
        ),
        isFalse,
      );
      expect(accountALease, isNotNull);
      expect(accountBLease, isNotNull);
      expect(
        accountBLease!.sessionGeneration,
        isNot(accountALease!.sessionGeneration),
      );
      expect(coordinator.currentLease?.token, accountBLease.token);
      expect(calls.exitCalls, 1);
    },
  );

  test(
    'story.control.request-exit.release-failure-still-cleans-up-and-returns',
    () async {
      final bridge = UnityBridge();
      final lifecycle = SessionLifecycle()..beginSession('story-user');
      final manager = _CountingBleConnectionManager();
      final arbitrator = BleSignalArbitrator.forTestTarget(
        transport: manager,
        profile: LegacyDualMotorBleDeviceProfile(),
      );
      final surfaceVisibility = <bool>[];
      var returnRequests = 0;
      final service = StoryBridgeService(
        unityMessages: bridge.messages,
        sendToUnity: (_) async {},
        showUnity: () async {},
        showFlutter: () async {},
        initUnityEngine: () async {},
        storyRepository: _FakeStoryRepository(),
        signalArbitrator: arbitrator,
        invalidateStoryProgress: (_, _) {},
        invalidateStoryCheckpoints: (_) {},
        onUnitySurfaceVisibilityChanged: surfaceVisibility.add,
        listenToUnityMessages: false,
      );
      final controlLeaseCoordinator = StoryControlLeaseCoordinator(
        sessionLifecycle: lifecycle,
        enterStoryControl: () {},
        exitStoryControl: () => throw StateError('BLE exit failed'),
      );
      final syncCoordinator = StoryUnitySyncCoordinator(
        unityBridge: bridge,
        storyBridgeService: service,
        storyControlLeaseCoordinator: controlLeaseCoordinator,
        sessionLifecycle: lifecycle,
        pendingBuffer: StoryUnityPendingMessageBuffer(),
        onRequestExit: () => returnRequests++,
      );
      addTearDown(() async {
        await syncCoordinator.dispose();
        await controlLeaseCoordinator.dispose();
        service.dispose();
        arbitrator.dispose();
        manager.dispose();
        bridge.dispose();
        lifecycle.dispose();
      });

      await controlLeaseCoordinator.acquire();
      await _emitUnityMessage(
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger,
        const UnityMessage(type: UnityToFlutterMessages.requestExit),
      );
      await _flush();

      expect(controlLeaseCoordinator.currentLease, isNull);
      expect(surfaceVisibility, [false]);
      expect(returnRequests, 1);
    },
  );

  test(
    'story.control.request-exit.service-cleanup-failure-still-returns',
    () async {
      final bridge = UnityBridge();
      final lifecycle = SessionLifecycle()..beginSession('story-user');
      final manager = _CountingBleConnectionManager();
      final arbitrator = BleSignalArbitrator.forTestTarget(
        transport: manager,
        profile: LegacyDualMotorBleDeviceProfile(),
      );
      var exitCalls = 0;
      var returnRequests = 0;
      final service = StoryBridgeService(
        unityMessages: bridge.messages,
        sendToUnity: (_) async {},
        showUnity: () async {},
        showFlutter: () async {},
        initUnityEngine: () async {},
        storyRepository: _FakeStoryRepository(),
        signalArbitrator: arbitrator,
        invalidateStoryProgress: (_, _) {},
        invalidateStoryCheckpoints: (_) {},
        onUnitySurfaceVisibilityChanged:
            (_) => throw StateError('surface cleanup failed'),
        listenToUnityMessages: false,
      );
      final controlLeaseCoordinator = StoryControlLeaseCoordinator(
        sessionLifecycle: lifecycle,
        enterStoryControl: () {},
        exitStoryControl: () => exitCalls++,
      );
      final syncCoordinator = StoryUnitySyncCoordinator(
        unityBridge: bridge,
        storyBridgeService: service,
        storyControlLeaseCoordinator: controlLeaseCoordinator,
        sessionLifecycle: lifecycle,
        pendingBuffer: StoryUnityPendingMessageBuffer(),
        onRequestExit: () => returnRequests++,
      );
      addTearDown(() async {
        await syncCoordinator.dispose();
        await controlLeaseCoordinator.dispose();
        service.dispose();
        arbitrator.dispose();
        manager.dispose();
        bridge.dispose();
        lifecycle.dispose();
      });

      await controlLeaseCoordinator.acquire();
      await _emitUnityMessage(
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger,
        const UnityMessage(type: UnityToFlutterMessages.requestExit),
      );
      await _flush();

      expect(controlLeaseCoordinator.currentLease, isNull);
      expect(exitCalls, 1);
      expect(returnRequests, 1);
    },
  );

  test(
    'story.bridge.storage-transition.rebuilds-coordinator-without-ref-lifecycle-error',
    () async {
      final harness = await _StorageTransitionHarness.create();
      addTearDown(harness.dispose);
      final subscription = harness.container.listen(
        storyUnitySyncCoordinatorProvider,
        (_, __) {},
        fireImmediately: true,
      );
      addTearDown(subscription.close);
      await _emitUnityMessage(
        harness.messenger,
        const UnityMessage(type: UnityToFlutterMessages.configReady),
      );
      harness.storageNotifier.markReady();
      harness.lifecycle.beginSession('story-user');
      await _flush();

      expect(harness.sentTypes, contains(FlutterToUnityMessages.userProgress));
      expect(
        harness.sentTypes,
        contains(FlutterToUnityMessages.restoreUnlockProgress),
      );
    },
  );

  test(
    'story.bridge.storage-transition.active-session-config-ready-is-not-lost',
    () async {
      final harness = await _StorageTransitionHarness.create();
      addTearDown(harness.dispose);
      final subscription = harness.container.listen(
        storyUnitySyncCoordinatorProvider,
        (_, __) {},
        fireImmediately: true,
      );
      addTearDown(subscription.close);
      await _emitUnityMessage(
        harness.messenger,
        const UnityMessage(type: UnityToFlutterMessages.configReady),
      );
      harness.storageNotifier.markReady();
      harness.lifecycle.beginSession('story-user');
      await _flush();

      expect(
        harness.sentTypes.where(
          (type) => type == FlutterToUnityMessages.userProgress,
        ),
        hasLength(6),
      );
    },
  );

  testWidgets(
    'story.bridge.app-root.keeps-coordinator-subscribed-before-story-route',
    (tester) async {
      SharedPreferences.setMockInitialValues(const {});
      final created = Completer<void>();
      final bridge = UnityBridge();
      final lifecycle = SessionLifecycle();
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/startup',
            builder: (_, __) => const SizedBox.shrink(),
          ),
        ],
      );
      final container = ProviderContainer(
        overrides: [
          appRouterProvider.overrideWithValue(router),
          unityBridgeProvider.overrideWithValue(bridge),
          sessionLifecycleProvider.overrideWithValue(lifecycle),
          storyUnitySyncCoordinatorProvider.overrideWith((ref) {
            created.complete();
            return StoryUnitySyncCoordinator(
              unityBridge: ref.watch(unityBridgeProvider),
              storyBridgeService: null,
              storyControlLeaseCoordinator: ref.read(
                storyControlLeaseCoordinatorProvider,
              ),
              sessionLifecycle: ref.watch(sessionLifecycleProvider),
              pendingBuffer: StoryUnityPendingMessageBuffer(),
            );
          }),
        ],
      );
      addTearDown(() async {
        container.dispose();
        router.dispose();
        bridge.dispose();
        lifecycle.dispose();
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: const OmaoApp()),
      );
      await tester.pump();

      expect(created.isCompleted, isTrue);
    },
  );

  testWidgets(
    'story.control.app-root.creates-lease-coordinator-before-story-route',
    (tester) async {
      SharedPreferences.setMockInitialValues(const {});
      final created = Completer<void>();
      final bridge = UnityBridge();
      final lifecycle = SessionLifecycle();
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/startup',
            builder: (_, __) => const SizedBox.shrink(),
          ),
        ],
      );
      final container = ProviderContainer(
        overrides: [
          appRouterProvider.overrideWithValue(router),
          unityBridgeProvider.overrideWithValue(bridge),
          sessionLifecycleProvider.overrideWithValue(lifecycle),
          storyUnitySyncCoordinatorProvider.overrideWith(
            (ref) => StoryUnitySyncCoordinator(
              unityBridge: ref.watch(unityBridgeProvider),
              storyBridgeService: null,
              storyControlLeaseCoordinator: ref.read(
                storyControlLeaseCoordinatorProvider,
              ),
              sessionLifecycle: ref.watch(sessionLifecycleProvider),
              pendingBuffer: StoryUnityPendingMessageBuffer(),
            ),
          ),
          storyControlLeaseCoordinatorProvider.overrideWith((ref) {
            created.complete();
            final coordinator = StoryControlLeaseCoordinator(
              sessionLifecycle: ref.watch(sessionLifecycleProvider),
              enterStoryControl: () {},
              exitStoryControl: () {},
            );
            ref.onDispose(() => unawaited(coordinator.dispose()));
            return coordinator;
          }),
        ],
      );
      addTearDown(() async {
        container.dispose();
        router.dispose();
        bridge.dispose();
        lifecycle.dispose();
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: const OmaoApp()),
      );
      await tester.pump();

      expect(created.isCompleted, isTrue);
    },
  );

  test(
    'story.bridge.unity-ready-does-not-touch-a-single-peripheral-manager',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(unityChannel, (_) async => null);
      final bridge = UnityBridge();
      final manager = _CountingBleConnectionManager();
      final arbitrator = BleSignalArbitrator.forTestTarget(
        transport: manager,
        profile: LegacyDualMotorBleDeviceProfile(),
      );
      final container = _container(
        bridge: bridge,
        manager: manager,
        arbitrator: arbitrator,
      );

      container.read(sessionLifecycleProvider).beginSession('story-user');
      container.read(storyUnitySyncCoordinatorProvider);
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

      expect(manager.ensureReadyCalls, 0);
    },
  );

  test(
    'story.bridge.unity-ready-before-account-session-keeps-manager-isolated',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(unityChannel, (_) async => null);
      final bridge = UnityBridge();
      final manager = _CountingBleConnectionManager();
      final arbitrator = BleSignalArbitrator.forTestTarget(
        transport: manager,
        profile: LegacyDualMotorBleDeviceProfile(),
      );
      final container = _container(
        bridge: bridge,
        manager: manager,
        arbitrator: arbitrator,
      );

      container.read(storyUnitySyncCoordinatorProvider);
      container.read(storyBridgeServiceProvider).onUnitySurfaceShown();
      await _emitUnityMessage(
        messenger,
        const UnityMessage(type: UnityToFlutterMessages.unityReady),
      );

      expect(manager.ensureReadyCalls, 0);
    },
  );

  test(
    'story.bridge.unity-ready-does-not-retry-a-legacy-manager-preparation',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(unityChannel, (_) async => null);
      final bridge = UnityBridge();
      final manager = _CountingBleConnectionManager(results: [false, true]);
      final arbitrator = BleSignalArbitrator.forTestTarget(
        transport: manager,
        profile: LegacyDualMotorBleDeviceProfile(),
      );
      final container = _container(
        bridge: bridge,
        manager: manager,
        arbitrator: arbitrator,
      );

      container.read(sessionLifecycleProvider).beginSession('story-user');
      container.read(storyUnitySyncCoordinatorProvider);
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

      expect(manager.ensureReadyCalls, 0);
    },
  );

  test('story.bridge.config-ready.publishes-account-progress', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final sentTypes = <String>[];
    messenger.setMockMethodCallHandler(unityChannel, (call) async {
      if (call.method == 'sendToUnity') {
        sentTypes.add(
          (call.arguments as Map<Object?, Object?>)['type']! as String,
        );
      }
      return null;
    });
    final bridge = UnityBridge();
    final manager = _CountingBleConnectionManager();
    final arbitrator = BleSignalArbitrator.forTestTarget(
      transport: manager,
      profile: LegacyDualMotorBleDeviceProfile(),
    );
    final container = _container(
      bridge: bridge,
      manager: manager,
      arbitrator: arbitrator,
    );

    container.read(sessionLifecycleProvider).beginSession('story-user');
    container.read(storyUnitySyncCoordinatorProvider);
    await _emitUnityMessage(
      messenger,
      const UnityMessage(type: UnityToFlutterMessages.configReady),
    );
    await _flush();

    expect(
      sentTypes.where((type) => type == FlutterToUnityMessages.userProgress),
      hasLength(6),
    );
    expect(
      sentTypes.where(
        (type) => type == FlutterToUnityMessages.restoreUnlockProgress,
      ),
      hasLength(6),
    );
  });

  test(
    'story.bridge.account-session.progress-request.suppresses-when-inactive',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final sentTypes = <String>[];
      messenger.setMockMethodCallHandler(unityChannel, (call) async {
        if (call.method == 'sendToUnity') {
          sentTypes.add(
            (call.arguments as Map<Object?, Object?>)['type']! as String,
          );
        }
        return null;
      });
      final bridge = UnityBridge();
      final manager = _CountingBleConnectionManager();
      final arbitrator = BleSignalArbitrator.forTestTarget(
        transport: manager,
        profile: LegacyDualMotorBleDeviceProfile(),
      );
      final container = _container(
        bridge: bridge,
        manager: manager,
        arbitrator: arbitrator,
      );

      container.read(storyUnitySyncCoordinatorProvider);
      await _emitUnityMessage(
        messenger,
        const UnityMessage(type: UnityToFlutterMessages.requestUserProgress),
      );
      await _flush();

      expect(sentTypes, isNot(contains(FlutterToUnityMessages.userProgress)));
      expect(
        sentTypes,
        isNot(contains(FlutterToUnityMessages.restoreUnlockProgress)),
      );
    },
  );

  test(
    'story.bridge.account-session.termination.blocks-inflight-publish',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final sentTypes = <String>[];
      messenger.setMockMethodCallHandler(unityChannel, (call) async {
        if (call.method == 'sendToUnity') {
          sentTypes.add(
            (call.arguments as Map<Object?, Object?>)['type']! as String,
          );
        }
        return null;
      });
      final barrier = Completer<void>();
      final repository = _FakeStoryRepository(syncBarrier: barrier);
      final bridge = UnityBridge();
      final manager = _CountingBleConnectionManager();
      final arbitrator = BleSignalArbitrator.forTestTarget(
        transport: manager,
        profile: LegacyDualMotorBleDeviceProfile(),
      );
      final container = _container(
        bridge: bridge,
        manager: manager,
        arbitrator: arbitrator,
        repository: repository,
      );
      final lifecycle = container.read(sessionLifecycleProvider);
      lifecycle.beginSession('story-user');
      container.read(storyUnitySyncCoordinatorProvider);

      await _emitUnityMessage(
        messenger,
        const UnityMessage(type: UnityToFlutterMessages.configReady),
      );
      await _flush();
      lifecycle.beginTermination(SessionTerminationReason.accountSwitch);
      barrier.complete();
      await _flush();

      expect(sentTypes, isNot(contains(FlutterToUnityMessages.userProgress)));
      expect(
        sentTypes,
        isNot(contains(FlutterToUnityMessages.restoreUnlockProgress)),
      );
    },
  );

  test(
    'story.bridge.account-switch.old-session-cannot-publish-into-new-session',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final sentTypes = <String>[];
      messenger.setMockMethodCallHandler(unityChannel, (call) async {
        if (call.method == 'sendToUnity') {
          sentTypes.add(
            (call.arguments as Map<Object?, Object?>)['type']! as String,
          );
        }
        return null;
      });
      final barrier = Completer<void>();
      final bridge = UnityBridge();
      final manager = _CountingBleConnectionManager();
      final arbitrator = BleSignalArbitrator.forTestTarget(
        transport: manager,
        profile: LegacyDualMotorBleDeviceProfile(),
      );
      final container = _container(
        bridge: bridge,
        manager: manager,
        arbitrator: arbitrator,
        repository: _FakeStoryRepository(syncBarrier: barrier),
      );
      final lifecycle = container.read(sessionLifecycleProvider);
      lifecycle.beginSession('account-a');
      container.read(storyUnitySyncCoordinatorProvider);
      await _emitUnityMessage(
        messenger,
        const UnityMessage(type: UnityToFlutterMessages.configReady),
      );
      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      lifecycle.completeTermination(termination);
      lifecycle.beginSession('account-b');
      barrier.complete();
      await _flush();

      expect(
        sentTypes.where(
          (type) =>
              type == FlutterToUnityMessages.userProgress ||
              type == FlutterToUnityMessages.restoreUnlockProgress,
        ),
        isEmpty,
        reason: 'A continuation must be invalidated',
      );
      await _emitUnityMessage(
        messenger,
        const UnityMessage(type: UnityToFlutterMessages.requestUserProgress),
      );
      await _flush();
      expect(sentTypes, contains(FlutterToUnityMessages.userProgress));
    },
  );

  test(
    'story.bridge.service-recreation.does-not-double-subscribe-or-double-publish',
    () async {
      final harness = await _StorageTransitionHarness.create();
      addTearDown(harness.dispose);
      harness.container.read(storyUnitySyncCoordinatorProvider);
      harness.storageNotifier.markReady();
      harness.container.read(storyUnitySyncCoordinatorProvider);
      harness.lifecycle.beginSession('story-user');
      await _emitUnityMessage(
        harness.messenger,
        const UnityMessage(type: UnityToFlutterMessages.configReady),
      );

      expect(
        harness.sentTypes.where(
          (type) => type == FlutterToUnityMessages.userProgress,
        ),
        hasLength(6),
      );
    },
  );

  test(
    'story.control.provider.storage-transition-preserves-active-lease',
    () async {
      final calls = _StoryControlCalls();
      final harness = await _StorageTransitionHarness.create(
        additionalOverrides: [
          signalModeNotifierProvider.overrideWith(
            () => _TrackingStorySignalModeNotifier(calls),
          ),
        ],
      );
      addTearDown(harness.dispose);
      harness.lifecycle.beginSession('story-user');
      harness.container.read(storyUnitySyncCoordinatorProvider);
      final coordinator = harness.container.read(
        storyControlLeaseCoordinatorProvider,
      );
      final lease = await coordinator.acquire();

      harness.storageNotifier.markReady();
      await _flush();
      final afterTransition = harness.container.read(
        storyControlLeaseCoordinatorProvider,
      );

      expect(lease, isNotNull);
      expect(identical(afterTransition, coordinator), isTrue);
      expect(afterTransition.currentLease?.token, lease?.token);
      expect(calls.enterCalls, 1);
      expect(calls.exitCalls, 0);
    },
  );

  test(
    'story.control.request-exit.releases-durable-lease-after-service-recreation',
    () async {
      final calls = _StoryControlCalls();
      final harness = await _StorageTransitionHarness.create(
        additionalOverrides: [
          signalModeNotifierProvider.overrideWith(
            () => _TrackingStorySignalModeNotifier(calls),
          ),
        ],
      );
      addTearDown(harness.dispose);
      harness.lifecycle.beginSession('story-user');
      final coordinator = harness.container.read(
        storyControlLeaseCoordinatorProvider,
      );
      await coordinator.acquire();
      harness.container.read(storyUnitySyncCoordinatorProvider);

      // This rebuild creates a new StoryBridgeService whose private
      // `_storyControlActive` is false. requestExit must still release the
      // durable app-lifetime lease acquired above.
      harness.storageNotifier.markReady();
      await _flush();
      harness.container.read(storyUnitySyncCoordinatorProvider);
      await _flush();
      await _emitUnityMessage(
        harness.messenger,
        const UnityMessage(type: UnityToFlutterMessages.requestExit),
      );

      expect(coordinator.currentLease, isNull);
      expect(calls.exitCalls, 1);
    },
  );
}

ProviderContainer _container({
  required UnityBridge bridge,
  required _CountingBleConnectionManager manager,
  required BleSignalArbitrator arbitrator,
  StoryRepository? repository,
}) {
  final resources = TestResources();
  // Preserve the previous disposal order: container → bridge → arbitrator →
  // connection manager.
  resources.own(manager, (manager) => manager.dispose());
  resources.own(arbitrator, (arbitrator) => arbitrator.dispose());
  resources.own(bridge, (bridge) => bridge.dispose());
  final lifecycle = resources.own(
    SessionLifecycle(),
    (value) => value.dispose(),
  );
  addTearDown(resources.dispose);
  return resources.providerContainer(
    overrides: [
      unityBridgeProvider.overrideWithValue(bridge),
      storyRepositoryProvider.overrideWithValue(
        repository ?? _FakeStoryRepository(),
      ),
      bleSignalArbitratorProvider.overrideWithValue(arbitrator),
      sessionLifecycleProvider.overrideWithValue(lifecycle),
      // This harness supplies a fake repository directly, so it can exercise
      // the coordinator's business behavior without opening user storage.
      storyUnitySyncCoordinatorProvider.overrideWith(
        (ref) => StoryUnitySyncCoordinator(
          unityBridge: ref.watch(unityBridgeProvider),
          storyBridgeService: ref.watch(storyBridgeServiceProvider),
          storyControlLeaseCoordinator: ref.read(
            storyControlLeaseCoordinatorProvider,
          ),
          sessionLifecycle: ref.watch(sessionLifecycleProvider),
          pendingBuffer: StoryUnityPendingMessageBuffer(),
        ),
      ),
    ],
  );
}

Future<void> _emitUnityMessage(
  BinaryMessenger messenger,
  UnityMessage message,
) async {
  // ignore: deprecated_member_use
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

Future<void> _flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

class _StoryControlCalls {
  var enterCalls = 0;
  var exitCalls = 0;
}

class _TrackingStorySignalModeNotifier extends SignalModeNotifier {
  _TrackingStorySignalModeNotifier(this.calls);

  final _StoryControlCalls calls;

  @override
  SignalMode build() => SignalMode.off;

  @override
  Future<void> enterStoryControl() async {
    calls.enterCalls++;
  }

  @override
  Future<void> exitStoryControl() async {
    calls.exitCalls++;
  }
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

class _ControlledUserStorageNotifier extends UserStorageNotifier {
  _ControlledUserStorageNotifier(this.storage);

  final UserStorageService storage;

  @override
  AsyncValue<UserStorageService> build() => const AsyncLoading();

  void markReady() => state = AsyncData(storage);
}

class _StorageTransitionHarness {
  _StorageTransitionHarness._({
    required this.resources,
    required this.container,
    required this.storageNotifier,
    required this.lifecycle,
    required this.messenger,
  });

  final TestResources resources;
  final ProviderContainer container;
  final _ControlledUserStorageNotifier storageNotifier;
  final SessionLifecycle lifecycle;
  final BinaryMessenger messenger;
  final sentTypes = <String>[];

  static Future<_StorageTransitionHarness> create({
    List<Override> additionalOverrides = const [],
  }) async {
    final resources = TestResources();
    final fixture = resources.own(
      await FakeUserStorage.create(),
      (value) => value.dispose(),
    );
    final storage = await fixture.open('story-user');
    final notifier = _ControlledUserStorageNotifier(storage);
    final bridge = resources.own(UnityBridge(), (value) => value.dispose());
    final manager = resources.own(
      _CountingBleConnectionManager(),
      (value) => value.dispose(),
    );
    final arbitrator = resources.own(
      BleSignalArbitrator.forTestTarget(
        transport: manager,
        profile: LegacyDualMotorBleDeviceProfile(),
      ),
      (value) => value.dispose(),
    );
    final lifecycle = resources.own(
      SessionLifecycle(),
      (value) => value.dispose(),
    );
    final container = resources.providerContainer(
      overrides: [
        userStorageNotifierProvider.overrideWith(() => notifier),
        unityBridgeProvider.overrideWithValue(bridge),
        storyRepositoryProvider.overrideWithValue(_FakeStoryRepository()),
        bleSignalArbitratorProvider.overrideWithValue(arbitrator),
        sessionLifecycleProvider.overrideWithValue(lifecycle),
        ...additionalOverrides,
      ],
    );
    final harness = _StorageTransitionHarness._(
      resources: resources,
      container: container,
      storageNotifier: notifier,
      lifecycle: lifecycle,
      messenger:
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_unityChannel, (call) async {
          if (call.method == 'sendToUnity') {
            harness.sentTypes.add(
              (call.arguments as Map<Object?, Object?>)['type']! as String,
            );
          }
          return null;
        });
    return harness;
  }

  Future<void> dispose() => resources.dispose();
}

class _FakeStoryRepository implements StoryRepository {
  _FakeStoryRepository({this.syncBarrier});

  final Completer<void>? syncBarrier;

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
  ) async {
    await syncBarrier?.future;
    return const [];
  }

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
