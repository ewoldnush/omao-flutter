import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:omao_app/features/auth/domain/repositories/auth_repository.dart';
import '../../../support/fake_user_storage.dart';
import 'package:omao_app/bridges/unity_device/unity_device_bridge.dart';
import 'package:omao_app/bridges/unity_device/unity_communication_coordinator.dart';
import 'package:omao_app/bridges/unity_device/unity_host_visit_lifecycle.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/platform/unity_bridge.dart';
import 'package:omao_app/core/platform/unity_message.dart';
import 'package:omao_app/core/platform/unity_ingress_message.dart';
import 'package:omao_app/core/platform/unity_host_protocol.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/storage/user_storage_service.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';
import 'package:omao_app/features/auth/domain/models/verification_status.dart';
import 'package:omao_app/features/device/application/providers/device_history_providers.dart';
import 'package:omao_app/features/story/application/providers/story_providers.dart';
import 'package:omao_app/features/story/application/services/story_bridge_service.dart';
import 'package:omao_app/features/story/application/services/story_control_lease_coordinator.dart';
import 'package:omao_app/features/story/application/services/story_entry_coordinator.dart';
import 'package:omao_app/features/story/application/services/story_unity_sync_coordinator.dart';
import 'package:omao_app/features/story/domain/models/story_checkpoint.dart';
import 'package:omao_app/features/story/domain/models/story_progress.dart';
import 'package:omao_app/features/story/domain/repositories/story_repository.dart';
import 'package:omao_app/features/story/presentation/screens/story_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('story.entry.pending-cutover.completes-only-latest-bootstrap', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final sessions = SessionLifecycle()..beginSession('user-1');
    final unity = _FakeUnityBridge();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const nativeChannel = MethodChannel('com.omao/native');
    const unityChannel = MethodChannel('com.omao/unity');
    final states = <Map<String, dynamic>>[];
    final messages = <Map<String, dynamic>>[];
    final hostCalls = <String>[];
    messenger.setMockMethodCallHandler(nativeChannel, (call) async {
      hostCalls.add(call.method);
      if (call.method == 'queryUnityHostAdmission') {
        return {
          'status': 'idle',
          'nativeIncarnation': 'widget-registry',
          'admissionRevision': 1,
        };
      }
      if (call.method == 'beginUnityVisit') {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        return {
          'entryOperationId': args['entryOperationId'],
          'hostVisitToken': 7,
          'canRelay': false,
        };
      }
      if (call.method == 'advanceStorySceneGeneration') {
        return {
          ...Map<String, dynamic>.from(call.arguments as Map),
          'status': 'registered',
        };
      }
      if (call.method == 'finishUnityVisit') {
        return {'notification': 'skipped', 'hostState': 'ended'};
      }
      return null;
    });
    messenger.setMockMethodCallHandler(unityChannel, (call) async {
      final args = Map<String, dynamic>.from(call.arguments as Map);
      if (call.method == 'submitUnityState') {
        states.add(args);
        return {
          'hostVisitToken': args['hostVisitToken'],
          'availabilityRevision': args['availabilityRevision'],
          'attemptId': args['attemptId'],
          'status': 'queued',
        };
      }
      if (call.method == 'relayStorySceneMessage') {
        messages.add(args);
        return {...args, 'status': 'relayed'};
      }
      return null;
    });
    final container = ProviderContainer(
      overrides: [
        _isolatedHostOverride(),
        userStorageNotifierProvider.overrideWith(
          () => _RebuildableUserStorageNotifier(_NoopUserStorageService()),
        ),
        sessionLifecycleProvider.overrideWithValue(sessions),
        unityBridgeProvider.overrideWithValue(unity),
        storyRepositoryProvider.overrideWithValue(_FakeStoryRepository()),
        authNotifierProvider.overrideWith(_VerifiedAuthNotifier.new),
        hasEverConnectedDeviceProvider.overrideWith((_) async => true),
      ],
    );
    addTearDown(() {
      container.dispose();
      unity.dispose();
      sessions.dispose();
      messenger.setMockMethodCallHandler(nativeChannel, null);
      messenger.setMockMethodCallHandler(unityChannel, null);
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: StoryScreen(initialStoryId: 'ch01_v0_stage_sec01'),
        ),
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.pump();
    }
    expect(hostCalls.where((call) => call == 'beginUnityVisit'), hasLength(1));
    expect(hostCalls.where((call) => call == 'showUnityVisit'), hasLength(1));
    final handle = container.read(storyEntryCoordinatorProvider).current!;
    final originalDeadline = handle.deadlineMs;
    expect(handle.completion, StoryEntryCompletion.pending);
    unity.emit(
      const UnityMessage(type: UnityToFlutterMessages.requestNextStory),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    expect(messages, isEmpty);
    expect(handle.deadlineMs, originalDeadline);
    final communication = container.read(unityDeviceCommunicationProvider);
    final entry = communication.entryOperationId!;
    communication.handleHostEvent(
      UnityHostEvent.fromMap({
        'type': 'hostState',
        'entryOperationId': entry,
        'hostVisitToken': 7,
        'hostStateRevision': 1,
        'hostPresented': true,
        'canRelay': true,
      }),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    expect(states, isNotEmpty);
    final state = states.last;
    communication.handleHostEvent(
      UnityHostEvent.fromMap({
        'type': 'relayCompleted',
        'entryOperationId': entry,
        'hostVisitToken': 7,
        'availabilityRevision': state['availabilityRevision'],
        'attemptId': state['attemptId'],
        'closedSyncGeneration': state['closedSyncGeneration'],
      }),
    );
    for (var i = 0; i < 80 && messages.length < 3; i++) {
      await tester.pump(const Duration(milliseconds: 1));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1)),
      );
    }
    final sent =
        messages
            .map((args) => Map<String, dynamic>.from(args['message'] as Map))
            .toList();
    expect(
      sent.map((message) => message['type']),
      [
        FlutterToUnityMessages.enterScene,
        FlutterToUnityMessages.userProgress,
        FlutterToUnityMessages.restoreUnlockProgress,
      ],
      reason:
          'scene=${container.read(storySceneCoordinatorProvider).current?.phase} '
          'failure=${container.read(storySceneCoordinatorProvider).current?.failure} '
          'host=$hostCalls',
    );
    expect((sent.first['data'] as Map)['storyId'], 'ch01_v0_stage_sec02');
    for (
      var i = 0;
      i < 80 && handle.completion == StoryEntryCompletion.pending;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 1));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1)),
      );
    }
    expect(handle.completion, StoryEntryCompletion.completed);
    expect(hostCalls.where((call) => call == 'beginUnityVisit'), hasLength(1));
    expect(hostCalls.where((call) => call == 'showUnityVisit'), hasLength(1));
    communication.handleHostEvent(
      UnityHostEvent.fromMap({
        'type': 'hostState',
        'entryOperationId': entry,
        'hostVisitToken': 7,
        'hostStateRevision': 2,
        'hostPresented': false,
        'canRelay': false,
        'lifecycle': 'suspended',
      }),
    );
    await tester.pump();
    expect(handle.completion, StoryEntryCompletion.completed);
    expect(
      container.read(storyControlLeaseCoordinatorProvider).currentLease,
      isNotNull,
    );
    communication.handleHostEvent(
      UnityHostEvent.fromMap({
        'type': 'hostState',
        'entryOperationId': entry,
        'hostVisitToken': 7,
        'hostStateRevision': 3,
        'hostPresented': true,
        'canRelay': true,
        'lifecycle': 'foreground',
      }),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    expect(handle.completion, StoryEntryCompletion.completed);
    expect(
      ((states.last['bluetoothToggle'] as Map)['data'] as Map)['enabled'],
      isFalse,
    );
    expect(messages, hasLength(3));
    expect(hostCalls.where((call) => call == 'beginUnityVisit'), hasLength(1));
    expect(hostCalls.where((call) => call == 'showUnityVisit'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('story.scene.fault-return.waits-for-host-and-retains-page', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final sessions = SessionLifecycle()..beginSession('user-1');
    final unity = _FakeUnityBridge();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const nativeChannel = MethodChannel('com.omao/native');
    const unityChannel = MethodChannel('com.omao/unity');
    final registration = Completer<Map<String, dynamic>>();
    final states = <Map<String, dynamic>>[];
    var registrations = 0;
    var terminals = 0;
    messenger.setMockMethodCallHandler(nativeChannel, (call) async {
      if (call.method == 'queryUnityHostAdmission') {
        return {
          'status': 'idle',
          'nativeIncarnation': 'fault-registry',
          'admissionRevision': 1,
        };
      }
      if (call.method == 'beginUnityVisit') {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        return {
          'entryOperationId': args['entryOperationId'],
          'hostVisitToken': 7,
          'canRelay': false,
        };
      }
      if (call.method == 'advanceStorySceneGeneration') {
        registrations++;
        return registration.future;
      }
      if (call.method == 'finishUnityVisit') {
        terminals++;
        return {'notification': 'unknown', 'hostState': 'returning'};
      }
      return null;
    });
    messenger.setMockMethodCallHandler(unityChannel, (call) async {
      final args = Map<String, dynamic>.from(call.arguments as Map);
      if (call.method == 'submitUnityState') {
        states.add(args);
        return {
          'hostVisitToken': args['hostVisitToken'],
          'availabilityRevision': args['availabilityRevision'],
          'attemptId': args['attemptId'],
          'status': 'queued',
        };
      }
      if (call.method == 'relayStorySceneMessage') {
        return {...args, 'status': 'relayed'};
      }
      return null;
    });
    final container = ProviderContainer(
      overrides: [
        _isolatedHostOverride(),
        userStorageNotifierProvider.overrideWith(
          () => _RebuildableUserStorageNotifier(_NoopUserStorageService()),
        ),
        sessionLifecycleProvider.overrideWithValue(sessions),
        unityBridgeProvider.overrideWithValue(unity),
        storyRepositoryProvider.overrideWithValue(_FakeStoryRepository()),
        authNotifierProvider.overrideWith(_VerifiedAuthNotifier.new),
        hasEverConnectedDeviceProvider.overrideWith((_) async => true),
      ],
    );
    addTearDown(() {
      if (!registration.isCompleted) registration.complete({});
      container.dispose();
      unity.dispose();
      sessions.dispose();
      messenger.setMockMethodCallHandler(nativeChannel, null);
      messenger.setMockMethodCallHandler(unityChannel, null);
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: StoryScreen()),
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.pump();
    }
    final communication = container.read(unityDeviceCommunicationProvider);
    final entry = communication.entryOperationId!;
    communication.handleHostEvent(
      UnityHostEvent.fromMap({
        'type': 'hostState',
        'entryOperationId': entry,
        'hostVisitToken': 7,
        'hostStateRevision': 1,
        'hostPresented': true,
        'canRelay': true,
      }),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    expect(states, isNotEmpty);
    final state = states.last;
    communication.handleHostEvent(
      UnityHostEvent.fromMap({
        'type': 'relayCompleted',
        'entryOperationId': entry,
        'hostVisitToken': 7,
        'availabilityRevision': state['availabilityRevision'],
        'attemptId': state['attemptId'],
        'closedSyncGeneration': state['closedSyncGeneration'],
      }),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    expect(
      container.read(storyEntryCoordinatorProvider).current?.completion,
      StoryEntryCompletion.completed,
    );
    unity.emit(
      const UnityMessage(
        type: UnityToFlutterMessages.requestNextStory,
        data: {'storyId': 'ch01_v0_stage_sec01'},
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    expect(registrations, 1);
    unity.emit(
      const UnityMessage(type: UnityToFlutterMessages.requestNextStory),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    expect(registrations, 1);
    expect(terminals, 1);
    expect(find.text('切换剧情未完成，请重新进入剧情'), findsNothing);
    communication.handleHostEvent(
      UnityHostEvent.fromMap({
        'type': 'hostEnded',
        'entryOperationId': entry,
        'hostVisitToken': 7,
        'nativeIncarnation': 'wrong',
      }),
    );
    await tester.pump();
    expect(find.text('切换剧情未完成，请重新进入剧情'), findsNothing);
    communication.handleHostEvent(
      UnityHostEvent.fromMap({
        'type': 'hostEnded',
        'entryOperationId': entry,
        'hostVisitToken': 7,
        'nativeIncarnation': 'fault-registry',
      }),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('切换剧情未完成，请重新进入剧情'), findsOneWidget);
    expect(find.text('剧情服务暂未恢复，请稍后重试'), findsOneWidget);
    expect(
      tester
          .widget<ElevatedButton>(find.widgetWithText(ElevatedButton, '重试'))
          .onPressed,
      isNull,
    );
    unity.emit(const UnityMessage(type: UnityToFlutterMessages.requestExit));
    await tester.pump();
    expect(find.byType(StoryScreen), findsOneWidget);
    expect(terminals, 1);
    registration.complete({});
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('story.entry.verification-rebuild.shows-current-host', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final fixture = await tester.runAsync(FakeUserStorage.create);
    final repository = _GateAuthRepository();
    final unity = _FakeUnityBridge();
    final nativeCalls = <MethodCall>[];
    const unityChannel = MethodChannel('com.omao/unity');
    const nativeChannel = MethodChannel('com.omao/native');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(unityChannel, (call) async {
      if (call.method == 'submitUnityState') {
        final args = call.arguments as Map<Object?, Object?>;
        return {
          'hostVisitToken': args['hostVisitToken'],
          'availabilityRevision': args['availabilityRevision'],
          'attemptId': args['attemptId'],
          'status': 'queued',
        };
      }
      return null;
    });
    messenger.setMockMethodCallHandler(nativeChannel, (call) async {
      nativeCalls.add(call);
      if (call.method == 'queryUnityHostAdmission') {
        return {
          'status': 'idle',
          'nativeIncarnation': 'test-registry',
          'admissionRevision': 1,
        };
      }
      if (call.method == 'beginUnityVisit') {
        final args = call.arguments as Map<Object?, Object?>;
        return {
          'entryOperationId': args['entryOperationId'],
          'hostVisitToken': 7,
          'canRelay': false,
        };
      }
      return null;
    });
    final container = ProviderContainer(
      overrides: [
        _isolatedHostOverride(),
        fixture!.providerOverride,
        authRepositoryProvider.overrideWithValue(repository),
        unityBridgeProvider.overrideWithValue(unity),
        hasEverConnectedDeviceProvider.overrideWith((_) async => true),
      ],
    );
    var storageCleaned = false;
    addTearDown(() async {
      container.dispose();
      unity.dispose();
      messenger.setMockMethodCallHandler(nativeChannel, null);
      messenger.setMockMethodCallHandler(unityChannel, null);
      if (!storageCleaned) {
        await fixture.dispose().timeout(const Duration(seconds: 5));
      }
    });
    await tester.runAsync(() async {
      container.read(authNotifierProvider);
      for (
        var i = 0;
        i < 300 && container.read(authNotifierProvider).valueOrNull == null;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    expect(container.read(authNotifierProvider).valueOrNull?.id, 'story-user');
    final oldStorage = container.read(userStorageNotifierProvider).requireValue;
    final oldService = container.read(storyBridgeServiceProvider);
    final oldBinding = container.read(storyEntryDataBindingProvider)!;
    final generation = container.read(sessionLifecycleProvider).generation;
    final initialEpoch = container.read(userStorageEpochProvider);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: StoryScreen()),
      ),
    );
    await tester.runAsync(() async {
      for (
        var i = 0;
        i < 300 && !nativeCalls.any((call) => call.method == 'showUnityVisit');
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 10));
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    final currentService = container.read(storyBridgeServiceProvider);
    final owner = container.read(storyControlLeaseCoordinatorProvider);
    expect(repository.reads, 2);
    expect(container.read(userStorageEpochProvider), greaterThan(initialEpoch));
    expect(
      identical(
        container.read(userStorageNotifierProvider).requireValue,
        oldStorage,
      ),
      isFalse,
    );
    expect(identical(currentService, oldService), isFalse);
    expect(oldBinding.isCurrent, isFalse);
    final currentBinding = container.read(storyEntryDataBindingProvider)!;
    expect(currentBinding.service, same(currentService));
    expect(currentBinding.revision, greaterThan(oldBinding.revision));
    expect(
      (await oldService.showStoryMenu()).status,
      StoryEntryStatus.cancelled,
    );
    expect(
      nativeCalls.where((c) => c.method == 'beginUnityVisit'),
      hasLength(1),
    );
    expect(
      nativeCalls.where((c) => c.method == 'showUnityVisit'),
      hasLength(1),
    );
    final beginArgs =
        nativeCalls.singleWhere((c) => c.method == 'beginUnityVisit').arguments
            as Map<Object?, Object?>;
    final showArgs =
        nativeCalls.singleWhere((c) => c.method == 'showUnityVisit').arguments
            as Map<Object?, Object?>;
    expect(showArgs['entryOperationId'], beginArgs['entryOperationId']);
    expect(owner.currentLease?.sessionGeneration, generation);
    expect(owner.currentLease?.phase, StoryControlPhase.entering);
    final entryDeadline = container
        .read(storyEntryCoordinatorProvider)
        .deadlineForGeneration(generation);
    expect(entryDeadline, isNotNull);
    expect(
      container.read(unityDeviceBridgeProvider).startupDeadlineMs,
      entryDeadline,
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
    });
    container.dispose();
    await tester.runAsync(() async {
      var done = false;
      final cleanup = fixture.dispose().whenComplete(() => done = true);
      for (var i = 0; i < 2000 && !done; i++) {
        await tester.pump(const Duration(milliseconds: 10));
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      if (!done) throw StateError('Storage cleanup did not complete');
      await cleanup;
      storageCleaned = true;
    });
  });

  testWidgets('story.entry.gate-disposal.cancels-before-launch', (
    tester,
  ) async {
    final waiting = Completer<void>();
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final unity = _FakeUnityBridge();
    final lease = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () {},
      exitStoryControl: () {},
    );
    var calls = 0;
    final service = StoryBridgeService(
      enableLegacyTestTransport: true,
      unityMessages: unity.messages,
      sendToUnity: (_) async {},
      showUnity: () async {
        calls++;
      },
      showFlutter: () async {},
      initUnityEngine: () async {},
      storyRepository: _FakeStoryRepository(),
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
      listenToUnityMessages: false,
    );
    final auth = _VerifiedAuthNotifier(onRefresh: () => waiting.future);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storyRepositoryProvider.overrideWithValue(_FakeStoryRepository()),
          userStorageNotifierProvider.overrideWith(
            () => _RebuildableUserStorageNotifier(_NoopUserStorageService()),
          ),
          sessionLifecycleProvider.overrideWithValue(lifecycle),
          unityBridgeProvider.overrideWithValue(unity),
          storyControlLeaseCoordinatorProvider.overrideWithValue(lease),
          storyBridgeServiceProvider.overrideWithValue(service),
          authNotifierProvider.overrideWith(() => auth),
          hasEverConnectedDeviceProvider.overrideWith((_) async => true),
        ],
        child: const MaterialApp(home: StoryScreen()),
      ),
    );
    await tester.pump();
    expect(auth.refreshCalls, 1);
    await tester.pumpWidget(const SizedBox());
    waiting.complete();
    await tester.pump();
    expect(calls, 0);
    expect(lease.currentLease, isNull);
    expect(tester.takeException(), isNull);
    addTearDown(() async {
      await lease.dispose();
      lifecycle.dispose();
      service.dispose();
      unity.dispose();
    });
  });

  testWidgets('story.entry.background-gate.defers-unity-launch', (
    tester,
  ) async {
    final gate = Completer<void>();
    final auth = _VerifiedAuthNotifier(onRefresh: () => gate.future);
    final sessions = SessionLifecycle()..beginSession('user-1');
    final unity = _FakeUnityBridge();
    final deviceBridge = UnityDeviceBridge(clock: StopwatchUnityDeviceClock());
    final leases = StoryControlLeaseCoordinator(
      sessionLifecycle: sessions,
      enterStoryControl: () {},
      exitStoryControl: () {},
    );
    var initializations = 0;
    final service = StoryBridgeService(
      unityMessages: unity.messages,
      sendToUnity: (_) async {},
      showUnity: () async {},
      showFlutter: () async {},
      initUnityEngine: () async {
        initializations++;
      },
      storyRepository: _FakeStoryRepository(),
      invalidateStoryProgress: (_, __) {},
      invalidateStoryCheckpoints: (_) {},
      sessionLifecycle: sessions,
      listenToUnityMessages: false,
    );
    addTearDown(() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await leases.dispose();
      service.dispose();
      deviceBridge.dispose();
      unity.dispose();
      sessions.dispose();
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          userStorageNotifierProvider.overrideWith(
            () => _RebuildableUserStorageNotifier(_NoopUserStorageService()),
          ),
          sessionLifecycleProvider.overrideWithValue(sessions),
          unityBridgeProvider.overrideWithValue(unity),
          unityDeviceBridgeProvider.overrideWithValue(deviceBridge),
          storyRepositoryProvider.overrideWithValue(_FakeStoryRepository()),
          storyControlLeaseCoordinatorProvider.overrideWithValue(leases),
          storyBridgeServiceProvider.overrideWithValue(service),
          authNotifierProvider.overrideWith(() => auth),
          hasEverConnectedDeviceProvider.overrideWith((_) async => true),
        ],
        child: const MaterialApp(home: StoryScreen()),
      ),
    );
    await tester.pump();
    expect(auth.refreshCalls, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    gate.complete();
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    expect(leases.currentLease, isNull);
    expect(initializations, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    for (var i = 0; i < 8; i++) {
      await tester.pump();
    }
    expect(leases.currentLease, isNotNull);
    expect(initializations, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  for (final change in ['account', 'dispose']) {
    testWidgets('story.entry.background-gate.$change.cancels-entry', (
      tester,
    ) async {
      final gate = Completer<void>();
      final auth = _VerifiedAuthNotifier(onRefresh: () => gate.future);
      final sessions = SessionLifecycle()..beginSession('user-1');
      final unity = _FakeUnityBridge();
      final deviceBridge = UnityDeviceBridge(
        clock: StopwatchUnityDeviceClock(),
      );
      final leases = StoryControlLeaseCoordinator(
        sessionLifecycle: sessions,
        enterStoryControl: () {},
        exitStoryControl: () {},
      );
      var initializations = 0;
      final service = StoryBridgeService(
        unityMessages: unity.messages,
        sendToUnity: (_) async {},
        showUnity: () async {},
        showFlutter: () async {},
        initUnityEngine: () async {
          initializations++;
        },
        storyRepository: _FakeStoryRepository(),
        invalidateStoryProgress: (_, __) {},
        invalidateStoryCheckpoints: (_) {},
        sessionLifecycle: sessions,
        listenToUnityMessages: false,
      );
      addTearDown(() async {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await leases.dispose();
        service.dispose();
        deviceBridge.dispose();
        unity.dispose();
        sessions.dispose();
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            userStorageNotifierProvider.overrideWith(
              () => _RebuildableUserStorageNotifier(_NoopUserStorageService()),
            ),
            sessionLifecycleProvider.overrideWithValue(sessions),
            unityBridgeProvider.overrideWithValue(unity),
            unityDeviceBridgeProvider.overrideWithValue(deviceBridge),
            storyRepositoryProvider.overrideWithValue(_FakeStoryRepository()),
            storyControlLeaseCoordinatorProvider.overrideWithValue(leases),
            storyBridgeServiceProvider.overrideWithValue(service),
            authNotifierProvider.overrideWith(() => auth),
            hasEverConnectedDeviceProvider.overrideWith((_) async => true),
          ],
          child: const MaterialApp(home: StoryScreen()),
        ),
      );
      await tester.pump();
      expect(auth.refreshCalls, 1, reason: change);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      gate.complete();
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      expect(leases.currentLease, isNull, reason: change);
      if (change == 'account') {
        final termination = sessions.beginTermination(
          SessionTerminationReason.accountSwitch,
        );
        sessions.completeTermination(termination);
        sessions.beginSession('other-user');
      } else {
        tester.binding.scheduleForcedFrame();
        await tester.pumpWidget(const SizedBox());
        expect(find.byType(StoryScreen), findsNothing);
      }
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      for (var i = 0; i < 6; i++) {
        await tester.pump();
      }
      expect(leases.currentLease, isNull, reason: change);
      expect(initializations, 0, reason: change);
      expect(tester.takeException(), isNull, reason: change);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('story.entry.device-history-disposal.cancels-before-launch', (
    tester,
  ) async {
    final waiting = Completer<bool>();
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final unity = _FakeUnityBridge();
    final lease = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () {},
      exitStoryControl: () {},
    );
    var calls = 0;
    final service = StoryBridgeService(
      enableLegacyTestTransport: true,
      unityMessages: unity.messages,
      sendToUnity: (_) async {},
      showUnity: () async {
        calls++;
      },
      showFlutter: () async {},
      initUnityEngine: () async {},
      storyRepository: _FakeStoryRepository(),
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
      listenToUnityMessages: false,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storyRepositoryProvider.overrideWithValue(_FakeStoryRepository()),
          userStorageNotifierProvider.overrideWith(
            () => _RebuildableUserStorageNotifier(_NoopUserStorageService()),
          ),
          sessionLifecycleProvider.overrideWithValue(lifecycle),
          unityBridgeProvider.overrideWithValue(unity),
          storyControlLeaseCoordinatorProvider.overrideWithValue(lease),
          storyBridgeServiceProvider.overrideWithValue(service),
          authNotifierProvider.overrideWith(_VerifiedAuthNotifier.new),
          hasEverConnectedDeviceProvider.overrideWith((_) => waiting.future),
        ],
        child: const MaterialApp(home: StoryScreen()),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    await tester.pumpWidget(const SizedBox());
    waiting.completeError(StateError('history unavailable'));
    await tester.pump();
    expect(calls, 0);
    expect(lease.currentLease, isNull);
    expect(tester.takeException(), isNull);
    addTearDown(() async {
      await lease.dispose();
      lifecycle.dispose();
      service.dispose();
      unity.dispose();
    });
  });

  testWidgets('story.entry.retry.rechecks-eligibility', (tester) async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final unity = _FakeUnityBridge();
    final auth = _VerifiedAuthNotifier();
    final lease = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () {},
      exitStoryControl: () {},
    );
    var initializations = 0;
    var launches = 0;
    var deviceChecks = 0;
    final service = StoryBridgeService(
      enableLegacyTestTransport: true,
      unityMessages: unity.messages,
      sendToUnity: (_) async {},
      showUnity: () async {
        launches++;
      },
      showFlutter: () async {},
      initUnityEngine: () async {
        if (++initializations == 1) throw StateError('temporary failure');
      },
      storyRepository: _FakeStoryRepository(),
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
      listenToUnityMessages: false,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storyRepositoryProvider.overrideWithValue(_FakeStoryRepository()),
          userStorageNotifierProvider.overrideWith(
            () => _RebuildableUserStorageNotifier(_NoopUserStorageService()),
          ),
          sessionLifecycleProvider.overrideWithValue(lifecycle),
          unityBridgeProvider.overrideWithValue(unity),
          storyControlLeaseCoordinatorProvider.overrideWithValue(lease),
          storyBridgeServiceProvider.overrideWithValue(service),
          authNotifierProvider.overrideWith(() => auth),
          hasEverConnectedDeviceProvider.overrideWith((_) async {
            deviceChecks++;
            return true;
          }),
        ],
        child: const MaterialApp(home: StoryScreen()),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump();
    }
    expect(find.text('重试'), findsOneWidget);
    expect(lease.currentLease, isNull);
    await tester.tap(find.text('重试'));
    for (var i = 0; i < 8; i++) {
      await tester.pump();
    }
    expect(auth.refreshCalls, 2);
    expect(deviceChecks, 2);
    expect(initializations, 2);
    expect(launches, 1);
    expect(lease.currentLease?.phase, StoryControlPhase.entering);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
    addTearDown(() async {
      await lease.dispose();
      lifecycle.dispose();
      service.dispose();
      unity.dispose();
    });
  });

  testWidgets('story.entry.binding-ready.starts-single-visit', (tester) async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final storage = _RebuildableUserStorageNotifier(_NoopUserStorageService());
    final unity = _FakeUnityBridge();
    final lease = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () {},
      exitStoryControl: () {},
    );
    var shows = 0;
    final service = StoryBridgeService(
      enableLegacyTestTransport: true,
      unityMessages: unity.messages,
      sendToUnity: (_) async {},
      showUnity: () async {
        shows++;
      },
      showFlutter: () async {},
      initUnityEngine: () async {},
      storyRepository: _FakeStoryRepository(),
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
      listenToUnityMessages: false,
    );
    final container = ProviderContainer(
      overrides: [
        storyRepositoryProvider.overrideWithValue(_FakeStoryRepository()),
        userStorageNotifierProvider.overrideWith(() => storage),
        sessionLifecycleProvider.overrideWithValue(lifecycle),
        unityBridgeProvider.overrideWithValue(unity),
        storyControlLeaseCoordinatorProvider.overrideWithValue(lease),
        storyBridgeServiceProvider.overrideWithValue(service),
        authNotifierProvider.overrideWith(_VerifiedAuthNotifier.new),
        hasEverConnectedDeviceProvider.overrideWith((_) async => true),
      ],
    );
    container.read(userStorageNotifierProvider);
    storage.markLoading();
    addTearDown(() async {
      container.dispose();
      await lease.dispose();
      lifecycle.dispose();
      service.dispose();
      unity.dispose();
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: StoryScreen()),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    expect(shows, 0);
    expect(lease.currentLease, isNull);
    storage.markReady();
    for (var i = 0; i < 8; i++) {
      await tester.pump();
    }
    expect(shows, 1);
    expect(lease.currentLease, isNotNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('story.entry.init-rebuild.preserves-single-visit', (
    tester,
  ) async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final storage = _RebuildableUserStorageNotifier(_NoopUserStorageService());
    final unity = _FakeUnityBridge();
    final lease = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () {},
      exitStoryControl: () {},
    );
    final pending = Completer<void>();
    var initCalls = 0;
    var showCalls = 0;
    var pauseCalls = 0;
    var built = 0;
    final container = ProviderContainer(
      overrides: [
        storyRepositoryProvider.overrideWithValue(_FakeStoryRepository()),
        sessionLifecycleProvider.overrideWithValue(lifecycle),
        unityBridgeProvider.overrideWithValue(unity),
        storyControlLeaseCoordinatorProvider.overrideWithValue(lease),
        userStorageNotifierProvider.overrideWith(() => storage),
        authNotifierProvider.overrideWith(_VerifiedAuthNotifier.new),
        hasEverConnectedDeviceProvider.overrideWith((_) async => true),
        storyBridgeServiceProvider.overrideWith((ref) {
          ref.watch(userStorageNotifierProvider);
          built++;
          final service = StoryBridgeService(
            enableLegacyTestTransport: true,
            unityMessages: unity.messages,
            sendToUnity: (_) async {},
            showUnity: () async {
              showCalls++;
            },
            showFlutter: () async {},
            pauseResonancePlayback: () async {
              pauseCalls++;
            },
            initUnityEngine: () {
              initCalls++;
              return pending.future;
            },
            storyRepository: _FakeStoryRepository(),
            invalidateStoryProgress: (_, _) {},
            invalidateStoryCheckpoints: (_) {},
            listenToUnityMessages: false,
          );
          ref.onDispose(service.dispose);
          return service;
        }),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await lease.dispose();
      lifecycle.dispose();
      unity.dispose();
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: StoryScreen()),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    expect(initCalls, 1);
    final firstLease = lease.currentLease!;
    storage.markLoading();
    await tester.pump();
    storage.markReady();
    await tester.pump();
    pending.complete();
    for (var i = 0; i < 8; i++) {
      await tester.pump();
    }
    expect(built, greaterThanOrEqualTo(2));
    expect(initCalls, 1);
    expect(pauseCalls, 1);
    expect(showCalls, 1);
    expect(lease.currentLease?.token, firstLease.token);
    expect(lease.currentLease?.phase, StoryControlPhase.entering);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('story.entry.show-rebuild.retains-original-visit', (
    tester,
  ) async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final storage = _RebuildableUserStorageNotifier(_NoopUserStorageService());
    final unity = _FakeUnityBridge();
    final lease = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () {},
      exitStoryControl: () {},
    );
    final pending = Completer<void>();
    var initCalls = 0;
    var showCalls = 0;
    var pauseCalls = 0;
    var built = 0;
    final container = ProviderContainer(
      overrides: [
        storyRepositoryProvider.overrideWithValue(_FakeStoryRepository()),
        sessionLifecycleProvider.overrideWithValue(lifecycle),
        unityBridgeProvider.overrideWithValue(unity),
        storyControlLeaseCoordinatorProvider.overrideWithValue(lease),
        userStorageNotifierProvider.overrideWith(() => storage),
        authNotifierProvider.overrideWith(_VerifiedAuthNotifier.new),
        hasEverConnectedDeviceProvider.overrideWith((_) async => true),
        storyBridgeServiceProvider.overrideWith((ref) {
          ref.watch(userStorageNotifierProvider);
          built++;
          final service = StoryBridgeService(
            enableLegacyTestTransport: true,
            unityMessages: unity.messages,
            sendToUnity: (_) async {},
            showUnity: () {
              showCalls++;
              return pending.future;
            },
            showFlutter: () async {},
            pauseResonancePlayback: () async {
              pauseCalls++;
            },
            initUnityEngine: () async {
              initCalls++;
            },
            storyRepository: _FakeStoryRepository(),
            invalidateStoryProgress: (_, _) {},
            invalidateStoryCheckpoints: (_) {},
            listenToUnityMessages: false,
          );
          ref.onDispose(service.dispose);
          return service;
        }),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await lease.dispose();
      lifecycle.dispose();
      unity.dispose();
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: StoryScreen()),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    expect(initCalls, 1);
    expect(showCalls, 1);
    final firstLease = lease.currentLease!;
    storage.markLoading();
    await tester.pump();
    storage.markReady();
    await tester.pump();
    pending.complete();
    for (var i = 0; i < 8; i++) {
      await tester.pump();
    }
    expect(built, greaterThanOrEqualTo(2));
    expect(initCalls, 1);
    expect(pauseCalls, 1);
    expect(showCalls, 1);
    expect(lease.currentLease?.token, firstLease.token);
    expect(lease.currentLease?.phase, StoryControlPhase.entering);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('story.entry.gate-rebuild.reads-current-service', (tester) async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final storage = _RebuildableUserStorageNotifier(_NoopUserStorageService());
    final unity = _FakeUnityBridge();
    final lease = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () {},
      exitStoryControl: () {},
    );
    final calls = <int>[];
    final services = <StoryBridgeService>[];
    final auth = _VerifiedAuthNotifier(
      onRefresh: () {
        storage.markLoading();
        storage.markReady();
      },
    );
    final container = ProviderContainer(
      overrides: [
        storyRepositoryProvider.overrideWithValue(_FakeStoryRepository()),
        sessionLifecycleProvider.overrideWithValue(lifecycle),
        unityBridgeProvider.overrideWithValue(unity),
        storyControlLeaseCoordinatorProvider.overrideWithValue(lease),
        userStorageNotifierProvider.overrideWith(() => storage),
        authNotifierProvider.overrideWith(() => auth),
        hasEverConnectedDeviceProvider.overrideWith((_) async => true),
        storyBridgeServiceProvider.overrideWith((ref) {
          ref.watch(userStorageNotifierProvider);
          final index = services.length;
          final service = StoryBridgeService(
            enableLegacyTestTransport: true,
            unityMessages: unity.messages,
            sendToUnity: (_) async {},
            showUnity: () async {
              calls.add(index);
            },
            showFlutter: () async {},
            initUnityEngine: () async {},
            storyRepository: _FakeStoryRepository(),
            invalidateStoryProgress: (_, _) {},
            invalidateStoryCheckpoints: (_) {},
            listenToUnityMessages: false,
          );
          services.add(service);
          ref.onDispose(service.dispose);
          return service;
        }),
      ],
    );
    container.read(storyBridgeServiceProvider);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: StoryScreen()),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump();
    }
    expect(services.length, greaterThanOrEqualTo(2));
    expect(calls, [services.length - 1]);
    expect(lease.currentLease?.phase, StoryControlPhase.entering);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    container.dispose();
    addTearDown(() async {
      await lease.dispose();
      lifecycle.dispose();
      unity.dispose();
    });
  });

  testWidgets('story.entry.gate-account-change.cancels-original-attempt', (
    tester,
  ) async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final unity = _FakeUnityBridge();
    final lease = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () {},
      exitStoryControl: () {},
    );
    var calls = 0;
    var deviceChecks = 0;
    final service = StoryBridgeService(
      enableLegacyTestTransport: true,
      unityMessages: unity.messages,
      sendToUnity: (_) async {},
      showUnity: () async {
        calls++;
      },
      showFlutter: () async {},
      initUnityEngine: () async {},
      storyRepository: _FakeStoryRepository(),
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
      listenToUnityMessages: false,
    );
    final auth = _VerifiedAuthNotifier(
      onRefresh: () {
        lifecycle.beginSession('other');
      },
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storyRepositoryProvider.overrideWithValue(_FakeStoryRepository()),
          userStorageNotifierProvider.overrideWith(
            () => _RebuildableUserStorageNotifier(_NoopUserStorageService()),
          ),
          sessionLifecycleProvider.overrideWithValue(lifecycle),
          unityBridgeProvider.overrideWithValue(unity),
          storyControlLeaseCoordinatorProvider.overrideWithValue(lease),
          storyBridgeServiceProvider.overrideWithValue(service),
          authNotifierProvider.overrideWith(() => auth),
          hasEverConnectedDeviceProvider.overrideWith((_) async {
            deviceChecks++;
            return true;
          }),
        ],
        child: const MaterialApp(home: StoryScreen()),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump();
    }
    expect(calls, 0);
    expect(deviceChecks, 0);
    expect(lease.currentLease, isNull);
    await tester.pumpWidget(const SizedBox());
    addTearDown(() async {
      await lease.dispose();
      lifecycle.dispose();
      service.dispose();
      unity.dispose();
    });
  });

  test('story.entry.disposed-service.reports-cancellation', () async {
    final service = StoryBridgeService(
      enableLegacyTestTransport: true,
      unityMessages: const Stream.empty(),
      sendToUnity: (_) async {},
      showUnity: () async {},
      showFlutter: () async {},
      initUnityEngine: () async {},
      storyRepository: _FakeStoryRepository(),
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
      listenToUnityMessages: false,
    );
    service.dispose();
    expect((await service.showStoryMenu()).status, StoryEntryStatus.cancelled);
    expect(
      (await service.enterScene(characterId: 'a', sceneId: 'b')).status,
      StoryEntryStatus.cancelled,
    );
  });

  test('story.entry.in-flight-invalidation.reports-cancellation', () async {
    final init = Completer<void>();
    var showCalls = 0;
    final service = StoryBridgeService(
      enableLegacyTestTransport: true,
      unityMessages: const Stream.empty(),
      sendToUnity: (_) async {},
      showUnity: () async {
        showCalls++;
      },
      showFlutter: () async {},
      initUnityEngine: () => init.future,
      storyRepository: _FakeStoryRepository(),
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
      listenToUnityMessages: false,
    );
    final result = service.showStoryMenu();
    service.dispose();
    init.complete();
    expect((await result).status, StoryEntryStatus.cancelled);
    expect(showCalls, 0);
  });

  test('story.entry.init-failure.reports-failure', () async {
    final service = StoryBridgeService(
      enableLegacyTestTransport: true,
      unityMessages: const Stream.empty(),
      sendToUnity: (_) async {},
      showUnity: () async {},
      showFlutter: () async {},
      initUnityEngine: () async {
        throw StateError('init failed');
      },
      storyRepository: _FakeStoryRepository(),
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
      listenToUnityMessages: false,
    );
    final result = await service.showStoryMenu();
    expect(result.status, StoryEntryStatus.failed);
    expect(result.error, isA<StateError>());
    service.dispose();
  });

  testWidgets(
    'story.screen.direct-route-runs-remote-verification-and-device-history-gates',
    (tester) async {
      final unityBridge = _FakeUnityBridge();
      final manager = _FakeBleConnectionManager();
      var showStoryMenuCalls = 0;
      var deviceHistoryReads = 0;
      final auth = _VerifiedAuthNotifier();
      final lifecycle = SessionLifecycle()..beginSession('story-user');
      final controlLeaseCoordinator = StoryControlLeaseCoordinator(
        sessionLifecycle: lifecycle,
        enterStoryControl: () async {},
        exitStoryControl: () {},
      );
      final service = StoryBridgeService(
        enableLegacyTestTransport: true,
        unityMessages: unityBridge.messages,
        sendToUnity: (_) async {},
        showUnity: () async => showStoryMenuCalls += 1,
        showFlutter: () async {},
        initUnityEngine: () async {},
        storyRepository: _FakeStoryRepository(),
        invalidateStoryProgress: (_, _) {},
        invalidateStoryCheckpoints: (_) {},
      );
      final router = GoRouter(
        initialLocation: '/story',
        routes: [
          GoRoute(path: '/story', builder: (_, _) => const StoryScreen()),
        ],
      );
      addTearDown(() async {
        router.dispose();
        service.dispose();
        await controlLeaseCoordinator.dispose();
        lifecycle.dispose();
        unityBridge.dispose();
        manager.dispose();
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            storyRepositoryProvider.overrideWithValue(_FakeStoryRepository()),
            userStorageNotifierProvider.overrideWith(
              () => _RebuildableUserStorageNotifier(_NoopUserStorageService()),
            ),
            unityBridgeProvider.overrideWithValue(unityBridge),
            storyBridgeServiceProvider.overrideWithValue(service),
            sessionLifecycleProvider.overrideWithValue(lifecycle),
            storyControlLeaseCoordinatorProvider.overrideWithValue(
              controlLeaseCoordinator,
            ),
            authNotifierProvider.overrideWith(() => auth),
            hasEverConnectedDeviceProvider.overrideWith((_) async {
              deviceHistoryReads += 1;
              return true;
            }),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(auth.refreshCalls, 1);
      expect(deviceHistoryReads, 1);
      expect(showStoryMenuCalls, 1);
    },
  );

  testWidgets('story.control.entry.failure-releases-acquired-lease', (
    tester,
  ) async {
    final unityBridge = _FakeUnityBridge();
    final manager = _FakeBleConnectionManager();
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    var exitCalls = 0;
    var showFlutterCalls = 0;
    final controlLeaseCoordinator = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () async {},
      exitStoryControl: () => exitCalls++,
    );
    final service = StoryBridgeService(
      enableLegacyTestTransport: true,
      unityMessages: unityBridge.messages,
      sendToUnity: (_) async {},
      showUnity: () async => throw StateError('show failed'),
      showFlutter: () async => showFlutterCalls++,
      initUnityEngine: () async {},
      storyRepository: _FakeStoryRepository(),
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
      listenToUnityMessages: false,
    );
    final router = GoRouter(
      initialLocation: '/story',
      routes: [GoRoute(path: '/story', builder: (_, _) => const StoryScreen())],
    );
    addTearDown(() async {
      router.dispose();
      await controlLeaseCoordinator.dispose();
      lifecycle.dispose();
      service.dispose();
      unityBridge.dispose();
      manager.dispose();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storyRepositoryProvider.overrideWithValue(_FakeStoryRepository()),
          userStorageNotifierProvider.overrideWith(
            () => _RebuildableUserStorageNotifier(_NoopUserStorageService()),
          ),
          unityBridgeProvider.overrideWithValue(unityBridge),
          storyBridgeServiceProvider.overrideWithValue(service),
          storyControlLeaseCoordinatorProvider.overrideWithValue(
            controlLeaseCoordinator,
          ),
          sessionLifecycleProvider.overrideWithValue(lifecycle),
          authNotifierProvider.overrideWith(_VerifiedAuthNotifier.new),
          hasEverConnectedDeviceProvider.overrideWith((_) async => true),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(controlLeaseCoordinator.currentLease, isNull);
    expect(exitCalls, 1);
    expect(showFlutterCalls, 0);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('story.control.entry.init-failure-releases-acquired-lease', (
    tester,
  ) async {
    final unityBridge = _FakeUnityBridge();
    final manager = _FakeBleConnectionManager();
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    var exitCalls = 0;
    var showUnityCalls = 0;
    var showFlutterCalls = 0;
    final controlLeaseCoordinator = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () async {},
      exitStoryControl: () => exitCalls++,
    );
    final service = StoryBridgeService(
      enableLegacyTestTransport: true,
      unityMessages: unityBridge.messages,
      sendToUnity: (_) async {},
      showUnity: () async => showUnityCalls++,
      showFlutter: () async => showFlutterCalls++,
      initUnityEngine: () async => throw StateError('init failed'),
      storyRepository: _FakeStoryRepository(),
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
      listenToUnityMessages: false,
    );
    final router = GoRouter(
      initialLocation: '/story',
      routes: [GoRoute(path: '/story', builder: (_, _) => const StoryScreen())],
    );
    addTearDown(() async {
      router.dispose();
      await controlLeaseCoordinator.dispose();
      lifecycle.dispose();
      service.dispose();
      unityBridge.dispose();
      manager.dispose();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storyRepositoryProvider.overrideWithValue(_FakeStoryRepository()),
          userStorageNotifierProvider.overrideWith(
            () => _RebuildableUserStorageNotifier(_NoopUserStorageService()),
          ),
          unityBridgeProvider.overrideWithValue(unityBridge),
          storyBridgeServiceProvider.overrideWithValue(service),
          storyControlLeaseCoordinatorProvider.overrideWithValue(
            controlLeaseCoordinator,
          ),
          sessionLifecycleProvider.overrideWithValue(lifecycle),
          authNotifierProvider.overrideWith(_VerifiedAuthNotifier.new),
          hasEverConnectedDeviceProvider.overrideWith((_) async => true),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(controlLeaseCoordinator.currentLease, isNull);
    expect(exitCalls, 1);
    expect(showUnityCalls, 0);
    expect(showFlutterCalls, 0);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('story.control.exit-paths.release-durable-lease', (tester) async {
    final unityBridge = _FakeUnityBridge();
    final deviceBridge = UnityDeviceBridge(clock: StopwatchUnityDeviceClock());
    final manager = _FakeBleConnectionManager();
    var exitCalls = 0;
    final sentMessages = <UnityMessage>[];
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    late ProviderContainer container;
    final service = StoryBridgeService(
      enableLegacyTestTransport: true,
      unityMessages: unityBridge.messages,
      sendToUnity: (message) async => sentMessages.add(message),
      showUnity: () async {},
      showFlutter: () async {},
      initUnityEngine: () async {},
      storyRepository: _FakeStoryRepository(),
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
      listenToUnityMessages: false,
    );
    final controlLeaseCoordinator = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () async {},
      exitStoryControl: () => exitCalls += 1,
    );
    final coordinator = StoryUnitySyncCoordinator(
      unityBridge: unityBridge,
      storyBridgeService: service,
      storyControlLeaseCoordinator: controlLeaseCoordinator,
      unityDeviceBridge: deviceBridge,
      sessionLifecycle: lifecycle,
      pendingBuffer: StoryUnityPendingMessageBuffer(),
      onVisitExit: (lease) {
        container.read(storyUnityVisitExitProvider.notifier).state = (
          sessionGeneration: lease.sessionGeneration,
          visitToken: lease.token,
        );
      },
    );
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder:
              (_, _) => Builder(
                builder:
                    (context) => Scaffold(
                      body: Center(
                        child: ElevatedButton(
                          onPressed: () => context.push('/story'),
                          child: const Text('open-story'),
                        ),
                      ),
                    ),
              ),
        ),
        GoRoute(path: '/story', builder: (_, _) => const StoryScreen()),
      ],
    );
    addTearDown(() async {
      router.dispose();
      await coordinator.dispose();
      await controlLeaseCoordinator.dispose();
      lifecycle.dispose();
      service.dispose();
      unityBridge.dispose();
      manager.dispose();
      container.dispose();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container:
            container = ProviderContainer(
              overrides: [
                storyRepositoryProvider.overrideWithValue(
                  _FakeStoryRepository(),
                ),
                userStorageNotifierProvider.overrideWith(
                  () => _RebuildableUserStorageNotifier(
                    _NoopUserStorageService(),
                  ),
                ),
                unityBridgeProvider.overrideWithValue(unityBridge),
                unityDeviceBridgeProvider.overrideWithValue(deviceBridge),
                sessionLifecycleProvider.overrideWithValue(lifecycle),
                storyBridgeServiceProvider.overrideWithValue(service),
                storyUnitySyncCoordinatorProvider.overrideWithValue(
                  coordinator,
                ),
                storyControlLeaseCoordinatorProvider.overrideWithValue(
                  controlLeaseCoordinator,
                ),
                authNotifierProvider.overrideWith(_VerifiedAuthNotifier.new),
                hasEverConnectedDeviceProvider.overrideWith((_) async => true),
              ],
            ),
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.tap(find.text('open-story'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(StoryScreen), findsOneWidget);
    expect(
      deviceBridge.visit?.token,
      controlLeaseCoordinator.currentLease?.token,
    );
    expect(deviceBridge.shown, isFalse);
    expect(
      controlLeaseCoordinator.currentLease?.phase,
      StoryControlPhase.entering,
    );
    final firstLease = controlLeaseCoordinator.currentLease!;

    unityBridge.emit(
      const UnityMessage(type: UnityToFlutterMessages.requestExit),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byType(StoryScreen), findsNothing);
    expect(deviceBridge.visit, isNull);
    expect(exitCalls, 1);

    // Late traffic after disposal must not re-open or mutate the exited page.
    unityBridge.emit(
      const UnityMessage(type: UnityToFlutterMessages.requestExit),
    );
    await tester.pump();
    expect(find.byType(StoryScreen), findsNothing);
    // The global bridge ignores the duplicate once story control has already
    // been released; the disposed screen must not pop or send another exit.
    expect(exitCalls, 1);
    expect(sentMessages, isEmpty);

    await tester.tap(find.text('open-story'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(StoryScreen), findsOneWidget);
    final secondLease = controlLeaseCoordinator.currentLease!;
    expect(secondLease.token, isNot(firstLease.token));
    container.read(storyUnityVisitExitProvider.notifier).state = null;
    await tester.pump();
    container.read(storyUnityVisitExitProvider.notifier).state = (
      sessionGeneration: firstLease.sessionGeneration,
      visitToken: firstLease.token,
    );
    await tester.pump();
    expect(find.byType(StoryScreen), findsOneWidget);
    expect(controlLeaseCoordinator.currentLease?.token, secondLease.token);

    router.pop();
    await tester.pump();
    await tester.pump();

    // Android may dispose the Flutter route while Unity is still visible.
    // The cached bridge must release the story session without reading ref
    // after ConsumerState disposal.
    expect(tester.takeException(), isNull);
    expect(exitCalls, 2);
    expect(sentMessages, isEmpty);
  });

  testWidgets(
    'story.control.exit-race.flutter-route-and-unity-request-exit-is-idempotent',
    (tester) async {
      final unityBridge = _FakeUnityBridge();
      final manager = _FakeBleConnectionManager();
      final lifecycle = SessionLifecycle()..beginSession('story-user');
      var exitCalls = 0;
      final sentMessages = <UnityMessage>[];
      late ProviderContainer container;
      final service = StoryBridgeService(
        enableLegacyTestTransport: true,
        unityMessages: unityBridge.messages,
        sendToUnity: (message) async => sentMessages.add(message),
        showUnity: () async {},
        showFlutter: () async {},
        initUnityEngine: () async {},
        storyRepository: _FakeStoryRepository(),
        invalidateStoryProgress: (_, _) {},
        invalidateStoryCheckpoints: (_) {},
        listenToUnityMessages: false,
      );
      final controlLeaseCoordinator = StoryControlLeaseCoordinator(
        sessionLifecycle: lifecycle,
        enterStoryControl: () async {},
        exitStoryControl: () => exitCalls++,
      );
      final coordinator = StoryUnitySyncCoordinator(
        unityBridge: unityBridge,
        storyBridgeService: service,
        storyControlLeaseCoordinator: controlLeaseCoordinator,
        sessionLifecycle: lifecycle,
        pendingBuffer: StoryUnityPendingMessageBuffer(),
        onVisitExit: (lease) {
          container.read(storyUnityVisitExitProvider.notifier).state = (
            sessionGeneration: lease.sessionGeneration,
            visitToken: lease.token,
          );
        },
      );
      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder:
                (_, _) => Builder(
                  builder:
                      (context) => ElevatedButton(
                        onPressed: () => context.push('/story'),
                        child: const Text('open-story'),
                      ),
                ),
          ),
          GoRoute(path: '/story', builder: (_, _) => const StoryScreen()),
        ],
      );
      addTearDown(() async {
        router.dispose();
        await coordinator.dispose();
        await controlLeaseCoordinator.dispose();
        lifecycle.dispose();
        service.dispose();
        unityBridge.dispose();
        manager.dispose();
        container.dispose();
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container:
              container = ProviderContainer(
                overrides: [
                  storyRepositoryProvider.overrideWithValue(
                    _FakeStoryRepository(),
                  ),
                  userStorageNotifierProvider.overrideWith(
                    () => _RebuildableUserStorageNotifier(
                      _NoopUserStorageService(),
                    ),
                  ),
                  unityBridgeProvider.overrideWithValue(unityBridge),
                  sessionLifecycleProvider.overrideWithValue(lifecycle),
                  storyBridgeServiceProvider.overrideWithValue(service),
                  storyUnitySyncCoordinatorProvider.overrideWithValue(
                    coordinator,
                  ),
                  storyControlLeaseCoordinatorProvider.overrideWithValue(
                    controlLeaseCoordinator,
                  ),
                  authNotifierProvider.overrideWith(_VerifiedAuthNotifier.new),
                  hasEverConnectedDeviceProvider.overrideWith(
                    (_) async => true,
                  ),
                ],
              ),
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.tap(find.text('open-story'));
      await tester.pump();
      await tester.pump();

      router.pop();
      unityBridge.emit(
        const UnityMessage(type: UnityToFlutterMessages.requestExit),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(find.byType(StoryScreen), findsNothing);
      expect(controlLeaseCoordinator.currentLease, isNull);
      expect(exitCalls, 1);
      expect(sentMessages, hasLength(lessThanOrEqualTo(1)));
      expect(
        sentMessages.where(
          (message) => message.type == FlutterToUnityMessages.exitScene,
        ),
        hasLength(lessThanOrEqualTo(1)),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('story.control.recreated-service.return.restores-story-control', (
    tester,
  ) async {
    final storageNotifier = _RebuildableUserStorageNotifier(
      _NoopUserStorageService(),
    );
    final unityBridge = UnityBridge();
    final manager = _FakeBleConnectionManager();
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final leaseCoordinator = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () {},
      exitStoryControl: () {},
    );
    final services = <StoryBridgeService>[];
    final surfaceTransitions = <String>[];
    var showUnityCalls = 0;
    late ProviderContainer container;
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder:
              (_, _) => Builder(
                builder:
                    (context) => ElevatedButton(
                      onPressed: () => context.push('/story'),
                      child: const Text('open-story'),
                    ),
              ),
        ),
        GoRoute(path: '/story', builder: (_, _) => const StoryScreen()),
      ],
    );

    StoryBridgeService createRebuildableService(Ref ref) {
      // Production StoryBridgeService depends on user storage. Keeping this
      // test double dependent on the same notifier makes its identity turn
      // over on the storage transition while StoryScreen retains its old
      // read instance, which is the failure topology seen in production.
      ref.watch(userStorageNotifierProvider);
      final serviceIndex = services.length + 1;
      final service = StoryBridgeService(
        enableLegacyTestTransport: true,
        unityMessages: unityBridge.messages,
        sendToUnity: (_) async {},
        showUnity: () async => showUnityCalls++,
        showFlutter: () async {},
        initUnityEngine: () async {},
        storyRepository: _FakeStoryRepository(),
        invalidateStoryProgress: (_, _) {},
        invalidateStoryCheckpoints: (_) {},
        onUnitySurfaceVisibilityChanged:
            (visible) => surfaceTransitions.add('$serviceIndex:$visible'),
        listenToUnityMessages: false,
      );
      services.add(service);
      ref.onDispose(service.dispose);
      return service;
    }

    container = ProviderContainer(
      overrides: [
        storyControlLeaseCoordinatorProvider.overrideWithValue(
          leaseCoordinator,
        ),
        userStorageNotifierProvider.overrideWith(() => storageNotifier),
        unityBridgeProvider.overrideWithValue(unityBridge),
        storyRepositoryProvider.overrideWithValue(_FakeStoryRepository()),
        sessionLifecycleProvider.overrideWithValue(lifecycle),
        storyBridgeServiceProvider.overrideWith(createRebuildableService),
        storyUnitySyncCoordinatorProvider.overrideWith((ref) {
          final coordinator = StoryUnitySyncCoordinator(
            unityBridge: unityBridge,
            storyBridgeService: null,
            bindingRegistry: ref.read(storyDataBindingRegistryProvider),
            storyControlLeaseCoordinator: leaseCoordinator,
            sessionLifecycle: lifecycle,
            pendingBuffer: ref.read(storyUnityPendingMessageBufferProvider),
            hostVisitToken: () => 7,
            requireExitEvidence: true,
            onVisitExit:
                (lease) =>
                    ref.read(storyUnityVisitExitProvider.notifier).state = (
                      sessionGeneration: lease.sessionGeneration,
                      visitToken: lease.token,
                    ),
          );
          ref.onDispose(() => unawaited(coordinator.dispose()));
          return coordinator;
        }),
        authNotifierProvider.overrideWith(_VerifiedAuthNotifier.new),
        hasEverConnectedDeviceProvider.overrideWith((_) async => true),
      ],
    );
    addTearDown(() async {
      router.dispose();
      container.dispose();
      await leaseCoordinator.dispose();
      unityBridge.dispose();
      manager.dispose();
      lifecycle.dispose();
    });

    final firstService = container.read(storyBridgeServiceProvider);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.tap(find.text('open-story'));
    await tester.pump();
    await tester.pump();

    expect(find.byType(StoryScreen), findsOneWidget);
    expect(showUnityCalls, 1);

    storageNotifier.markLoading();
    await tester.pump();
    storageNotifier.markReady();
    await tester.pump();
    await tester.pump();
    final rebuiltService = container.read(storyBridgeServiceProvider);

    expect(identical(rebuiltService, firstService), isFalse);
    expect(services, hasLength(greaterThanOrEqualTo(2)));

    await _emitNativeUnityMessage(
      const UnityMessage(type: UnityToFlutterMessages.requestExit),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(find.byType(StoryScreen), findsNothing);
    expect(
      container.read(storyControlLeaseCoordinatorProvider).currentLease,
      isNull,
    );
    expect(
      surfaceTransitions,
      contains('${services.indexOf(rebuiltService) + 1}:false'),
    );
    expect(tester.takeException(), isNull);
  });
}

Override _isolatedHostOverride() =>
    unityHostVisitLifecycleProvider.overrideWith((ref) {
      final bridge = ref.read(unityDeviceBridgeProvider);
      final communication = ref.read(unityDeviceCommunicationProvider);
      final native = ref.read(unityHostNativeBridgeProvider);
      final host = UnityHostVisitLifecycle(
        bridge: bridge,
        communication: communication,
        handshake: native.beginUnityVisit,
        handshakeAdmitted: native.beginUnityVisitWithAdmission,
        show: native.showUnityVisit,
        cancel: native.cancelUnityVisit,
        finish: native.finishUnityVisit,
        terminalSlot: UnityTerminalSlot(),
      );
      final subscription = ref
          .read(sessionLifecycleProvider)
          .changes
          .listen(
            (snapshot) =>
                bridge.dispatchAsyncEvent(() => host.observeSession(snapshot)),
          );
      ref.onDispose(() {
        unawaited(subscription.cancel());
        host.dispose();
      });
      return host;
    });

Future<void> _emitNativeUnityMessage(UnityMessage message) async {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  await messenger.handlePlatformMessage(
    'com.omao/unity',
    const StandardMethodCodec().encodeMethodCall(
      MethodCall('onUnityIngress', {
        'json': jsonEncode(message.toJson()),
        'evidence': {
          'ingressSequence': 1,
          'hostVisitToken': 7,
          'allowedAtIngress': false,
        },
      }),
    ),
    (_) {},
  );
}

class _FakeUnityBridge extends UnityBridge {
  final _messages = StreamController<UnityMessage>.broadcast();
  final _ingress = StreamController<UnityIngressMessage>.broadcast();

  @override
  Stream<UnityMessage> get messages => _messages.stream;
  @override
  Stream<UnityIngressMessage> get storyIngress => _ingress.stream;

  void emit(UnityMessage message) {
    _messages.add(message);
    _ingress.add(UnityIngressMessage(message: message, dartReceivedAtMs: 0));
  }

  @override
  void dispose() {
    _messages.close();
    _ingress.close();
    super.dispose();
  }
}

class _RebuildableUserStorageNotifier extends UserStorageNotifier {
  _RebuildableUserStorageNotifier(this.storage);

  final UserStorageService storage;

  @override
  AsyncValue<UserStorageService> build() => AsyncData(storage);

  void markLoading() => state = const AsyncLoading();

  void markReady() => state = AsyncData(storage);
}

/// The recreated-service regression only needs UserStorage's AsyncValue
/// identity. Repository/database access is replaced by the test service, so
/// a no-op interface fake keeps the Widget test independent from file I/O.
class _NoopUserStorageService implements UserStorageService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _VerifiedAuthNotifier extends AuthNotifier {
  _VerifiedAuthNotifier({this.onRefresh});
  final FutureOr<void> Function()? onRefresh;
  int refreshCalls = 0;

  @override
  AsyncValue<User?> build() => const AsyncData(
    User(
      id: 'user-1',
      phone: '13800000000',
      isVerified: true,
      verificationStatus: VerificationStatus.verified,
    ),
  );

  @override
  Future<User?> refreshCurrentUser({
    bool preserveVerifiedOnStaleResponse = true,
  }) async {
    refreshCalls += 1;
    await onRefresh?.call();
    return state.valueOrNull;
  }
}

class _FakeBleConnectionManager extends BleConnectionManager {
  @override
  Stream<BleConnectionState> get connectionStateStream => const Stream.empty();

  @override
  bool get isConnected => true;
}

class _FakeStoryRepository implements StoryRepository {
  @override
  Future<void> cancelPendingCheckpointUploads() async {}

  @override
  Future<void> flushPendingCheckpointUploads() async {}

  @override
  Future<List<StoryCheckpoint>> getCheckpoints(String storyId) async => const [];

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

class _GateAuthRepository implements AuthRepository {
  int reads = 0;
  @override
  Future<User?> getCurrentUser() async {
    reads++;
    return const User(
      id: 'story-user',
      phone: '13800000000',
      isVerified: true,
      verificationStatus: VerificationStatus.verified,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
