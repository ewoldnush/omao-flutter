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
import 'package:omao_app/core/platform/unity_bridge.dart';
import 'package:omao_app/core/platform/unity_message.dart';
import 'package:omao_app/core/platform/unity_surface_visibility.dart';
import 'package:omao_app/core/router/app_router.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/platform/native_bridge.dart';
import 'package:omao_app/core/platform/unity_host_protocol.dart';
import 'package:omao_app/core/platform/story_data_dispatch.dart';
import 'package:omao_app/bridges/unity_device/unity_device_bridge.dart';
import 'package:omao_app/bridges/unity_device/unity_device_observation.dart';
import 'package:omao_app/bridges/unity_device/unity_communication_coordinator.dart';
import 'package:omao_app/bridges/unity_device/unity_host_visit_lifecycle.dart';
import 'package:omao_app/core/storage/user_storage_service.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_output_contract.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/domain/models/player_state.dart';
import 'package:omao_app/features/story/application/providers/story_providers.dart';
import 'package:omao_app/features/story/application/services/story_bridge_service.dart';
import 'package:omao_app/features/story/application/services/story_entry_coordinator.dart';
import 'package:omao_app/features/story/application/services/story_control_lease_coordinator.dart';
import 'package:omao_app/features/story/application/services/story_unity_sync_coordinator.dart';
import 'package:omao_app/features/story/domain/models/story_checkpoint.dart';
import 'package:omao_app/features/story/domain/models/story_catalog.dart';
import 'package:omao_app/features/story/domain/models/story_progress.dart';
import 'package:omao_app/features/story/domain/repositories/story_repository.dart';

import '../../../support/test_resources.dart';
import '../../../support/fake_user_storage.dart';

const _unityChannel = MethodChannel('com.omao/unity');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const unityChannel = _unityChannel;

  test('story.runtime-loss.cleanup-error.still-notifies-original-visit', () async {
    final sessions = SessionLifecycle()..beginSession('account');
    final transport = UnityBridge();
    final leases = StoryControlLeaseCoordinator(sessionLifecycle: sessions,
      enterStoryControl: () {}, exitStoryControl: () {},
      onLeaseReleasedWithReason: (_, __) => throw StateError('cleanup failed'));
    final lease = (await leases.acquire())!;
    final exits = <StoryControlLease>[];
    final sync = StoryUnitySyncCoordinator(unityBridge: transport, storyBridgeService: null,
      storyControlLeaseCoordinator: leases, sessionLifecycle: sessions,
      pendingBuffer: StoryUnityPendingMessageBuffer(), onVisitExit: exits.add);
    sync.handleRuntimeLost(UnityDeviceVisit(sessionGeneration: lease.sessionGeneration, token: lease.token));
    await _flush();
    expect(leases.currentLease, isNull);
    expect(exits.map((e) => e.token), [lease.token]);
    await sync.dispose();
    await leases.dispose();
    transport.dispose(); sessions.dispose();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(unityChannel, null);
  });

  test('story.entry.menu-readiness.requires-closed-relay', () async {
    final h = await _EntryHostHarness.create();
    addTearDown(h.dispose);
    final operation = await h.start();
    h.native.handshakes['1:1:1']!.complete(
      const UnityHostHandshake(
        entryOperationId: '1:1:1',
        hostVisitToken: 7,
        canRelay: false,
        hostPresented: false,
        hostStateRevision: 1,
      ),
    );
    await _flush();
    h.native.shows['1:1:1']!.complete();
    expect((await operation.result).status, StoryEntryStatus.launchAccepted);
    final communication = h.container.read(unityDeviceCommunicationProvider);
    final visit = UnityDeviceVisit(
      sessionGeneration: operation.lease.sessionGeneration,
      token: operation.lease.token,
    );
    var completed = false;
    final wait = communication
        .waitForEntryReady(
          visit,
          operation.handle.deadlineMs!,
          operation.handle.cancelled,
        )
        .then((value) {
          completed = true;
          return value;
        });
    communication.handleHostEvent(
      UnityHostEvent.fromMap({
        'type': 'hostState',
        'entryOperationId': '1:1:1',
        'hostVisitToken': 7,
        'hostStateRevision': 2,
        'hostPresented': true,
        'canRelay': false,
      }),
    );
    await _flush();
    expect(completed, isFalse);
    communication.handleHostEvent(
      UnityHostEvent.fromMap({
        'type': 'hostState',
        'entryOperationId': '1:1:1',
        'hostVisitToken': 7,
        'hostStateRevision': 3,
        'hostPresented': true,
        'canRelay': true,
      }),
    );
    await _flush();
    expect(completed, isFalse);
    final envelope = h.envelopes.last;
    communication.handleHostEvent(
      UnityHostEvent.fromMap({
        'type': 'relayCompleted',
        'entryOperationId': '1:1:1',
        'hostVisitToken': 7,
        'availabilityRevision': envelope.availabilityRevision,
        'attemptId': envelope.attemptId,
        'closedSyncGeneration': envelope.closedSyncGeneration,
      }),
    );
    expect(await wait, isTrue);
    expect(h.bridge.shown, isTrue);
    expect(h.leases.currentLease?.phase, StoryControlPhase.active);
    await h.end(operation);
  });

  test('story.runtime-loss.releases-only-matching-production-visit', () async {
    final h = await _EntryHostHarness.create(storyRepository: _FakeStoryRepository());
    addTearDown(h.dispose);
    h.container.read(storyUnitySyncCoordinatorProvider);
    final handle = h.entries.begin(const StoryEntryTarget(characterId: '', sceneId: '', storyId: ''))!;
    expect(h.entries.acceptGate(handle), isTrue);
    final operation = await h.startAccepted(handle,
      admission: const UnityHostAdmissionEvidence(nativeIncarnation: 'test-registry', admissionRevision: 1));
    h.native.handshakes['1:1:1']!.complete(const UnityHostHandshake(entryOperationId: '1:1:1',
      hostVisitToken: 7, canRelay: false, hostPresented: false, hostStateRevision: 1));
    await _flush();
    final communication = h.container.read(unityDeviceCommunicationProvider);
    communication.handleHostEvent(UnityHostEvent.fromMap({'type': 'runtimeLost', 'entryOperationId': '1:1:1',
      'nativeIncarnation': 'old-registry', 'hostVisitToken': 7}));
    expect(h.leases.currentLease?.token, operation.lease.token);
    communication.handleHostEvent(UnityHostEvent.fromMap({'type': 'runtimeLost', 'entryOperationId': '1:1:1',
      'nativeIncarnation': 'test-registry', 'hostVisitToken': 7}));
    await _flush();
    expect(h.leases.currentLease, isNull);
    expect(h.container.read(storyUnityVisitExitProvider),
      (sessionGeneration: operation.lease.sessionGeneration, visitToken: operation.lease.token));
    expect((await operation.result).status, StoryEntryStatus.cancelled);
  });

  test('story.entry.direct.requires-host-ready-and-every-bootstrap-relay', () async {
    final h = await _EntryHostHarness.create(storyRepository: _FakeStoryRepository());
    addTearDown(h.dispose);
    final operation = await h.start(direct: true);
    final scenes = h.container.read(storySceneCoordinatorProvider);
    final task = scenes.accept(visit: (sessionGeneration: operation.lease.sessionGeneration,
      visitToken: operation.lease.token), target: operation.handle.target, requestKey: operation.handle.id,
      isValid: () => h.entries.owns(operation.handle) &&
        h.leases.currentLease?.token == operation.lease.token,
      entryDeadlineMs: operation.handle.deadlineMs!);
    h.native.handshakes['1:1:1']!.complete(const UnityHostHandshake(entryOperationId: '1:1:1',
      hostVisitToken: 7, canRelay: false, hostPresented: false, hostStateRevision: 1));
    await _flush();
    expect(await task.registration, isTrue);
    expect(h.native.sceneMessages, isEmpty);
    h.native.shows['1:1:1']!.complete();
    expect((await operation.result).status, StoryEntryStatus.launchAccepted);
    final communication = h.container.read(unityDeviceCommunicationProvider);
    final visit = UnityDeviceVisit(sessionGeneration: operation.lease.sessionGeneration, token: operation.lease.token);
    final ready = communication.waitForEntryReady(visit, operation.handle.deadlineMs!, operation.handle.cancelled);
    communication.handleHostEvent(UnityHostEvent.fromMap({'type': 'hostState', 'entryOperationId': '1:1:1',
      'hostVisitToken': 7, 'hostStateRevision': 2, 'hostPresented': true, 'canRelay': true}));
    await _flush();
    expect(communication.entryCompleted, isFalse);
    expect(h.native.sceneMessages, isEmpty);
    final envelope = h.envelopes.last;
    communication.handleHostEvent(UnityHostEvent.fromMap({'type': 'relayCompleted', 'entryOperationId': '1:1:1',
      'hostVisitToken': 7, 'availabilityRevision': envelope.availabilityRevision,
      'attemptId': envelope.attemptId, 'closedSyncGeneration': envelope.closedSyncGeneration}));
    expect(await ready, isTrue);
    h.native.blockedSceneMessageType = FlutterToUnityMessages.restoreUnlockProgress;
    h.native.sceneRelayBlock = Completer<void>();
    var completed = false;
    final delivery = scenes.prepareAndRelayWithBinding(task, h.bindings,
      waitUntilRelayReady: () => communication.waitForEntryReady(visit, operation.handle.deadlineMs!, operation.handle.cancelled),
      canRelay: () => communication.isEntryReadyFor(visit)).then((value) { completed = true; return value; });
    await _flush();
    expect(h.native.sceneMessages.map((m) => m.type), [FlutterToUnityMessages.enterScene,
      FlutterToUnityMessages.userProgress, FlutterToUnityMessages.restoreUnlockProgress]);
    expect(completed, isFalse);
    expect(communication.entryCompleted, isFalse);
    h.native.sceneRelayBlock!.complete();
    expect(await delivery, isTrue);
    expect(communication.markEntryCompleted(visit), isTrue);
    expect(communication.entryCompleted, isTrue);
    await h.end(operation);
  });

  test('story.catalog.production.menu-relays-each-progress-pair', () async {
    final h = await _EntryHostHarness.create(storyRepository: _FakeStoryRepository());
    addTearDown(h.dispose);
    final operation = await h.start();
    h.native.handshakes['1:1:1']!.complete(const UnityHostHandshake(entryOperationId: '1:1:1',
      hostVisitToken: 7, canRelay: false, hostPresented: false, hostStateRevision: 1));
    await _flush();
    h.native.shows['1:1:1']!.complete();
    expect((await operation.result).status, StoryEntryStatus.launchAccepted);
    final communication = h.container.read(unityDeviceCommunicationProvider);
    communication.handleHostEvent(UnityHostEvent.fromMap({'type': 'hostState', 'entryOperationId': '1:1:1',
      'hostVisitToken': 7, 'hostStateRevision': 2, 'hostPresented': true, 'canRelay': true}));
    await _flush();
    expect(operation.binding.service.acceptStartedMenu().status, StoryEntryStatus.launchAccepted);
    expect(await operation.binding.service.handleUnityMessage(const UnityMessage(type: UnityToFlutterMessages.configReady)), isTrue);
    expect(h.native.catalogMessages, hasLength(StoryCatalog.entries.length * 2));
    for (var i = 0; i < StoryCatalog.entries.length; i++) {
      expect(h.native.catalogMessages[i * 2].type, FlutterToUnityMessages.userProgress);
      expect(h.native.catalogMessages[i * 2 + 1].type, FlutterToUnityMessages.restoreUnlockProgress);
      expect(h.native.catalogMessages[i * 2].data['storyId'], StoryCatalog.entries[i].storyId);
    }
    await h.end(operation);
  });

  test('story.entry.direct.registration-failure-releases-original-visit', () async {
    final h = await _EntryHostHarness.create(storyRepository: _FakeStoryRepository());
    addTearDown(h.dispose);
    final faults = h.container.read(storySceneFaultCoordinatorProvider);
    h.native.sceneRegistrationAccepted = false;
    final operation = await h.start(direct: true);
    final scenes = h.container.read(storySceneCoordinatorProvider);
    final task = scenes.accept(visit: (sessionGeneration: operation.lease.sessionGeneration,
      visitToken: operation.lease.token), target: operation.handle.target, requestKey: operation.handle.id,
      isValid: () => h.entries.owns(operation.handle) && h.leases.currentLease?.token == operation.lease.token,
      entryDeadlineMs: operation.handle.deadlineMs!);
    h.native.handshakes['1:1:1']!.complete(const UnityHostHandshake(entryOperationId: '1:1:1',
      hostVisitToken: 7, canRelay: false, hostPresented: false, hostStateRevision: 1));
    await _flush();
    expect(await task.registration, isFalse);
    expect(h.leases.currentLease, isNull);
    expect(faults.fault?.initialEntry, isTrue);
    expect(h.native.sceneMessages, isEmpty);
    expect(h.native.cancellations, contains('1:1:1'));
    expect((await operation.result).status, StoryEntryStatus.cancelled);
  });

  test('story.next-entry.production.registers-and-relays-current-scene', () async {
    final save = Completer<void>();
    final repository = _FakeStoryRepository(checkpointSaveBarrier: save);
    final h = await _EntryHostHarness.create(storyRepository: repository);
    addTearDown(h.dispose);
    final operation = await h.start();
    h.native.handshakes['1:1:1']!.complete(const UnityHostHandshake(entryOperationId: '1:1:1',
      hostVisitToken: 7, canRelay: false, hostPresented: false, hostStateRevision: 1));
    await _flush();
    h.native.shows['1:1:1']!.complete();
    expect((await operation.result).status, StoryEntryStatus.launchAccepted);
    final communication = h.container.read(unityDeviceCommunicationProvider);
    final visit = UnityDeviceVisit(sessionGeneration: operation.lease.sessionGeneration, token: operation.lease.token);
    communication.handleHostEvent(UnityHostEvent.fromMap({'type': 'hostState', 'entryOperationId': '1:1:1',
      'hostVisitToken': 7, 'hostStateRevision': 2, 'hostPresented': true, 'canRelay': true}));
    await _flush();
    final envelope = h.envelopes.last;
    communication.handleHostEvent(UnityHostEvent.fromMap({'type': 'relayCompleted', 'entryOperationId': '1:1:1',
      'hostVisitToken': 7, 'availabilityRevision': envelope.availabilityRevision,
      'attemptId': envelope.attemptId, 'closedSyncGeneration': envelope.closedSyncGeneration}));
    h.entries.recordLaunchAccepted(operation.handle);
    expect(h.entries.markCompleted(operation.handle, requiresBootstrap: false), isTrue);
    expect(communication.markEntryCompleted(visit), isTrue);
    expect(operation.binding.service.acceptStartedScene(characterId: 'doctorOrven', sceneId: 'BattleScene',
      storyId: 'ch01_v0_stage_sec01', unityStoryId: 1, permissions: const []).status,
      StoryEntryStatus.launchAccepted);
    final checkpoint = operation.binding.service.handleUnityMessage(const UnityMessage(
      type: UnityToFlutterMessages.checkpointReached, data: {'checkpointId': 'cp1'}));
    await repository.checkpointSaveStarted.future;
    await operation.binding.service.handleUnityMessage(const UnityMessage(type: UnityToFlutterMessages.requestNextStory));
    await _flush();
    expect(h.native.sceneRegistrations, hasLength(1));
    expect(h.native.sceneMessages.map((m) => m.type), [FlutterToUnityMessages.enterScene,
      FlutterToUnityMessages.userProgress, FlutterToUnityMessages.restoreUnlockProgress]);
    expect(h.native.sceneMessages.first.data['storyId'], 'ch01_v0_stage_sec02');
    save.complete();
    expect(await checkpoint, isTrue);
    expect(h.native.catalogMessages.map((m) => m.type), [FlutterToUnityMessages.userProgress,
      FlutterToUnityMessages.restoreUnlockProgress]);
    expect(h.native.catalogMessages.first.data['storyId'], 'ch01_v0_stage_sec01');
    await operation.binding.service.handleUnityMessage(const UnityMessage(type: UnityToFlutterMessages.requestUserProgress));
    expect(h.native.catalogMessages, hasLength(4));
    expect(h.native.catalogMessages[2].data['storyId'], 'ch01_v0_stage_sec02');
    await h.end(operation);
  });

  test('story.next-entry.pending-entry.replaces-scene-with-original-deadline', () async {
    final h = await _EntryHostHarness.create(storyRepository: _FakeStoryRepository());
    addTearDown(h.dispose);
    final operation = await h.start(direct: true);
    final scenes = h.container.read(storySceneCoordinatorProvider);
    final visit = (sessionGeneration: operation.lease.sessionGeneration, visitToken: operation.lease.token);
    final first = scenes.accept(visit: visit, target: operation.handle.target,
      requestKey: operation.handle.id, entryDeadlineMs: operation.handle.deadlineMs!,
      isValid: () => h.entries.owns(operation.handle) && h.leases.currentLease?.token == operation.lease.token);
    await operation.binding.service.handleUnityMessage(const UnityMessage(type: UnityToFlutterMessages.requestNextStory,
      data: {'storyId': 'ch01_v0_stage_sec01'}));
    final second = scenes.current!;
    expect(second, isNot(same(first)));
    expect(second.target.storyId, 'ch01_v0_stage_sec02');
    expect(second.sceneDeadlineMs, operation.handle.deadlineMs);
    expect(second.entryCompleted, isFalse);
    expect(scenes.isCurrent(first), isFalse);
    await operation.binding.service.handleUnityMessage(const UnityMessage(type: UnityToFlutterMessages.requestNextStory));
    final third = scenes.current!;
    expect(third.target.storyId, 'ch02_v0_stage_sec01');
    expect(third.sceneDeadlineMs, operation.handle.deadlineMs);
    expect(scenes.isCurrent(second), isFalse);
    expect(h.native.sceneMessages, isEmpty);
    await h.end(operation);
  });

  test('story.checkpoint-progress.production-switch.rejects-old-continuation', () async {
    final save = Completer<void>();
    final repository = _FakeStoryRepository(checkpointSaveBarrier: save);
    final h = await _EntryHostHarness.create(storyRepository: repository);
    addTearDown(h.dispose);
    final operation = await h.start();
    expect(operation.binding.service.acceptStartedScene(characterId: 'doctorOrven', sceneId: 'BattleScene',
      storyId: 'ch01_v0_stage_sec01', unityStoryId: 1).status, StoryEntryStatus.launchAccepted);
    final checkpoint = operation.binding.service.handleUnityMessage(const UnityMessage(
      type: UnityToFlutterMessages.checkpointReached, data: {'checkpointId': 'cp1'}));
    await repository.checkpointSaveStarted.future;
    await h.end(operation);
    final termination = h.sessions.beginTermination(SessionTerminationReason.accountSwitch);
    h.sessions.completeTermination(termination);
    h.sessions.beginSession('other-user');
    save.complete();
    expect(await checkpoint, isTrue);
    await _flush();
    expect(repository.uploadedCheckpoints, isEmpty);
    expect(h.native.catalogMessages, isEmpty);
  });

  test(
    'story.entry.host-presentation.projects-only-current-revision',
    () async {
      final h = await _EntryHostHarness.create();
      addTearDown(h.dispose);
      final operation = await h.start();
      h.native.handshakes['1:1:1']!.complete(
        const UnityHostHandshake(
          entryOperationId: '1:1:1',
          hostVisitToken: 7,
          canRelay: false,
          hostPresented: false,
          hostStateRevision: 1,
        ),
      );
      await _flush();
      h.native.shows['1:1:1']!.complete();
      expect((await operation.result).status, StoryEntryStatus.launchAccepted);
      expect(h.bridge.shown, isFalse);
      expect(h.leases.currentLease?.phase, StoryControlPhase.entering);
      expect(h.container.read(unitySurfaceVisibleProvider), isFalse);
      final communication = h.container.read(unityDeviceCommunicationProvider);
      void event(int revision, bool presented, {int token = 7}) {
        communication.handleHostEvent(
          UnityHostEvent.fromMap({
            'type': 'hostState',
            'entryOperationId': '1:1:1',
            'hostVisitToken': token,
            'hostStateRevision': revision,
            'hostPresented': presented,
            'canRelay': false,
          }),
        );
      }

      event(2, true, token: 8);
      expect(h.bridge.shown, isFalse);
      event(2, true);
      expect(h.bridge.shown, isTrue);
      expect(h.leases.currentLease?.phase, StoryControlPhase.active);
      expect(h.container.read(unitySurfaceVisibleProvider), isTrue);
      expect(communication.bridgeReady, isFalse);
      event(3, false);
      expect(h.container.read(unitySurfaceVisibleProvider), isFalse);
      event(2, true);
      expect(h.container.read(unitySurfaceVisibleProvider), isFalse);
      expect(communication.hostPresented, isFalse);
      await h.end(operation);
    },
  );

  test('story.entry.host-rebuild.preserves-single-visit', () async {
    final h = await _EntryHostHarness.create();
    addTearDown(h.dispose);
    final operation = await h.start();
    final originalService = operation.binding.service;
    final originalDeadline = operation.handle.deadlineMs;
    expect(h.native.handshakeCalls, ['1:1:1']);
    expect(h.bridge.visit?.token, operation.lease.token);
    expect(h.bridge.startupDeadlineMs, originalDeadline);
    await h.container
        .read(userStorageNotifierProvider.notifier)
        .switchUser('story-user', force: true);
    await h.container.pump();
    expect(operation.binding.isCurrent, isFalse);
    expect(h.bindings.current?.service, isNot(same(originalService)));
    expect(h.native.handshakeCalls, ['1:1:1']);
    expect(h.leases.currentLease?.token, operation.lease.token);
    expect(h.bridge.startupDeadlineMs, originalDeadline);
    h.native.handshakes['1:1:1']!.complete(
      const UnityHostHandshake(
        entryOperationId: '1:1:1',
        hostVisitToken: 7,
        canRelay: false,
      ),
    );
    await _flush();
    expect(h.native.showCalls, ['1:1:1']);
    await h.container
        .read(userStorageNotifierProvider.notifier)
        .switchUser('story-user', force: true);
    await h.container.pump();
    expect(h.native.handshakeCalls, ['1:1:1']);
    expect(h.native.showCalls, ['1:1:1']);
    expect(h.leases.currentLease?.token, operation.lease.token);
    expect(h.bridge.startupDeadlineMs, originalDeadline);
    h.native.shows['1:1:1']!.complete();
    expect((await operation.result).status, StoryEntryStatus.launchAccepted);
    expect(h.bridge.shown, isFalse);
    await h.end(operation);
  });

  test('story.entry.new-attempt.rejects-unreleased-visit', () async {
    final h = await _EntryHostHarness.create();
    addTearDown(h.dispose);
    final old = await h.start();
    final next =
        h.entries.begin(
          const StoryEntryTarget(characterId: '', sceneId: '', storyId: ''),
        )!;
    expect(h.entries.acceptGate(next), isTrue);
    await expectLater(h.startAccepted(next), throwsStateError);
    expect(h.leases.currentLease?.token, old.lease.token);
    expect(h.native.handshakeCalls, ['1:1:1']);
    await h.leases.release(old.lease.token, reason: 'old-cleanup');
    final current = await h.startAccepted(next);
    expect(current.lease.token, isNot(old.lease.token));
    expect(h.native.handshakeCalls, ['1:1:1', '1:2:2']);
    h.native.handshakes['1:2:2']!.complete(
      const UnityHostHandshake(
        entryOperationId: '1:2:2',
        hostVisitToken: 8,
        canRelay: false,
      ),
    );
    await _flush();
    h.native.shows['1:2:2']!.complete();
    expect((await current.result).status, StoryEntryStatus.launchAccepted);
    expect((await old.result).status, StoryEntryStatus.cancelled);
    await h.end(current);
  });

  test('story.entry.late-show.preserves-new-visit', () async {
    final h = await _EntryHostHarness.create();
    addTearDown(h.dispose);
    final old = await h.start();
    h.native.handshakes['1:1:1']!.complete(
      const UnityHostHandshake(
        entryOperationId: '1:1:1',
        hostVisitToken: 7,
        canRelay: false,
      ),
    );
    await _flush();
    expect(h.native.showCalls, ['1:1:1']);
    await h.end(old);
    expect((await old.result).status, StoryEntryStatus.cancelled);
    final current = await h.start();
    expect(current.lease.token, isNot(old.lease.token));
    h.native.handshakes['1:2:2']!.complete(
      const UnityHostHandshake(
        entryOperationId: '1:2:2',
        hostVisitToken: 8,
        canRelay: false,
      ),
    );
    await _flush();
    expect(h.native.showCalls, ['1:1:1', '1:2:2']);
    h.native.shows['1:1:1']!.complete();
    await _flush();
    expect(h.leases.currentLease?.token, current.lease.token);
    expect(h.bridge.visit?.token, current.lease.token);
    expect(h.native.cancellations, isNot(contains('1:2:2')));
    h.native.shows['1:2:2']!.complete();
    expect((await current.result).status, StoryEntryStatus.launchAccepted);
    expect(h.bridge.shown, isFalse);
    await h.end(current);
  });

  test('story.entry.late-show-failure.preserves-new-visit', () async {
    final h = await _EntryHostHarness.create();
    addTearDown(h.dispose);
    final old = await h.start();
    h.native.handshakes['1:1:1']!.complete(
      const UnityHostHandshake(
        entryOperationId: '1:1:1',
        hostVisitToken: 7,
        canRelay: false,
      ),
    );
    await _flush();
    await h.end(old);
    expect((await old.result).status, StoryEntryStatus.cancelled);
    final current = await h.start();
    h.native.handshakes['1:2:2']!.complete(
      const UnityHostHandshake(
        entryOperationId: '1:2:2',
        hostVisitToken: 8,
        canRelay: false,
      ),
    );
    await _flush();
    h.native.shows['1:1:1']!.completeError(StateError('late old failure'));
    await _flush();
    expect(h.leases.currentLease?.token, current.lease.token);
    expect(h.bridge.visit?.token, current.lease.token);
    expect(h.native.cancellations, isNot(contains('1:2:2')));
    h.native.shows['1:2:2']!.complete();
    expect((await current.result).status, StoryEntryStatus.launchAccepted);
    await h.end(current);
  });

  test('story.entry.late-handshake.preserves-new-visit', () async {
    final h = await _EntryHostHarness.create();
    addTearDown(h.dispose);
    final old = await h.start();
    await h.end(old);
    expect((await old.result).status, StoryEntryStatus.cancelled);
    final current = await h.start();
    h.native.handshakes['1:1:1']!.complete(
      const UnityHostHandshake(
        entryOperationId: '1:1:1',
        hostVisitToken: 7,
        canRelay: false,
      ),
    );
    await _flush();
    expect(h.leases.currentLease?.token, current.lease.token);
    expect(h.native.showCalls, isEmpty);
    expect(h.native.cancellations, isNot(contains('1:2:2')));
    h.native.handshakes['1:2:2']!.complete(
      const UnityHostHandshake(
        entryOperationId: '1:2:2',
        hostVisitToken: 8,
        canRelay: false,
      ),
    );
    await _flush();
    expect(h.native.showCalls, ['1:2:2']);
    h.native.shows['1:2:2']!.complete();
    expect((await current.result).status, StoryEntryStatus.launchAccepted);
    await h.end(current);
  });

  test('story.entry.host-budget.covers-storage-handshake-show', () async {
    final h = await _EntryHostHarness.create(openStorage: false);
    addTearDown(h.dispose);
    final handle =
        h.entries.begin(
          const StoryEntryTarget(
            characterId: 'role',
            sceneId: 'scene',
            storyId: 'story',
          ),
        )!;
    expect(h.entries.acceptGate(handle), isTrue);
    expect(handle.deadlineMs, 120000);
    final pending = h.startAccepted(handle);
    await _flush();
    expect(h.leases.currentLease, isNull);
    expect(h.native.handshakeCalls, isEmpty);
    h.clock.now = 8000;
    await h.container
        .read(userStorageNotifierProvider.notifier)
        .switchUser('story-user');
    await h.container.pump();
    final operation = await pending;
    expect(h.bridge.startupDeadlineMs, 120000);
    expect(h.native.handshakeCalls, ['1:1:1']);
    h.clock.now = 45000;
    h.native.handshakes['1:1:1']!.complete(
      const UnityHostHandshake(
        entryOperationId: '1:1:1',
        hostVisitToken: 7,
        canRelay: false,
      ),
    );
    await _flush();
    expect(h.native.showCalls, ['1:1:1']);
    h.native.shows['1:1:1']!.complete();
    expect((await operation.result).status, StoryEntryStatus.launchAccepted);
    expect(h.bridge.startupDeadlineMs, 120000);
    expect(h.bridge.shown, isFalse);
    final current = h.container.read(storyEntryDataBindingProvider)!;
    expect(
      current.service
          .acceptStartedScene(
            characterId: 'role',
            sceneId: 'scene',
            storyId: 'story',
          )
          .status,
      StoryEntryStatus.launchAccepted,
    );
    expect(h.unityCalls, isNot(contains('sendToUnity')));
    await h.end(operation);
  });

  test('story.entry.show-deadline.rejects-late-acceptance', () async {
    for (final delta in [-1, 0, 1]) {
      final h = await _EntryHostHarness.create();
      try {
        final operation = await h.start();
        h.native.handshakes['1:1:1']!.complete(
          const UnityHostHandshake(
            entryOperationId: '1:1:1',
            hostVisitToken: 7,
            canRelay: false,
          ),
        );
        await _flush();
        expect(h.native.showCalls, ['1:1:1']);
        h.clock.now = 120000 + delta;
        h.native.shows['1:1:1']!.complete();
        final result = await operation.result;
        if (delta < 0) {
          expect(
            result.status,
            StoryEntryStatus.launchAccepted,
            reason: 'delta=$delta',
          );
        } else {
          expect(
            result.status,
            isNot(StoryEntryStatus.launchAccepted),
            reason: 'delta=$delta',
          );
        }
        expect(h.bridge.shown, isFalse);
        await h.end(operation);
      } finally {
        await h.dispose();
      }
    }
  });

  test('story.entry.handshake-deadline.rejects-late-reservation', () async {
    for (final delta in [-1, 0, 1]) {
      final h = await _EntryHostHarness.create();
      try {
        final operation = await h.start();
        h.clock.now = 120000 + delta;
        h.native.handshakes['1:1:1']!.complete(
          const UnityHostHandshake(
            entryOperationId: '1:1:1',
            hostVisitToken: 7,
            canRelay: false,
          ),
        );
        await _flush();
        if (delta < 0) {
          expect(h.native.showCalls, ['1:1:1'], reason: 'delta=$delta');
          h.native.shows['1:1:1']!.complete();
          expect(
            (await operation.result).status,
            StoryEntryStatus.launchAccepted,
          );
        } else {
          expect(h.native.showCalls, isEmpty, reason: 'delta=$delta');
          expect(
            (await operation.result).status,
            isNot(StoryEntryStatus.launchAccepted),
          );
        }
        expect(h.bridge.shown, isFalse);
        await h.end(operation);
      } finally {
        await h.dispose();
      }
    }
  });

  test('story.entry.terminal-busy.rejects-before-lease', () async {
    final account = SessionLifecycle()..beginSession('story-user');
    final actions = _StoryRecordingActions();
    final native =
        _StoryNativeHost()
          ..terminalReply = Completer<UnityHostTerminalResult>();
    final bridge = UnityDeviceBridge(
      clock: StopwatchUnityDeviceClock(),
      isActiveSession: account.isActiveGeneration,
    );
    final communication = UnityCommunicationCoordinator(
      bridge: bridge,
      nowMs: () => bridge.clock.elapsedMilliseconds,
      submit:
          (envelope) async => UnityHostSubmissionResult(
            hostVisitToken: envelope.hostVisitToken,
            availabilityRevision: envelope.availabilityRevision,
            attemptId: envelope.attemptId,
            status: UnityHostSubmissionStatus.queued,
          ),
    );
    final container = ProviderContainer(
      overrides: [
        sessionLifecycleProvider.overrideWithValue(account),
        deviceControlActionsProvider.overrideWithValue(actions),
        deviceConnectionRuntimeCatalogProvider.overrideWithValue(
          const _StoryRuntimeCatalog([]),
        ),
        unityDeviceObservationsProvider.overrideWithValue(const []),
        unityDeviceBridgeProvider.overrideWithValue(bridge),
        unityDeviceCommunicationProvider.overrideWithValue(communication),
        unityHostNativeBridgeProvider.overrideWithValue(native),
      ],
    );
    addTearDown(() async {
      if (!native.terminalReply!.isCompleted) {
        native.terminalReply!.complete(
          const UnityHostTerminalResult(
            notification: 'skipped',
            hostState: 'ended',
          ),
        );
      }
      await _flush();
      container.dispose();
      account.dispose();
    });
    final owner = container.read(storyControlLeaseCoordinatorProvider);
    final first = (await owner.acquire())!;
    await owner.release(first.token, reason: 'unity-request-exit');
    expect(bridge.visit, isNull);
    await expectLater(
      owner.acquire(),
      throwsA(isA<StateError>().having(
        (error) => error.message, 'message', 'Story host admission is busy',
      )),
    );
    expect(native.handshakeCalls, ['1:1:1']);
    expect(native.cancellations, ['1:1:1']);
    native.terminalReply!.complete(
      const UnityHostTerminalResult(
        notification: 'skipped',
        hostState: 'ended',
      ),
    );
    await _flush();
    expect(owner.currentLease, isNull);
    final next = await owner.acquire();
    expect(next, isNotNull);
    expect(native.handshakeCalls, ['1:1:1', '1:2:2']);
    await owner.release(next!.token, reason: 'test-exit');
  });

  test('story.host-cutover.lease-owns-exact-native-entry', () async {
    final account = SessionLifecycle()..beginSession('story-user');
    final actions = _StoryRecordingActions();
    final native = _StoryNativeHost();
    final bridge = UnityDeviceBridge(
      clock: StopwatchUnityDeviceClock(),
      isActiveSession: account.isActiveGeneration,
    );
    final communication = UnityCommunicationCoordinator(
      bridge: bridge,
      nowMs: () => bridge.clock.elapsedMilliseconds,
      submit:
          (envelope) async => UnityHostSubmissionResult(
            hostVisitToken: envelope.hostVisitToken,
            availabilityRevision: envelope.availabilityRevision,
            attemptId: envelope.attemptId,
            status: UnityHostSubmissionStatus.queued,
          ),
    );
    final container = ProviderContainer(
      overrides: [
        sessionLifecycleProvider.overrideWithValue(account),
        deviceControlActionsProvider.overrideWithValue(actions),
        deviceConnectionRuntimeCatalogProvider.overrideWithValue(
          const _StoryRuntimeCatalog([]),
        ),
        unityDeviceObservationsProvider.overrideWithValue(const []),
        unityDeviceBridgeProvider.overrideWithValue(bridge),
        unityDeviceCommunicationProvider.overrideWithValue(communication),
        unityHostNativeBridgeProvider.overrideWithValue(native),
      ],
    );
    addTearDown(() {
      container.dispose();
      account.dispose();
    });
    final owner = container.read(storyControlLeaseCoordinatorProvider);
    final lease = await owner.acquire();
    expect(lease, isNotNull);
    expect(native.handshakes.keys, ['1:1:1']);
    expect(actions.acquisitions, isEmpty);
    native.handshakes['1:1:1']!.complete(
      const UnityHostHandshake(
        entryOperationId: '1:1:1',
        hostVisitToken: 7,
        canRelay: false,
      ),
    );
    await container.pump();
    final host = container.read(unityHostVisitLifecycleProvider);
    final visit = UnityDeviceVisit(
      sessionGeneration: lease!.sessionGeneration,
      token: lease.token,
    );
    final showing = host.showVisit(visit);
    await container.pump();
    expect(native.shows.keys, ['1:1:1']);
    expect(await owner.release(lease.token, reason: 'test-exit'), isTrue);
    expect(bridge.visit, isNull);
    expect(native.cancellations, contains('1:1:1'));
    native.shows['1:1:1']!.complete();
    expect(await showing, isFalse);
    expect(bridge.shown, isFalse);
  });

  test('story.host-cutover.native-exit.rejects-reentrant-entry', () async {
    final account = SessionLifecycle()..beginSession('story-user');
    final actions = _StoryRecordingActions();
    final native = _StoryNativeHost();
    final transport = UnityBridge();
    final bridge = UnityDeviceBridge(
      clock: StopwatchUnityDeviceClock(),
      isActiveSession: account.isActiveGeneration,
    );
    final communication = UnityCommunicationCoordinator(
      bridge: bridge,
      nowMs: () => bridge.clock.elapsedMilliseconds,
      submit:
          (envelope) async => UnityHostSubmissionResult(
            hostVisitToken: envelope.hostVisitToken,
            availabilityRevision: envelope.availabilityRevision,
            attemptId: envelope.attemptId,
            status: UnityHostSubmissionStatus.queued,
          ),
    );
    final container = ProviderContainer(
      overrides: [
        sessionLifecycleProvider.overrideWithValue(account),
        deviceControlActionsProvider.overrideWithValue(actions),
        deviceConnectionRuntimeCatalogProvider.overrideWithValue(
          const _StoryRuntimeCatalog([]),
        ),
        unityDeviceObservationsProvider.overrideWithValue(const []),
        unityDeviceBridgeProvider.overrideWithValue(bridge),
        unityDeviceCommunicationProvider.overrideWithValue(communication),
        unityHostNativeBridgeProvider.overrideWithValue(native),
      ],
    );
    final owner = container.read(storyControlLeaseCoordinatorProvider);
    final first = (await owner.acquire())!;
    native.handshakes['1:1:1']!.complete(
      const UnityHostHandshake(
        entryOperationId: '1:1:1',
        hostVisitToken: 7,
        canRelay: false,
      ),
    );
    await container.pump();
    final host = container.read(unityHostVisitLifecycleProvider);
    final showing = host.showVisit(
      UnityDeviceVisit(
        sessionGeneration: first.sessionGeneration,
        token: first.token,
      ),
    );
    await container.pump();
    var exits = 0;
    final reentrantResult = Completer<Object?>();
    final exitBridge = _ReentrantExitBridge(bridge, () {
      if (owner.currentLease?.token != first.token) return;
      unawaited(owner.release(first.token, reason: 'page-exit'));
      unawaited(owner.acquire().then<void>(
        (lease) => reentrantResult.complete(lease),
        onError: (Object error, StackTrace _) => reentrantResult.complete(error),
      ));
    });
    final coordinator = StoryUnitySyncCoordinator(
      unityBridge: transport,
      storyBridgeService: null,
      storyControlLeaseCoordinator: owner,
      unityDeviceBridge: exitBridge,
      sessionLifecycle: account,
      pendingBuffer: StoryUnityPendingMessageBuffer(),
      onRequestExit: () => exits++,
    );
    addTearDown(() async {
      await coordinator.dispose();
      container.dispose();
      transport.dispose();
      account.dispose();
    });
    await _emitUnityMessage(
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger,
      const UnityMessage(type: UnityToFlutterMessages.requestExit),
    );
    await _flush();
    // Reentrant acquisition is rejected while the terminal request owns its slot.
    expect(
      await reentrantResult.future,
      isA<StateError>().having(
        (error) => error.message, 'message', 'Story host admission is busy',
      ),
    );
    expect(owner.currentLease, isNull);
    final current = await owner.acquire();
    expect(current, isNotNull);
    expect(current!.token, isNot(first.token));
    expect(bridge.visit?.token, current.token);
    expect(native.cancellations, contains('1:1:1'));
    expect(native.cancellations, isNot(contains('1:2:2')));
    expect(exits, 1);
    native.shows['1:1:1']!.complete();
    expect(await showing, isFalse);
    expect(bridge.visit?.token, current.token);
    expect(native.cancellations, isNot(contains('1:2:2')));
    await _emitUnityMessage(
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger,
      const UnityMessage(type: UnityToFlutterMessages.requestExit),
    );
    await _flush();
    expect(owner.currentLease, isNull);
    expect(bridge.visit, isNull);
    expect(native.cancellations, contains('1:2:2'));
    expect(exits, 2);
  });

  test('story.entry.legacy-host-methods.reject-unscoped-launch', () async {
    SharedPreferences.setMockInitialValues(const {});
    const nativeChannel = MethodChannel('com.omao/native');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final nativeCalls = <String>[];
    messenger.setMockMethodCallHandler(nativeChannel, (call) async {
      nativeCalls.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(nativeChannel, null));
    final native = _StoryNativeHost();
    final actions = _StoryRecordingActions();
    final bridge = UnityDeviceBridge(clock: StopwatchUnityDeviceClock());
    final communication = UnityCommunicationCoordinator(
      bridge: bridge,
      nowMs: () => bridge.clock.elapsedMilliseconds,
      submit:
          (envelope) async => UnityHostSubmissionResult(
            hostVisitToken: envelope.hostVisitToken,
            availabilityRevision: envelope.availabilityRevision,
            attemptId: envelope.attemptId,
            status: UnityHostSubmissionStatus.queued,
          ),
    );
    final harness = await _StorageTransitionHarness.create(
      native: native,
      additionalOverrides: [
        deviceControlActionsProvider.overrideWithValue(actions),
        deviceConnectionRuntimeCatalogProvider.overrideWithValue(
          const _StoryRuntimeCatalog([]),
        ),
        unityDeviceObservationsProvider.overrideWithValue(const []),
        unityDeviceBridgeProvider.overrideWithValue(bridge),
        unityDeviceCommunicationProvider.overrideWithValue(communication),
      ],
    );
    addTearDown(harness.dispose);
    harness.lifecycle.beginSession('story-user');
    final owner = harness.container.read(storyControlLeaseCoordinatorProvider);
    final lease = await owner.acquire();
    expect(lease, isNotNull);
    native.handshakes['1:1:1']!.complete(
      const UnityHostHandshake(
        entryOperationId: '1:1:1',
        hostVisitToken: 7,
        canRelay: false,
      ),
    );
    await _flush();
    final service = harness.container.read(storyBridgeServiceProvider);
    final showing = await service.showStoryMenu();
    expect(showing.status, StoryEntryStatus.failed);
    expect(native.shows, isEmpty);
    expect(nativeCalls, isNot(contains('initUnityEngine')));
    expect(bridge.shown, isFalse);
    final entering = await service.enterScene(
      characterId: 'role',
      sceneId: 'scene',
      storyId: 'story',
    );
    expect(entering.status, StoryEntryStatus.failed);
    expect(harness.sentTypes, isNot(contains(FlutterToUnityMessages.enterScene)));
    expect(
      harness.sentTypes,
      isNot(contains(FlutterToUnityMessages.bluetoothState)),
    );
    expect(
      harness.sentTypes,
      isNot(contains(FlutterToUnityMessages.bluetoothToggle)),
    );
    await owner.release(lease!.token, reason: 'test-exit');
  });

  test('story.host-cutover.account-switch.cancels-only-old-entry', () async {
    final account = SessionLifecycle()..beginSession('first');
    final actions = _StoryRecordingActions();
    final native = _StoryNativeHost();
    final bridge = UnityDeviceBridge(
      clock: StopwatchUnityDeviceClock(),
      isActiveSession: account.isActiveGeneration,
    );
    final communication = UnityCommunicationCoordinator(
      bridge: bridge,
      nowMs: () => bridge.clock.elapsedMilliseconds,
      submit:
          (envelope) async => UnityHostSubmissionResult(
            hostVisitToken: envelope.hostVisitToken,
            availabilityRevision: envelope.availabilityRevision,
            attemptId: envelope.attemptId,
            status: UnityHostSubmissionStatus.queued,
          ),
    );
    final container = ProviderContainer(
      overrides: [
        sessionLifecycleProvider.overrideWithValue(account),
        deviceControlActionsProvider.overrideWithValue(actions),
        deviceConnectionRuntimeCatalogProvider.overrideWithValue(
          const _StoryRuntimeCatalog([]),
        ),
        unityDeviceObservationsProvider.overrideWithValue(const []),
        unityDeviceBridgeProvider.overrideWithValue(bridge),
        unityDeviceCommunicationProvider.overrideWithValue(communication),
        unityHostNativeBridgeProvider.overrideWithValue(native),
      ],
    );
    addTearDown(() {
      container.dispose();
      account.dispose();
    });
    final owner = container.read(storyControlLeaseCoordinatorProvider);
    final old = await owner.acquire();
    expect(old, isNotNull);
    final termination = account.beginTermination(
      SessionTerminationReason.accountSwitch,
    );
    expect(native.cancellations, contains('1:1:1'));
    await _flush();
    account.completeTermination(termination);
    account.beginSession('second');
    final current = await owner.acquire();
    expect(current, isNotNull);
    final currentEntry = '${current!.sessionGeneration}:${current.token}:2';
    expect(native.handshakes.keys, ['1:1:1', currentEntry]);
    native.handshakes['1:1:1']!.complete(
      const UnityHostHandshake(
        entryOperationId: '1:1:1',
        hostVisitToken: 7,
        canRelay: false,
      ),
    );
    await container.pump();
    expect(bridge.visit?.sessionGeneration, current.sessionGeneration);
    expect(native.cancellations, isNot(contains(currentEntry)));
    native.handshakes[currentEntry]!.complete(
      UnityHostHandshake(
        entryOperationId: currentEntry,
        hostVisitToken: 8,
        canRelay: false,
      ),
    );
    await container.pump();
    expect(communication.entryOperationId, currentEntry);
    await owner.release(current.token, reason: 'test-exit');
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
    final container = ProviderContainer(
      overrides: [
        sessionLifecycleProvider.overrideWithValue(lifecycle),
        unityHostNativeBridgeProvider.overrideWithValue(_StoryNativeHost()),
      ],
    );
    addTearDown(() {
      container.dispose();
      lifecycle.dispose();
    });

    final coordinator = container.read(storyControlLeaseCoordinatorProvider);
    final lease = await coordinator.acquire();
    expect(lease, isNotNull);

    final termination = lifecycle.beginTermination(
      SessionTerminationReason.accountSwitch,
    );
    await _flush();
    lifecycle.completeTermination(termination);

    expect(coordinator.currentLease, isNull);
  });

  test(
    'story.control.account-switch.old-termination-cannot-release-new-session-lease',
    () async {
      final lifecycle = SessionLifecycle()..beginSession('account-a');
      final container = ProviderContainer(
        overrides: [
          sessionLifecycleProvider.overrideWithValue(lifecycle),
          unityHostNativeBridgeProvider.overrideWithValue(_StoryNativeHost()),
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
    },
  );

  test(
    'story.control.request-exit.release-failure-still-cleans-up-and-returns',
    () async {
      final bridge = UnityBridge();
      final lifecycle = SessionLifecycle()..beginSession('story-user');
      final manager = _CountingBleConnectionManager();
      final surfaceVisibility = <bool>[];
      var returnRequests = 0;
      final service = StoryBridgeService(enableLegacyTestTransport: true, 
        unityMessages: bridge.messages,
        sendToUnity: (_) async {},
        showUnity: () async {},
        showFlutter: () async {},
        initUnityEngine: () async {},
        storyRepository: _FakeStoryRepository(),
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
      var exitCalls = 0;
      var returnRequests = 0;
      final service = StoryBridgeService(enableLegacyTestTransport: true, 
        unityMessages: bridge.messages,
        sendToUnity: (_) async {},
        showUnity: () async {},
        showFlutter: () async {},
        initUnityEngine: () async {},
        storyRepository: _FakeStoryRepository(),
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
      harness.lifecycle.beginSession('story-user');
      await harness.startReadyVisit();
      await _emitUnityMessage(
        harness.messenger,
        const UnityMessage(type: UnityToFlutterMessages.configReady),
      );
      harness.storageNotifier.markReady();
      await harness.container.pump();
      await _flush();

      expect(harness.catalogTypes, contains(FlutterToUnityMessages.userProgress));
      expect(
        harness.catalogTypes,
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
      harness.lifecycle.beginSession('story-user');
      await harness.startReadyVisit();
      await _emitUnityMessage(
        harness.messenger,
        const UnityMessage(type: UnityToFlutterMessages.configReady),
      );
      harness.storageNotifier.markReady();
      await harness.container.pump();
      await _flush();

      expect(
        harness.catalogTypes.where(
          (type) => type == FlutterToUnityMessages.userProgress,
        ),
        hasLength(6),
      );
    },
  );

  test('story.sync.binding-rebuild.keeps-single-coordinator-and-story-context', () async {
    final h = await _StorageTransitionHarness.create();
    addTearDown(h.dispose);
    h.lifecycle.beginSession('story-user');
    h.container.read(userStorageNotifierProvider);
    h.storageNotifier.markReady();
    final coordinator = h.container.read(storyUnitySyncCoordinatorProvider);
    await _flush();
    await h.startReadyVisit();
    await _emitUnityMessage(h.messenger, UnityMessage(
      type: UnityToFlutterMessages.storyEntered,
      data: {'storyId': StoryCatalog.entries.first.storyId},
    ));
    await _flush();
    h.native.catalogMessages.clear();
    h.storageNotifier.markLoading();
    await h.container.pump();
    expect(h.container.read(storyUnitySyncCoordinatorProvider), same(coordinator));
    h.storageNotifier.markReady();
    await h.container.pump();
    await _emitUnityMessage(h.messenger,
      const UnityMessage(type: UnityToFlutterMessages.requestUserProgress));
    await _flush();
    expect(h.catalogTypes.where((type) => type == FlutterToUnityMessages.userProgress), hasLength(1));
    expect(h.catalogTypes.where((type) => type == FlutterToUnityMessages.restoreUnlockProgress), hasLength(1));
  });

  test('story.sync.unbound.coalesces-reads-and-discards-writes', () async {
    final h = await _StorageTransitionHarness.create();
    addTearDown(h.dispose);
    h.lifecycle.beginSession('story-user');
    h.container.read(storyUnitySyncCoordinatorProvider);
    await h.startReadyVisit();
    final repository = h.container.read(storyRepositoryProvider) as _FakeStoryRepository;
    for (var i = 0; i < 3; i++) {
      await _emitUnityMessage(h.messenger, const UnityMessage(type: UnityToFlutterMessages.configReady));
    }
    await _emitUnityMessage(h.messenger, const UnityMessage(
      type: UnityToFlutterMessages.sectionComplete,
      data: {'storyId': 'old-story', 'sectionId': 'old-section'},
    ));
    expect(repository.savedProgress, isEmpty);
    h.storageNotifier.markReady();
    await h.container.pump();
    await _flush();
    expect(repository.savedProgress, isEmpty);
    expect(h.catalogTypes.where((type) => type == FlutterToUnityMessages.userProgress), hasLength(6));
  });

  test('story.sync.pending.account-change-does-not-replay-old-demand', () async {
    final h = await _StorageTransitionHarness.create();
    addTearDown(h.dispose);
    h.lifecycle.beginSession('first');
    h.container.read(storyUnitySyncCoordinatorProvider);
    await h.startReadyVisit();
    await _emitUnityMessage(h.messenger, const UnityMessage(type: UnityToFlutterMessages.configReady));
    final termination = h.lifecycle.beginTermination(SessionTerminationReason.accountSwitch);
    h.lifecycle.completeTermination(termination);
    h.lifecycle.beginSession('second');
    h.storageNotifier.markReady();
    await h.container.pump();
    await _flush();
    expect(h.catalogTypes, isEmpty);
  });

  test('story.sync.pending.visit-end-discards-old-demand', () async {
    final h = await _StorageTransitionHarness.create();
    addTearDown(h.dispose);
    h.lifecycle.beginSession('story-user');
    h.container.read(storyUnitySyncCoordinatorProvider);
    final leases = h.container.read(storyControlLeaseCoordinatorProvider);
    final lease = await h.startReadyVisit();
    await _emitUnityMessage(h.messenger, const UnityMessage(type: UnityToFlutterMessages.configReady));
    await leases.release(lease.token, reason: 'test-exit');
    h.storageNotifier.markReady();
    await h.container.pump();
    await _flush();
    expect(h.catalogTypes, isEmpty);
  });

  test('story.sync.unbound.retains-only-latest-progress-target', () async {
    final h = await _StorageTransitionHarness.create();
    addTearDown(h.dispose);
    h.lifecycle.beginSession('story-user');
    h.container.read(storyUnitySyncCoordinatorProvider);
    await h.startReadyVisit();
    final repository = h.container.read(storyRepositoryProvider) as _FakeStoryRepository;
    await _emitUnityMessage(h.messenger, const UnityMessage(
      type: UnityToFlutterMessages.requestUserProgress, data: {'storyId': 'first'}));
    await _emitUnityMessage(h.messenger, const UnityMessage(
      type: UnityToFlutterMessages.requestUserProgress, data: {'storyId': 'second'}));
    h.storageNotifier.markReady();
    await h.container.pump();
    await _flush();
    expect(repository.syncedStoryIds, ['second']);
  });

  test('story.sync.unbound.retains-scene-context-without-replaying-event', () async {
    final h = await _StorageTransitionHarness.create();
    addTearDown(h.dispose);
    h.lifecycle.beginSession('story-user');
    h.container.read(storyUnitySyncCoordinatorProvider);
    await h.startReadyVisit();
    final repository = h.container.read(storyRepositoryProvider) as _FakeStoryRepository;
    final target = StoryCatalog.entries.first.storyId;
    await _emitUnityMessage(h.messenger, UnityMessage(
      type: UnityToFlutterMessages.storyEntered, data: {'storyId': target}));
    h.storageNotifier.markReady();
    await h.container.pump();
    await _flush();
    expect(repository.syncedStoryIds, isEmpty);
    await _emitUnityMessage(h.messenger,
      const UnityMessage(type: UnityToFlutterMessages.requestUserProgress));
    await _flush();
    expect(repository.syncedStoryIds, [target]);
  });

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
      final container = _container(bridge: bridge, manager: manager);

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
      final container = _container(bridge: bridge, manager: manager);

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
      final container = _container(bridge: bridge, manager: manager);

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
    final harness = await _StorageTransitionHarness.create();
    addTearDown(harness.dispose);
    harness.lifecycle.beginSession('story-user');
    harness.container.read(storyUnitySyncCoordinatorProvider);
    harness.storageNotifier.markReady();
    await harness.startReadyVisit();
    await _emitUnityMessage(
      harness.messenger,
      const UnityMessage(type: UnityToFlutterMessages.configReady),
    );
    await _flush();

    expect(
      harness.catalogTypes.where((type) => type == FlutterToUnityMessages.userProgress),
      hasLength(6),
    );
    expect(
      harness.catalogTypes.where(
        (type) => type == FlutterToUnityMessages.restoreUnlockProgress,
      ),
      hasLength(6),
    );
  });

  test(
    'story.bridge.account-session.progress-request.suppresses-when-inactive',
    () async {
      final harness = await _StorageTransitionHarness.create();
      addTearDown(harness.dispose);
      harness.container.read(storyUnitySyncCoordinatorProvider);
      await _emitUnityMessage(
        harness.messenger,
        const UnityMessage(type: UnityToFlutterMessages.requestUserProgress),
      );
      await _flush();

      expect(harness.catalogTypes, isNot(contains(FlutterToUnityMessages.userProgress)));
      expect(
        harness.catalogTypes,
        isNot(contains(FlutterToUnityMessages.restoreUnlockProgress)),
      );
    },
  );

  test(
    'story.bridge.account-session.termination.blocks-inflight-publish',
    () async {
      final barrier = Completer<void>();
      final repository = _FakeStoryRepository(syncBarrier: barrier);
      final harness = await _StorageTransitionHarness.create(repository: repository);
      addTearDown(harness.dispose);
      addTearDown(() { if (!barrier.isCompleted) barrier.complete(); });
      final lifecycle = harness.lifecycle;
      lifecycle.beginSession('story-user');
      harness.container.read(storyUnitySyncCoordinatorProvider);
      harness.storageNotifier.markReady();
      await harness.startReadyVisit();

      await _emitUnityMessage(
        harness.messenger,
        const UnityMessage(type: UnityToFlutterMessages.configReady),
      );
      await _flush();
      expect(repository.syncedStoryIds, isNotEmpty);
      lifecycle.beginTermination(SessionTerminationReason.accountSwitch);
      barrier.complete();
      await _flush();

      expect(harness.catalogTypes, isNot(contains(FlutterToUnityMessages.userProgress)));
      expect(
        harness.catalogTypes,
        isNot(contains(FlutterToUnityMessages.restoreUnlockProgress)),
      );
    },
  );

  test(
    'story.bridge.account-switch.old-session-cannot-publish-into-new-session',
    () async {
      final barrier = Completer<void>();
      final repository = _FakeStoryRepository(syncBarrier: barrier);
      final harness = await _StorageTransitionHarness.create(repository: repository);
      addTearDown(harness.dispose);
      addTearDown(() { if (!barrier.isCompleted) barrier.complete(); });
      final lifecycle = harness.lifecycle;
      lifecycle.beginSession('account-a');
      harness.container.read(storyUnitySyncCoordinatorProvider);
      harness.storageNotifier.markReady();
      await harness.startReadyVisit();
      await _emitUnityMessage(
        harness.messenger,
        const UnityMessage(type: UnityToFlutterMessages.configReady),
      );
      expect(repository.syncedStoryIds, isNotEmpty);
      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      lifecycle.completeTermination(termination);
      lifecycle.beginSession('account-b');
      barrier.complete();
      await _flush();

      expect(
        harness.catalogTypes.where(
          (type) =>
              type == FlutterToUnityMessages.userProgress ||
              type == FlutterToUnityMessages.restoreUnlockProgress,
        ),
        isEmpty,
        reason: 'A continuation must be invalidated',
      );
      await _emitUnityMessage(
        harness.messenger,
        const UnityMessage(type: UnityToFlutterMessages.requestUserProgress),
      );
      await _flush();
      expect(harness.catalogTypes, isNot(contains(FlutterToUnityMessages.userProgress)),
          reason: 'The new account has no bound visit.');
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
      await harness.startReadyVisit();
      await _emitUnityMessage(
        harness.messenger,
        const UnityMessage(type: UnityToFlutterMessages.configReady),
      );

      expect(
        harness.catalogTypes.where(
          (type) => type == FlutterToUnityMessages.userProgress,
        ),
        hasLength(6),
      );
    },
  );

  test(
    'story.control.provider.storage-transition-preserves-active-lease',
    () async {
      final harness = await _StorageTransitionHarness.create();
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
    },
  );

  test(
    'story.control.request-exit.releases-durable-lease-after-service-recreation',
    () async {
      final harness = await _StorageTransitionHarness.create();
      addTearDown(harness.dispose);
      harness.lifecycle.beginSession('story-user');
      final coordinator = harness.container.read(
        storyControlLeaseCoordinatorProvider,
      );
      harness.container.read(storyUnitySyncCoordinatorProvider);
      await harness.startReadyVisit();

      // This rebuild creates a new StoryBridgeService whose private
      // `_storyControlActive` is false. requestExit must still release the
      // durable app-lifetime lease acquired above.
      harness.storageNotifier.markReady();
      await _flush();
      harness.container.read(storyUnitySyncCoordinatorProvider);
      await _flush();
      await _emitUnityIngress(
        harness.messenger,
        const UnityMessage(type: UnityToFlutterMessages.requestExit),
        hostToken: 7,
      );

      expect(coordinator.currentLease, isNull);
    },
  );
}

ProviderContainer _container({
  required UnityBridge bridge,
  required _CountingBleConnectionManager manager,
  StoryRepository? repository,
}) {
  final resources = TestResources();
  // Preserve the disposal order: container → bridge → connection manager.
  resources.own(manager, (manager) => manager.dispose());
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

Future<void> _emitUnityIngress(BinaryMessenger messenger, UnityMessage message, {required int hostToken}) async {
  // ignore: deprecated_member_use
  await messenger.handlePlatformMessage('com.omao/unity',
    const StandardMethodCodec().encodeMethodCall(MethodCall('onUnityIngress', {
      'json': jsonEncode(message.toJson()),
      'evidence': {'ingressSequence': 1, 'hostVisitToken': hostToken, 'gateGeneration': 1,
        'allowedAtIngress': false, 'closedSyncGeneration': 1, 'relayedRevision': null},
    })), (_) {});
  await _flush();
}

Future<void> _flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

final class _ReentrantExitBridge implements StoryUnityDeviceBridge {
  _ReentrantExitBridge(this.delegate, this.onEnd);
  final StoryUnityDeviceBridge delegate;
  final void Function() onEnd;
  @override
  bool beginVisit(UnityDeviceVisit visit, {int? startupDeadlineMs}) =>
      delegate.beginVisit(visit, startupDeadlineMs: startupDeadlineMs);
  @override
  bool confirmShown(UnityDeviceVisit visit) => delegate.confirmShown(visit);
  @override
  bool nextStory(UnityDeviceVisit visit) => delegate.nextStory(visit);
  @override
  bool requestResync(UnityDeviceVisit visit) => delegate.requestResync(visit);
  @override
  bool endVisit(UnityDeviceVisit visit) {
    final result = delegate.endVisit(visit);
    onEnd();
    return result;
  }

  @override
  bool get connected => delegate.connected;
  @override
  bool get playbackEnabled => delegate.playbackEnabled;
}

final class _StoryNativeHost extends NativeBridge {
  final handshakes = <String, Completer<UnityHostHandshake>>{};
  final shows = <String, Completer<void>>{};
  final cancellations = <String>[];
  final handshakeCalls = <String>[];
  final showCalls = <String>[];
  Completer<UnityHostTerminalResult>? terminalReply;
  final sceneRegistrations = <(String, int)>[];
  final sceneMessages = <UnityMessage>[];
  final catalogMessages = <UnityMessage>[];
  bool sceneRegistrationAccepted = true;
  String? blockedSceneMessageType;
  Completer<void>? sceneRelayBlock;

  @override
  Future<UnityHostAdmissionEvidence> queryUnityHostAdmission() async =>
      const UnityHostAdmissionEvidence(nativeIncarnation: 'test-registry', admissionRevision: 1);

  @override
  Future<UnityHostHandshake> beginUnityVisitWithAdmission(
      String entryOperationId, UnityHostAdmissionEvidence evidence) => beginUnityVisit(entryOperationId);

  @override
  Future<bool> advanceStorySceneGeneration(String entryOperationId, int generation) async {
    sceneRegistrations.add((entryOperationId, generation));
    return sceneRegistrationAccepted;
  }

  @override
  Future<StoryDataDispatchResult> relayStorySceneMessage(String entryOperationId, int generation,
      int dispatchSequence, UnityMessage message) async {
    sceneMessages.add(message);
    if (message.type == blockedSceneMessageType) await sceneRelayBlock?.future;
    return StoryDataDispatchResult(entryOperationId: entryOperationId, nativeIncarnation: 'test-registry',
      hostVisitToken: 7, sceneGeneration: generation, dispatchSequence: dispatchSequence,
      dispatchOperationId: '$entryOperationId:$dispatchSequence', messageType: message.type,
      outcome: StoryDataRelayOutcome.relayed);
  }

  @override
  Future<StoryDataDispatchResult> relayStoryCatalogMessage(String entryOperationId,
      int dispatchSequence, UnityMessage message) async {
    catalogMessages.add(message);
    return StoryDataDispatchResult(entryOperationId: entryOperationId, nativeIncarnation: 'test-registry',
      hostVisitToken: 7, sceneGeneration: 0, dispatchSequence: dispatchSequence,
      dispatchOperationId: '$entryOperationId:$dispatchSequence', messageType: message.type,
      scope: StoryDataScope.catalog, outcome: StoryDataRelayOutcome.relayed);
  }

  @override
  Future<UnityHostHandshake> beginUnityVisit(String entryOperationId) {
    handshakeCalls.add(entryOperationId);
    return (handshakes[entryOperationId] = Completer<UnityHostHandshake>())
        .future;
  }

  @override
  Future<void> showUnityVisit(String entryOperationId) {
    showCalls.add(entryOperationId);
    return (shows[entryOperationId] = Completer<void>()).future;
  }

  @override
  Future<void> cancelUnityVisit(String entryOperationId) async {
    cancellations.add(entryOperationId);
  }

  @override
  Future<UnityHostTerminalResult> finishUnityVisit(
    String entryOperationId, {
    required bool notifyUnity,
    String reason = 'unknown',
  }) async {
    cancellations.add(entryOperationId);
    if (terminalReply != null) return terminalReply!.future;
    return const UnityHostTerminalResult(
      notification: 'skipped',
      hostState: 'ended',
    );
  }
}

class _StoryRuntimeCatalog implements DeviceConnectionRuntimeCatalog {
  const _StoryRuntimeCatalog(this.devices);

  @override
  final List<DeviceRuntimeSnapshot> devices;

  @override
  List<DeviceRuntimeSnapshot> get readyOutputDevices => devices;

  @override
  DeviceRuntimeSnapshot? deviceOf(String logicalDeviceId) =>
      devices
          .where((device) => device.logicalDeviceId == logicalDeviceId)
          .firstOrNull;

  @override
  DeviceConnectionAvailability availabilityOf(String logicalDeviceId) {
    final device = deviceOf(logicalDeviceId);
    return device == null
        ? const DeviceConnectionUnavailable(
          reason: DeviceConnectionUnavailableReason.unknown,
          connectionSessionId: null,
        )
        : DeviceConnectionAvailable(device);
  }
}

class _StoryRecordingActions implements DeviceControlActions {
  final acquisitions = <(DeviceSignalControlTarget, DeviceOutputOwner)>[];
  final grants = <DeviceOutputGrant>[];
  final released = <DeviceOutputGrant>[];
  final _states = <String, StreamController<DeviceOutputControlState>>{};
  Completer<DeviceOutputGrantResult>? pendingResult;

  @override
  Stream<DeviceOutputControlState> watchOutputState({
    required String logicalDeviceId,
    required int connectionSessionId,
  }) =>
      _states
          .putIfAbsent(
            '$logicalDeviceId#$connectionSessionId',
            () => StreamController<DeviceOutputControlState>.broadcast(),
          )
          .stream;

  void emitState(DeviceOutputControlState state) =>
      _states[state.target.key]?.add(state);

  @override
  DeviceOutputRequest requestOutput({
    required String logicalDeviceId,
    required int connectionSessionId,
    required DeviceOutputOwner owner,
    required String requestId,
  }) => _TestOutputRequest(
    _acquireOutput(
      target: DeviceSignalControlTarget(
        logicalDeviceId: logicalDeviceId,
        connectionSessionId: connectionSessionId,
      ),
      owner: owner,
    ),
  );

  Future<DeviceOutputGrantResult> _acquireOutput({
    required DeviceSignalControlTarget target,
    required DeviceOutputOwner owner,
  }) async {
    acquisitions.add((target, owner));
    final pending = pendingResult;
    if (pending != null) return pending.future;
    final grant = DeviceOutputGrant.internal(
      id: DeviceOutputGrantId(),
      target: target,
      owner: owner,
      output: _StoryRecordingOutput(),
    );
    grants.add(grant);
    return DeviceOutputGranted(grant);
  }

  void completePending(DeviceOutputGrantResult result) {
    final pending = pendingResult;
    if (pending == null || pending.isCompleted) return;
    pending.complete(result);
    pendingResult = null;
  }

  @override
  Future<void> releaseOutput(DeviceOutputGrant grant) async {
    released.add(grant);
  }
}

final class _TestOutputRequest implements DeviceOutputRequest {
  const _TestOutputRequest(this._result);

  final Future<DeviceOutputGrantResult> _result;

  @override
  Future<DeviceOutputGrantResult> get result => _result;

  @override
  Future<DeviceOutputCancelResult> cancel() =>
      Future<DeviceOutputCancelResult>.value(
        DeviceOutputCancelResult.alreadyCompleted,
      );
}

class _StoryRecordingOutput implements DeviceSignalOutput {
  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async =>
      const DeviceOutputSubmissionResult.accepted();

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async =>
      const DeviceOutputSubmissionResult.accepted();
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
  void markLoading() => state = const AsyncLoading();
}

class _StorageTransitionHarness {
  _StorageTransitionHarness._({
    required this.resources,
    required this.container,
    required this.storageNotifier,
    required this.lifecycle,
    required this.messenger,
    required this.native,
  });

  final TestResources resources;
  final ProviderContainer container;
  final _ControlledUserStorageNotifier storageNotifier;
  final SessionLifecycle lifecycle;
  final BinaryMessenger messenger;
  final _StoryNativeHost native;
  final sentTypes = <String>[];
  List<String> get catalogTypes => native.catalogMessages.map((message) => message.type).toList();

  Future<StoryControlLease> startReadyVisit() async {
    final leases = container.read(storyControlLeaseCoordinatorProvider);
    final lease = (await leases.acquire(reuseExisting: false))!;
    await _flush();
    final entry = native.handshakes.keys.single;
    native.handshakes[entry]!.complete(UnityHostHandshake(entryOperationId: entry,
      hostVisitToken: 7, canRelay: false, hostPresented: false, hostStateRevision: 0));
    await _flush();
    final visit = UnityDeviceVisit(sessionGeneration: lease.sessionGeneration, token: lease.token);
    final showing = container.read(unityHostVisitLifecycleProvider).showVisit(visit);
    await _flush();
    native.shows[entry]!.complete();
    expect(await showing, isTrue);
    container.read(unityDeviceCommunicationProvider).handleHostEvent(UnityHostEvent.fromMap({
      'type': 'hostState', 'entryOperationId': entry, 'hostVisitToken': 7,
      'hostStateRevision': 1, 'hostPresented': true, 'canRelay': true,
    }));
    await _flush();
    return lease;
  }

  static Future<_StorageTransitionHarness> create({
    List<Override> additionalOverrides = const [],
    _StoryNativeHost? native,
    StoryRepository? repository,
  }) async {
    final resources = TestResources();
    final fixture = resources.own(
      await FakeUserStorage.create(),
      (value) => value.dispose(),
    );
    final storage = await fixture.open('story-user');
    final notifier = _ControlledUserStorageNotifier(storage);
    final bridge = resources.own(UnityBridge(), (value) => value.dispose());
    final lifecycle = resources.own(
      SessionLifecycle(),
      (value) => value.dispose(),
    );
    final effectiveNative = native ?? _StoryNativeHost();
    resources.addCleanup(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_unityChannel, null);
    });
    final container = resources.providerContainer(
      overrides: [
        userStorageNotifierProvider.overrideWith(() => notifier),
        unityBridgeProvider.overrideWithValue(bridge),
        storyRepositoryProvider.overrideWithValue(repository ?? _FakeStoryRepository()),
        sessionLifecycleProvider.overrideWithValue(lifecycle),
        unityHostNativeBridgeProvider.overrideWithValue(effectiveNative),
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
      native: effectiveNative,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_unityChannel, (call) async {
          if (call.method == 'submitUnityState') {
            final args = Map<String, dynamic>.from(call.arguments as Map);
            return {'hostVisitToken': args['hostVisitToken'], 'availabilityRevision': args['availabilityRevision'],
              'attemptId': args['attemptId'], 'status': 'queued'};
          }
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
  _FakeStoryRepository({this.syncBarrier, this.checkpointSaveBarrier});

  final Completer<void>? syncBarrier;
  final Completer<void>? checkpointSaveBarrier;
  final checkpointSaveStarted = Completer<void>();
  final savedProgress = <StoryProgress>[];
  final syncedStoryIds = <String>[];
  final uploadedCheckpoints = <String>[];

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
  Future<void> saveCheckpoint(StoryCheckpoint checkpoint) async {
    if (!checkpointSaveStarted.isCompleted) checkpointSaveStarted.complete();
    await checkpointSaveBarrier?.future;
  }

  @override
  Future<void> saveProgress(StoryProgress progress) async { savedProgress.add(progress); }

  @override
  Future<List<StoryCheckpoint>> syncStoryProgressFromServer(
    String storyId,
  ) async {
    syncedStoryIds.add(storyId);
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
  }) async { uploadedCheckpoints.add('$storyId/$checkpointId'); }
}

class _EntryTestPlayer extends PlayerStateNotifier {
  @override
  PlayerState build() => const PlayerState();
}

final class _EntryTestClock implements UnityDeviceClock {
  int now = 0;
  @override
  int get elapsedMilliseconds => now;
}

final class _EntryTestOperation {
  _EntryTestOperation(this.handle, this.binding, this.lease, this.result);
  final StoryEntryHandle handle;
  final StoryDataBinding binding;
  final StoryControlLease lease;
  final Future<StoryEntryResult> result;
}

/// Real app Providers, coordinator, lease and Bridge; platform calls are held
/// at the native boundary so tests can choose their completion order.
final class _EntryHostHarness {
  _EntryHostHarness(
    this.resources,
    this.fixture,
    this.container,
    this.clock,
    this.native,
    this.sessions,
    this.bridge,
    this.nativeCalls,
    this.unityCalls,
    this.envelopes,
  );
  final TestResources resources;
  final FakeUserStorage fixture;
  final ProviderContainer container;
  final _EntryTestClock clock;
  final _StoryNativeHost native;
  final SessionLifecycle sessions;
  final UnityDeviceBridge bridge;
  final List<String> nativeCalls;
  final List<String> unityCalls;
  final List<UnityHostStateEnvelope> envelopes;

  StoryEntryCoordinator get entries =>
      container.read(storyEntryCoordinatorProvider);
  StoryControlLeaseCoordinator get leases =>
      container.read(storyControlLeaseCoordinatorProvider);
  StoryDataBindingRegistry get bindings =>
      container.read(storyDataBindingRegistryProvider);

  static Future<_EntryHostHarness> create({bool openStorage = true, StoryRepository? storyRepository}) async {
    SharedPreferences.setMockInitialValues({});
    final resources = TestResources();
    final fixture = resources.own(
      await FakeUserStorage.create(),
      (f) => f.dispose(),
    );
    final native = _StoryNativeHost();
    final sessions = resources.own(SessionLifecycle(), (s) => s.dispose());
    sessions.beginSession('story-user');
    final clock = _EntryTestClock();
    final bridge = resources.own(
      UnityDeviceBridge(
        clock: clock,
        isActiveSession: sessions.isActiveGeneration,
      ),
      (b) => b.dispose(),
    );
    final transport = resources.own(UnityBridge(), (b) => b.dispose());
    final envelopes = <UnityHostStateEnvelope>[];
    final communication = UnityCommunicationCoordinator(
      bridge: bridge,
      nowMs: () => clock.now,
      submit: (e) async {
        envelopes.add(e);
        return UnityHostSubmissionResult(
          hostVisitToken: e.hostVisitToken,
          availabilityRevision: e.availabilityRevision,
          attemptId: e.attemptId,
          status: UnityHostSubmissionStatus.queued,
        );
      },
    );
    final nativeCalls = <String>[];
    final unityCalls = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('com.omao/native'), (
      call,
    ) async {
      nativeCalls.add(call.method);
      return null;
    });
    messenger.setMockMethodCallHandler(_unityChannel, (call) async {
      unityCalls.add(call.method);
      return null;
    });
    resources.addCleanup(() {
      messenger.setMockMethodCallHandler(
        const MethodChannel('com.omao/native'),
        null,
      );
      messenger.setMockMethodCallHandler(_unityChannel, null);
    });
    final container = resources.providerContainer(
      overrides: [
        fixture.providerOverride,
        if (storyRepository != null) storyRepositoryProvider.overrideWithValue(storyRepository),
        playerStateNotifierProvider.overrideWith(_EntryTestPlayer.new),
        sessionLifecycleProvider.overrideWithValue(sessions),
        unityBridgeProvider.overrideWithValue(transport),
        unityDeviceBridgeProvider.overrideWithValue(bridge),
        unityDeviceCommunicationProvider.overrideWithValue(communication),
        unityHostNativeBridgeProvider.overrideWithValue(native),
        deviceControlActionsProvider.overrideWithValue(
          _StoryRecordingActions(),
        ),
        deviceConnectionRuntimeCatalogProvider.overrideWithValue(
          const _StoryRuntimeCatalog([]),
        ),
        unityDeviceObservationsProvider.overrideWithValue(const []),
      ],
    );
    container.read(storyEntryBindingPublisherProvider);
    if (openStorage) {
      await container
          .read(userStorageNotifierProvider.notifier)
          .switchUser('story-user');
      await container.pump();
    }
    return _EntryHostHarness(
      resources,
      fixture,
      container,
      clock,
      native,
      sessions,
      bridge,
      nativeCalls,
      unityCalls,
      envelopes,
    );
  }

  Future<_EntryTestOperation> start({bool direct = false}) async {
    final handle =
        entries.begin(
          StoryEntryTarget(
            characterId: direct ? 'role' : '',
            sceneId: direct ? 'scene' : '',
            storyId: direct ? 'story' : '',
          ),
        )!;
    if (!entries.acceptGate(handle)) throw StateError('gate rejected');
    return startAccepted(handle);
  }

  Future<_EntryTestOperation> startAccepted(StoryEntryHandle handle, {UnityHostAdmissionEvidence? admission}) async {
    container.read(storyEntryDataBindingProvider);
    final binding = await entries.waitForBinding(handle, bindings);
    if (binding == null) throw StateError('binding unavailable');
    final lease = await leases.acquire(reuseExisting: false, admission: admission);
    if (lease == null) throw StateError('visit unavailable');
    final result = entries.startHost(
      handle,
      binding.service.startupOperations,
      isVisitCurrent:
          () =>
              leases.currentLease?.token == lease.token &&
              leases.currentLease?.sessionGeneration == lease.sessionGeneration,
    );
    await _flush();
    return _EntryTestOperation(handle, binding, lease, result);
  }

  Future<void> end(_EntryTestOperation operation) async {
    entries.cancel(operation.handle);
    await leases.release(operation.lease.token, reason: 'test-exit');
    await _flush();
  }

  Future<void> dispose() async {
    final owner = container.read(storyControlLeaseCoordinatorProvider);
    await owner.releaseCurrent(reason: 'test-cleanup');
    await _flush();
    await resources.dispose();
  }
}
