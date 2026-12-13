import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/compat/device_session_capability_adapter.dart';
import 'package:omao_app/bridges/unity_device/device_cleanup_tracker.dart';
import 'package:omao_app/bridges/unity_device/device_output_executor.dart';
import 'package:omao_app/bridges/unity_device/device_output_sequencer.dart';
import 'package:omao_app/bridges/unity_device/unity_ready_installer.dart';
import 'package:omao_app/bridges/unity_device/device_preparation_coordinator.dart';
import 'package:omao_app/bridges/unity_device/unity_device_bridge.dart';
import 'package:omao_app/bridges/unity_device/unity_communication_coordinator.dart';
import 'package:omao_app/bridges/unity_device/unity_host_visit_lifecycle.dart';
import 'package:omao_app/bridges/unity_device/unity_device_observation.dart';
import 'package:omao_app/bridges/unity_device/unity_device_availability_publisher.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/platform/unity_ingress_message.dart';
import 'package:omao_app/core/platform/unity_host_protocol.dart';
import 'package:omao_app/core/platform/unity_message.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_output_contract.dart';
import 'package:omao_app/features/device/application/control/device_target_provider.dart';

final class _Clock implements UnityDeviceClock {
  @override
  int elapsedMilliseconds = 0;
}

final class _Request implements DeviceOutputRequest {
  final completion = Completer<DeviceOutputGrantResult>();
  @override
  Future<DeviceOutputGrantResult> get result => completion.future;
  @override
  Future<DeviceOutputCancelResult> cancel() async => DeviceOutputCancelResult.cancelled;
}

final class _Actions implements DeviceControlActions {
  final requests = <_Request>[];
  _Request get request => requests.last;
  final releases = <DeviceOutputGrant>[];
  final states = StreamController<DeviceOutputControlState>.broadcast(sync: true);
  @override
  DeviceOutputRequest requestOutput({required String logicalDeviceId,
      required int connectionSessionId, required DeviceOutputOwner owner, required String requestId}) {
    final next = _Request();
    requests.add(next);
    return next;
  }
  @override
  Future<void> releaseOutput(DeviceOutputGrant grant) async { releases.add(grant); }
  @override
  Stream<DeviceOutputControlState> watchOutputState({required String logicalDeviceId,
      required int connectionSessionId}) => states.stream;
}

final class _Output implements DeviceSignalOutput {
  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async =>
      const DeviceOutputSubmissionResult.accepted();
  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async =>
      const DeviceOutputSubmissionResult.accepted();
}

final class _RecordingOutput implements DeviceSignalOutput {
  final frames = <DeviceSignalFrame>[];
  final stops = <Completer<DeviceOutputSubmissionResult>>[];
  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async {
    frames.add(frame);
    return const DeviceOutputSubmissionResult.accepted();
  }
  @override
  Future<DeviceOutputSubmissionResult> submitIdle() {
    final completion = Completer<DeviceOutputSubmissionResult>();
    stops.add(completion);
    return completion.future;
  }
}

final class _PendingSubmitOutput implements DeviceSignalOutput {
  final submission = Completer<DeviceOutputSubmissionResult>();
  int calls = 0;
  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) {
    calls++;
    return submission.future;
  }
  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async => const DeviceOutputSubmissionResult.accepted();
}

void main() {
  test('bridge.next-entry.recovery-keeps-latest-intent-and-stop-barrier', () {
    for (final mode in ['success', 'false', 'failure']) {
    fakeAsync((time) {
      final clock = _Clock();
      final actions = _Actions();
      final bridge = UnityDeviceBridge(clock: clock);
      final tracker = DeviceCleanupTracker(actions: actions, nowMs: () => clock.elapsedMilliseconds,
        onChanged: bridge.observeCleanupChanged, dispatch: bridge.dispatchAsyncEvent);
      bridge.attachCleanupTracker(tracker);
      final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => clock.elapsedMilliseconds, onEvent: (_) {});
      final sent = <UnityHostStateEnvelope>[];
      final communication = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => clock.elapsedMilliseconds, submit: (envelope) async {
          sent.add(envelope);
          return UnityHostSubmissionResult(hostVisitToken: envelope.hostVisitToken,
            availabilityRevision: envelope.availabilityRevision, attemptId: envelope.attemptId,
            status: UnityHostSubmissionStatus.queued);
        });
      final host = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (id) async => UnityHostHandshake(entryOperationId: id, hostVisitToken: 7, canRelay: true, hostPresented: true, hostStateRevision: 0),
        show: (_) async {}, cancel: (_) async {});
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      const target = DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 1);
      final capability = UnityDeviceCapabilitySnapshot(logicalDeviceId: 'a', connectionSessionId: 1,
        capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing});
      bridge.observeDeviceChanges([UnityDeviceObservation(
        logicalDeviceId: 'a', connectionSessionId: 1, capability: capability)]);
      bridge.beginVisit(visit);
      host.begin(visit);
      time.flushMicrotasks();
      host.showVisit(visit);
      time.flushMicrotasks();
      final identity = preparations.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      bridge.trackInitialPreparation(identity, preparations);
      preparations.observeFacts(identity: identity, capability: capability,
        target: const DeviceTargetAvailable(target: target, product: OmaoProductId.omaoMio));
      final output = _RecordingOutput();
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: output);
      actions.request.completion.complete(DeviceOutputGranted(grant));
      time.flushMicrotasks();
      final state = DeviceOutputControlState.granted(grant, revision: 1);
      actions.states.add(state);
      preparations.confirm(identity);
      final executor = DeviceOutputExecutor(grant: grant, capability: capability);
      final sequencer = DeviceOutputSequencer(executor: executor, cleanupTracker: tracker,
        nowMs: () => clock.elapsedMilliseconds, isCurrent: bridge.isBindingCurrent,
        dispatch: bridge.dispatchAsyncEvent, onResult: (_, __) {},
        onIdleRequired: (_) {}, onFailure: (_, __) {});
      expect(bridge.installConfirmedReady(identity: identity, grant: grant, executor: executor,
        state: state, preparations: preparations), isTrue);
      time.flushMicrotasks();
      UnityHostEvent proof(UnityHostStateEnvelope envelope) => UnityHostEvent.fromMap({
        'type': 'relayCompleted', 'entryOperationId': '1:1:1',
        'hostVisitToken': envelope.hostVisitToken, 'availabilityRevision': envelope.availabilityRevision,
        'attemptId': envelope.attemptId, 'closedSyncGeneration': envelope.closedSyncGeneration,
      });
      communication.handleHostEvent(proof(sent.last));
      time.flushMicrotasks();
      expect(bridge.playbackEnabled, isTrue);
      final oldPhase = sent.last;
      communication.handleHostEvent(UnityHostEvent.fromMap({
        'type': 'hostState', 'entryOperationId': '1:1:1', 'hostVisitToken': 7, 'hostPresented': true, 'hostStateRevision': 1, 'canRelay': false,
      }));
      expect(communication.fault, UnityCommunicationFault.relayUnknown);
      expect(output.stops, hasLength(1));
      expect(host.nextStory(visit), isTrue);
      final phase = communication.closedSyncGeneration;
      final deadline = bridge.startupDeadlineMs;
      expect(bridge.entryIntent, isTrue);
      expect(host.nextStory(visit), isTrue);
      expect(communication.closedSyncGeneration, phase);
      expect(bridge.startupDeadlineMs, deadline);
      expect(bridge.entryIntent, isTrue);
      communication.handleHostEvent(proof(oldPhase));
      expect(communication.initialClosed, isFalse);
      expect(bridge.entryIntent, isTrue);
      if (mode == 'false') {
        bridge.receive(UnityIngressMessage(
          message: const UnityMessage(type: UnityToFlutterMessages.bluetoothToggle, data: {'enabled': false}),
          dartReceivedAtMs: clock.elapsedMilliseconds,
          nativeEvidence: UnityNativeIngressEvidence(ingressSequence: 1, hostVisitToken: 7,
            gateGeneration: bridge.gateGeneration, allowedAtIngress: false,
            closedSyncGeneration: phase, relayedRevision: 0),
        ));
        expect(bridge.entryIntent, isFalse);
      }
      communication.handleHostEvent(UnityHostEvent.fromMap({
        'type': 'hostState', 'entryOperationId': '1:1:1', 'hostVisitToken': 7, 'hostPresented': true, 'hostStateRevision': 2, 'canRelay': true,
      }));
      time.flushMicrotasks();
      final closed = sent.last;
      if (mode == 'failure') {
        communication.handleHostEvent(UnityHostEvent.fromMap({
          'type': 'relayFailed', 'entryOperationId': '1:1:1',
          'hostVisitToken': closed.hostVisitToken, 'availabilityRevision': closed.availabilityRevision,
          'attemptId': closed.attemptId, 'closedSyncGeneration': closed.closedSyncGeneration,
        }));
      } else {
        communication.handleHostEvent(proof(closed));
      }
      time.flushMicrotasks();
      expect(communication.fault, mode == 'failure' ? UnityCommunicationFault.relayUnknown : isNull);
      expect(bridge.playbackEnabled, mode == 'success');
      expect(bridge.entryIntent, isFalse);
      if (mode == 'success') {
      bridge.receive(UnityIngressMessage(
        message: const UnityMessage(type: UnityToFlutterMessages.bluetoothSignal, data: {'swing': 20}),
        dartReceivedAtMs: clock.elapsedMilliseconds,
        nativeEvidence: UnityNativeIngressEvidence(ingressSequence: 1, hostVisitToken: 7,
          gateGeneration: bridge.gateGeneration, allowedAtIngress: true,
          closedSyncGeneration: phase, relayedRevision: closed.availabilityRevision),
      ));
      expect(output.frames, isEmpty);
      output.stops.single.complete(const DeviceOutputSubmissionResult.accepted());
      time.flushMicrotasks();
      expect(output.frames.single.levelOf(WaveformChannel.swing), 20);
      }
      host.end(visit);
      expect(host.nextStory(visit), isFalse);
      expect(bridge.playbackEnabled, isFalse);
      bridge.endVisit(visit);
      sequencer.dispose();
      tracker.dispose();
    });
    }
  });

  test('bridge.playback.relay-timeout.blocks-late-proof-and-old-signal', () {
    fakeAsync((time) {
      final clock = _Clock();
      final actions = _Actions();
      final bridge = UnityDeviceBridge(clock: clock);
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => clock.elapsedMilliseconds, onChanged: bridge.observeCleanupChanged,
        dispatch: bridge.dispatchAsyncEvent);
      bridge.attachCleanupTracker(tracker);
      final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => clock.elapsedMilliseconds, onEvent: (_) {});
      final sent = <UnityHostStateEnvelope>[];
      final communication = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => clock.elapsedMilliseconds, submit: (envelope) async {
          sent.add(envelope);
          return UnityHostSubmissionResult(hostVisitToken: envelope.hostVisitToken,
            availabilityRevision: envelope.availabilityRevision, attemptId: envelope.attemptId,
            status: UnityHostSubmissionStatus.queued);
        });
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      const target = DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 1);
      final capability = UnityDeviceCapabilitySnapshot(logicalDeviceId: 'a', connectionSessionId: 1,
        capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing});
      bridge.observeDeviceChanges([UnityDeviceObservation(
        logicalDeviceId: 'a', connectionSessionId: 1, capability: capability)]);
      bridge.beginVisit(visit);
      final operation = bridge.currentOperation!;
      communication.begin(operation);
      bridge.confirmShown(visit);
      communication.bindHandshake(operation, const UnityHostHandshake(
        entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: true, hostPresented: true, hostStateRevision: 0));
      time.flushMicrotasks();
      final identity = preparations.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      bridge.trackInitialPreparation(identity, preparations);
      preparations.observeFacts(identity: identity, capability: capability,
        target: const DeviceTargetAvailable(target: target, product: OmaoProductId.omaoMio));
      final output = _RecordingOutput();
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: output);
      actions.request.completion.complete(DeviceOutputGranted(grant));
      time.flushMicrotasks();
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
      expect(preparations.confirm(identity), isTrue);
      final executor = DeviceOutputExecutor(grant: grant, capability: capability);
      final sequencer = DeviceOutputSequencer(executor: executor, cleanupTracker: tracker,
        nowMs: () => clock.elapsedMilliseconds, isCurrent: bridge.isBindingCurrent,
        dispatch: bridge.dispatchAsyncEvent, onResult: (_, __) {},
        onIdleRequired: (_) {}, onFailure: (_, __) {});
      expect(bridge.installConfirmedReady(identity: identity, grant: grant, executor: executor,
        state: DeviceOutputControlState.granted(grant, revision: 1), preparations: preparations), isTrue);
      communication.deviceReadyChanged();
      time.flushMicrotasks();
      expect(bridge.connected, isTrue);
      expect(bridge.playbackEnabled, isFalse);
      expect(communication.relayDeadlineMs, 2000);
      communication.receive(UnityIngressMessage(
        message: const UnityMessage(type: UnityToFlutterMessages.bluetoothSignal, data: {'swing': 20}),
        dartReceivedAtMs: 0));
      expect(output.frames, isEmpty);
      clock.elapsedMilliseconds = 2000;
      time.elapse(const Duration(seconds: 2));
      expect(communication.fault, UnityCommunicationFault.relayUnknown);
      final last = sent.last;
      communication.handleHostEvent(UnityHostEvent.fromMap({
        'type': 'relayCompleted', 'entryOperationId': '1:1:1',
        'hostVisitToken': last.hostVisitToken, 'availabilityRevision': last.availabilityRevision,
        'attemptId': last.attemptId, 'closedSyncGeneration': last.closedSyncGeneration,
      }));
      expect(bridge.playbackEnabled, isFalse);
      expect(bridge.entryIntent, isFalse);
      expect(output.frames, isEmpty);
      communication.end();
      sequencer.dispose();
      tracker.dispose();
    });
  });

  test('bridge.projection.ready.requires-confirmed-resource', () {
    fakeAsync((async) {
      final actions = _Actions();
      final bridge = UnityDeviceBridge(clock: _Clock());
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => async.elapsed.inMilliseconds, onChanged: bridge.observeCleanupChanged);
      bridge.attachCleanupTracker(tracker);
      final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => async.elapsed.inMilliseconds, onEvent: (_) {});
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      const target = DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 1);
      final capability = UnityDeviceCapabilitySnapshot(logicalDeviceId: 'a', connectionSessionId: 1,
        capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing});
      bridge.observeDeviceChanges([UnityDeviceObservation(
        logicalDeviceId: 'a', connectionSessionId: 1, capability: capability,
      )]);
      bridge.beginVisit(visit);
      expect(bridge.entryIntent, isTrue);
      expect(bridge.connected, isFalse);
      expect(bridge.playbackEnabled, isFalse);
      final identity = preparations.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      preparations.observeFacts(identity: identity, capability: capability,
        target: const DeviceTargetAvailable(target: target, product: OmaoProductId.omaoMio));
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.request.completion.complete(DeviceOutputGranted(grant));
      async.flushMicrotasks();
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
      final executor = DeviceOutputExecutor(grant: grant, capability: capability);
      final state = DeviceOutputControlState.granted(grant, revision: 1);
      expect(bridge.installConfirmedReady(identity: identity, grant: grant, executor: executor,
        state: state, preparations: preparations), isFalse);
      expect(preparations.confirm(identity), isTrue);
      expect(bridge.installConfirmedReady(identity: identity, grant: grant, executor: executor,
        state: state, preparations: preparations), isFalse);
      final sequencer = DeviceOutputSequencer(executor: executor, cleanupTracker: tracker,
        nowMs: () => async.elapsed.inMilliseconds, isCurrent: (_) => true,
        onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {});
      expect(bridge.installConfirmedReady(identity: identity, grant: grant, executor: executor,
        state: state, preparations: preparations), isTrue);
      expect(bridge.connected, isTrue);
      expect(bridge.playbackEnabled, isFalse);
      expect(bridge.activeOutputs, isEmpty);
      expect(bridge.readyOutputs.single.grant, same(grant));
      expect(() => bridge.readyOutputs.clear(), throwsUnsupportedError);
      final changed = UnityDeviceCapabilitySnapshot(logicalDeviceId: 'a', connectionSessionId: 1,
        capabilityVersion: 2, supportedChannels: const {WaveformChannel.swing});
      bridge.observeDeviceChanges([UnityDeviceObservation(
        logicalDeviceId: 'a', connectionSessionId: 1, capability: changed,
      )]);
      expect(bridge.connected, isFalse);
      expect(bridge.readyOutputs, isEmpty);
      expect(executor.isUsable, isFalse);
      expect(actions.releases, [grant]);
      sequencer.dispose();
      tracker.dispose();
    });
  });

  test('bridge.projection.entry-without-device.has-no-intent', () {
    final bridge = UnityDeviceBridge(clock: _Clock());
    const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
    expect(bridge.beginVisit(visit), isTrue);
    expect(bridge.entryIntent, isFalse);
    expect(bridge.connected, isFalse);
    expect(bridge.playbackEnabled, isFalse);
    expect(bridge.endVisit(visit), isTrue);
  });

  test('bridge.projection.local-loss.preserves-other-ready', () {
    fakeAsync((async) {
      final actions = _Actions();
      final bridge = UnityDeviceBridge(clock: _Clock());
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => async.elapsed.inMilliseconds, onChanged: bridge.observeCleanupChanged);
      bridge.attachCleanupTracker(tracker);
      final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => async.elapsed.inMilliseconds, onEvent: (_) {});
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      UnityDeviceCapabilitySnapshot capability(String id) => UnityDeviceCapabilitySnapshot(
        logicalDeviceId: id, connectionSessionId: 1, capabilityVersion: 1,
        supportedChannels: const {WaveformChannel.swing},
      );
      UnityDeviceObservation observation(String id) => UnityDeviceObservation(
        logicalDeviceId: id, connectionSessionId: 1, capability: capability(id),
      );
      bridge.observeDeviceChanges([observation('a'), observation('b')]);
      bridge.beginVisit(visit);
      final sequencers = <DeviceOutputSequencer>[];
      final grants = <DeviceOutputGrant>[];
      for (final id in ['a', 'b']) {
        final target = DeviceSignalControlTarget(logicalDeviceId: id, connectionSessionId: 1);
        final identity = preparations.register(visit: visit, logicalDeviceId: id, connectionSessionId: 1);
        preparations.observeFacts(identity: identity, capability: capability(id),
          target: DeviceTargetAvailable(target: target, product: OmaoProductId.omaoMio));
        final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
          owner: DeviceOutputOwner.story, output: _Output());
        grants.add(grant);
        actions.request.completion.complete(DeviceOutputGranted(grant));
        async.flushMicrotasks();
        actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
        expect(preparations.confirm(identity), isTrue);
        final executor = DeviceOutputExecutor(grant: grant, capability: capability(id));
        sequencers.add(DeviceOutputSequencer(executor: executor, cleanupTracker: tracker,
          nowMs: () => async.elapsed.inMilliseconds, isCurrent: (_) => true,
          onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {}));
        expect(bridge.installConfirmedReady(identity: identity, grant: grant, executor: executor,
          state: DeviceOutputControlState.granted(grant, revision: 1), preparations: preparations), isTrue);
      }
      expect(bridge.readyOutputs, hasLength(2));
      bridge.observeDeviceChanges([observation('b')]);
      expect(bridge.connected, isTrue);
      expect(bridge.readyOutputs.single.grant, same(grants.last));
      expect(actions.releases, [grants.first]);
      bridge.observeDeviceChanges([]);
      expect(bridge.connected, isFalse);
      expect(bridge.playbackEnabled, isFalse);
      expect(actions.releases, grants);
      for (final sequencer in sequencers) { sequencer.dispose(); }
      tracker.dispose();
    });
  });

  test('bridge.playback.last-active-loss.keeps-inactive-ready-closed', () {
    fakeAsync((async) {
      final actions = _Actions();
      final bridge = UnityDeviceBridge(clock: _Clock());
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => async.elapsed.inMilliseconds, onChanged: bridge.observeCleanupChanged);
      bridge.attachCleanupTracker(tracker);
      final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => async.elapsed.inMilliseconds, onEvent: (_) {});
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      UnityDeviceCapabilitySnapshot facts(String id) => UnityDeviceCapabilitySnapshot(
        logicalDeviceId: id, connectionSessionId: 1, capabilityVersion: 1,
        supportedChannels: const {WaveformChannel.swing});
      bridge.observeDeviceChanges([for (final id in ['a', 'b']) UnityDeviceObservation(
        logicalDeviceId: id, connectionSessionId: 1, capability: facts(id))]);
      bridge.beginVisit(visit);
      bridge.confirmShown(visit);
      bridge.bindHostVisit(visit: visit, hostVisitToken: 7);
      bridge.updateIngressGate(visit: visit, canAcceptStart: true,
        closedSyncGeneration: 1, minimumRelayRevision: 1);
      final sequencers = <DeviceOutputSequencer>[];
      void ready(String id) {
        final target = DeviceSignalControlTarget(logicalDeviceId: id, connectionSessionId: 1);
        final identity = preparations.register(visit: visit, logicalDeviceId: id, connectionSessionId: 1);
        preparations.observeFacts(identity: identity, capability: facts(id),
          target: DeviceTargetAvailable(target: target, product: OmaoProductId.omaoMio));
        final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
          owner: DeviceOutputOwner.story, output: _Output());
        actions.request.completion.complete(DeviceOutputGranted(grant));
        async.flushMicrotasks();
        actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
        expect(preparations.confirm(identity), isTrue);
        final executor = DeviceOutputExecutor(grant: grant, capability: facts(id));
        sequencers.add(DeviceOutputSequencer(executor: executor, cleanupTracker: tracker,
          nowMs: () => async.elapsed.inMilliseconds, isCurrent: bridge.isBindingCurrent,
          onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {}));
        expect(bridge.installConfirmedReady(identity: identity, grant: grant, executor: executor,
          state: DeviceOutputControlState.granted(grant, revision: 1), preparations: preparations), isTrue);
      }
      ready('a');
      expect(bridge.consumeEntryIntent(operation: bridge.currentOperation!, hostVisitToken: 7,
        closedSyncGeneration: 1, relayedRevision: 1), isTrue);
      ready('b');
      expect(bridge.activeOutputs, hasLength(1));
      final staleGeneration = bridge.gateGeneration;
      final a = bridge.readyOutputs.firstWhere((output) => output.identity.logicalDeviceId == 'a');
      expect(bridge.invalidateReady(a.identity, a.grant), isTrue);
      expect(bridge.connected, isTrue);
      expect(bridge.playbackEnabled, isFalse);
      expect(bridge.activeOutputs, isEmpty);
      expect(bridge.gateGeneration, greaterThan(staleGeneration));
      expect(bridge.availabilityPublisher.latest!.reason, UnityAvailabilityReason.forcedClose);
      expect(bridge.availabilityPublisher.latest!.connected, isTrue);
      expect(bridge.availabilityPublisher.latest!.enabled, isFalse);
      expect(bridge.availabilityPublisher.latest!.publishRequested, isTrue);
      UnityIngressMessage ingress(String type, Map<String, dynamic> data, int generation) => UnityIngressMessage(
        message: UnityMessage(type: type, data: data), dartReceivedAtMs: async.elapsed.inMilliseconds,
        nativeEvidence: UnityNativeIngressEvidence(ingressSequence: 1, hostVisitToken: 7,
          gateGeneration: generation, allowedAtIngress: true, closedSyncGeneration: 1, relayedRevision: 1));
      bridge.receive(ingress(UnityToFlutterMessages.bluetoothToggle, {'enabled': true}, staleGeneration));
      expect(bridge.playbackEnabled, isFalse);
      bridge.receive(ingress(UnityToFlutterMessages.bluetoothSignal, {'swing': 10}, bridge.gateGeneration));
      expect(bridge.playbackEnabled, isFalse);
      bridge.receive(ingress(UnityToFlutterMessages.bluetoothToggle, {'enabled': true}, bridge.gateGeneration));
      expect(bridge.playbackEnabled, isTrue);
      expect(bridge.activeOutputs.single.grant.target.logicalDeviceId, 'b');
      for (final sequencer in sequencers) { sequencer.dispose(); }
      tracker.dispose();
    });
  });

  test('bridge.playback.normal-stop.recovers-original-scope', () {
    fakeAsync((async) {
      final actions = _Actions();
      final bridge = UnityDeviceBridge(clock: _Clock());
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => async.elapsed.inMilliseconds, onChanged: bridge.observeCleanupChanged);
      bridge.attachCleanupTracker(tracker);
      final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => async.elapsed.inMilliseconds, onEvent: (_) {});
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      UnityDeviceCapabilitySnapshot facts(String id) => UnityDeviceCapabilitySnapshot(
        logicalDeviceId: id, connectionSessionId: 1, capabilityVersion: 1,
        supportedChannels: const {WaveformChannel.swing},
      );
      bridge.observeDeviceChanges([
        for (final id in ['a', 'b']) UnityDeviceObservation(
          logicalDeviceId: id, connectionSessionId: 1, capability: facts(id),
        ),
      ]);
      bridge.beginVisit(visit);
      expect(bridge.bindHostVisit(visit: visit, hostVisitToken: 7), isTrue);
      expect(bridge.updateIngressGate(visit: visit, canAcceptStart: true,
        closedSyncGeneration: 1, minimumRelayRevision: 1), isTrue);
      final sequencers = <DeviceOutputSequencer>[];
      final outputs = <String, _RecordingOutput>{};
      void ready(String id) {
        final target = DeviceSignalControlTarget(logicalDeviceId: id, connectionSessionId: 1);
        final identity = preparations.register(visit: visit, logicalDeviceId: id, connectionSessionId: 1);
        preparations.observeFacts(identity: identity, capability: facts(id),
          target: DeviceTargetAvailable(target: target, product: OmaoProductId.omaoMio));
        final output = _RecordingOutput();
        outputs[id] = output;
        final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
          owner: DeviceOutputOwner.story, output: output);
        actions.request.completion.complete(DeviceOutputGranted(grant));
        async.flushMicrotasks();
        actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
        expect(preparations.confirm(identity), isTrue);
        final executor = DeviceOutputExecutor(grant: grant, capability: facts(id));
        sequencers.add(DeviceOutputSequencer(executor: executor, cleanupTracker: tracker,
          nowMs: () => async.elapsed.inMilliseconds, isCurrent: bridge.isBindingCurrent,
          onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {}));
        expect(bridge.installConfirmedReady(identity: identity, grant: grant, executor: executor,
          state: DeviceOutputControlState.granted(grant, revision: 1), preparations: preparations), isTrue);
      }
      UnityIngressMessage ingress(String type, Map<String, dynamic> data) => UnityIngressMessage(
        message: UnityMessage(type: type, data: data), dartReceivedAtMs: async.elapsed.inMilliseconds,
        nativeEvidence: UnityNativeIngressEvidence(ingressSequence: 1, hostVisitToken: 7,
          gateGeneration: bridge.gateGeneration, allowedAtIngress: true,
          closedSyncGeneration: 1, relayedRevision: 1),
      );
      ready('a');
      expect(bridge.confirmShown(visit), isTrue);
      final operation = bridge.currentOperation!;
      expect(bridge.consumeEntryIntent(operation: operation, hostVisitToken: 7,
        closedSyncGeneration: 1, relayedRevision: 0), isFalse);
      expect(bridge.consumeEntryIntent(operation: operation, hostVisitToken: 7,
        closedSyncGeneration: 1, relayedRevision: 1), isTrue);
      expect(bridge.consumeEntryIntent(operation: operation, hostVisitToken: 7,
        closedSyncGeneration: 1, relayedRevision: 1), isFalse);
      expect(bridge.playbackEnabled, isTrue);
      expect(bridge.activeOutputs, hasLength(1));
      expect(bridge.availabilityPublisher.latest!.enabled, isTrue);
      final originalGate = bridge.gateGeneration;
      ready('b');
      expect(bridge.gateGeneration, originalGate);
      bridge.receive(ingress(UnityToFlutterMessages.bluetoothToggle, {'enabled': true}));
      expect(bridge.activeOutputs, hasLength(1));
      bridge.receive(ingress(UnityToFlutterMessages.bluetoothSignal, {'swing': 10}));
      async.flushMicrotasks();
      expect(outputs['a']!.frames, hasLength(1));
      expect(outputs['b']!.frames, isEmpty);
      bridge.receive(ingress(UnityToFlutterMessages.bluetoothToggle, {'enabled': false}));
      expect(bridge.gateGeneration, originalGate);
      expect(bridge.availabilityPublisher.latest!.enabled, isFalse);
      expect(bridge.availabilityPublisher.latest!.publishRequested, isFalse);
      expect(bridge.playbackEnabled, isFalse);
      expect(outputs['a']!.stops, hasLength(1));
      bridge.receive(ingress(UnityToFlutterMessages.bluetoothSignal, {'swing': 20}));
      expect(bridge.playbackEnabled, isTrue);
      expect(outputs['a']!.frames, hasLength(1));
      outputs['a']!.stops.single.complete(const DeviceOutputSubmissionResult.accepted());
      async.flushMicrotasks();
      expect(outputs['a']!.frames, hasLength(2));
      expect(outputs['b']!.frames, isEmpty);
      bridge.receive(ingress(UnityToFlutterMessages.bluetoothSignalEnded, {}));
      expect(bridge.gateGeneration, originalGate);
      expect(bridge.playbackEnabled, isTrue);
      expect(outputs['a']!.stops, hasLength(2));
      outputs['a']!.stops.last.complete(const DeviceOutputSubmissionResult.accepted());
      async.flushMicrotasks();
      expect(bridge.nextStory(visit), isTrue);
      expect(bridge.playbackEnabled, isFalse);
      expect(bridge.entryIntent, isTrue);
      expect(outputs['a']!.stops, hasLength(3));
      expect(bridge.consumeEntryIntent(operation: operation, hostVisitToken: 7,
        closedSyncGeneration: 1, relayedRevision: 1), isFalse);
      expect(bridge.consumeEntryIntent(operation: bridge.currentOperation!, hostVisitToken: 7,
        closedSyncGeneration: 1, relayedRevision: 1), isTrue);
      expect(bridge.activeOutputs, hasLength(2));
      final first = bridge.readyOutputs.firstWhere((output) => output.identity.logicalDeviceId == 'a');
      expect(bridge.invalidateReady(first.identity, first.grant), isTrue);
      expect(bridge.activeOutputs, hasLength(1));
      expect(bridge.playbackEnabled, isTrue);
      expect(bridge.gateGeneration, originalGate);
      final beforeClose = ingress(UnityToFlutterMessages.bluetoothToggle, {'enabled': true});
      expect(bridge.forceClose(operation, receivedAtMs: async.elapsed.inMilliseconds), isFalse);
      expect(bridge.forceClose(bridge.currentOperation!, receivedAtMs: async.elapsed.inMilliseconds), isTrue);
      expect(bridge.gateGeneration, greaterThan(originalGate));
      expect(bridge.connected, isTrue);
      expect(bridge.playbackEnabled, isFalse);
      expect(bridge.availabilityPublisher.latest!.connected, isTrue);
      expect(bridge.availabilityPublisher.latest!.enabled, isFalse);
      expect(bridge.availabilityPublisher.latest!.canAcceptStart, isFalse);
      expect(bridge.availabilityPublisher.latest!.publishRequested, isTrue);
      bridge.receive(beforeClose);
      expect(bridge.playbackEnabled, isFalse);
      bridge.updateIngressGate(visit: visit, canAcceptStart: true,
        closedSyncGeneration: 1, minimumRelayRevision: 1);
      bridge.receive(ingress(UnityToFlutterMessages.bluetoothSignal, {'swing': 30}));
      expect(bridge.playbackEnabled, isFalse);
      bridge.receive(ingress(UnityToFlutterMessages.bluetoothToggle, {'enabled': true}));
      expect(bridge.playbackEnabled, isTrue);
      final last = bridge.readyOutputs.single;
      final beforeLastLoss = bridge.gateGeneration;
      expect(bridge.invalidateReady(last.identity, last.grant), isTrue);
      expect(bridge.connected, isFalse);
      expect(bridge.playbackEnabled, isFalse);
      expect(bridge.gateGeneration, greaterThan(beforeLastLoss));
      for (final sequencer in sequencers) { sequencer.dispose(); }
      tracker.dispose();
    });
  });

  test('bridge.ingress.queued-frame.rechecks-account-and-session', () {
    for (final change in ['account', 'session']) {
      fakeAsync((time) {
        final actions = _Actions();
        var accountActive = true;
        final capability = UnityDeviceCapabilitySnapshot(logicalDeviceId: 'a', connectionSessionId: 1,
          capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing});
        var observations = [UnityDeviceObservation(logicalDeviceId: 'a', connectionSessionId: 1,
          capability: capability)];
        final bridge = UnityDeviceBridge(clock: _Clock(), isActiveSession: (_) => accountActive,
          readDeviceObservations: () => observations);
        final tracker = DeviceCleanupTracker(actions: actions,
          nowMs: () => time.elapsed.inMilliseconds, onChanged: bridge.observeCleanupChanged);
        bridge.attachCleanupTracker(tracker);
        final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
          nowMs: () => time.elapsed.inMilliseconds, onEvent: (_) {});
        const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
        const target = DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 1);
        bridge.observeDeviceChanges(observations);
        bridge.beginVisit(visit);
        final identity = preparations.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
        preparations.observeFacts(identity: identity, capability: capability,
          target: const DeviceTargetAvailable(target: target, product: OmaoProductId.omaoMio));
        final output = _RecordingOutput();
        final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
          owner: DeviceOutputOwner.story, output: output);
        actions.request.completion.complete(DeviceOutputGranted(grant));
        time.flushMicrotasks();
        final installer = UnityReadyInstaller(bridge: bridge, preparations: preparations);
        expect(installer.watch(identity: identity, grant: grant, capability: capability), isTrue);
        actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
        bridge.confirmShown(visit);
        bridge.bindHostVisit(visit: visit, hostVisitToken: 7);
        bridge.updateIngressGate(visit: visit, canAcceptStart: true,
          closedSyncGeneration: 1, minimumRelayRevision: 1);
        UnityIngressMessage ingress(String type, Map<String, dynamic> data) => UnityIngressMessage(
          message: UnityMessage(type: type, data: data), dartReceivedAtMs: time.elapsed.inMilliseconds,
          nativeEvidence: UnityNativeIngressEvidence(ingressSequence: 1, hostVisitToken: 7,
            gateGeneration: bridge.gateGeneration, allowedAtIngress: true,
            closedSyncGeneration: 1, relayedRevision: 1));
        bridge.receive(UnityIngressMessage(
          message: const UnityMessage(type: UnityToFlutterMessages.bluetoothToggle, data: {'enabled': true}),
          dartReceivedAtMs: time.elapsed.inMilliseconds,
          nativeEvidence: UnityNativeIngressEvidence(ingressSequence: 0, hostVisitToken: 7,
            gateGeneration: bridge.gateGeneration, allowedAtIngress: false,
            closedSyncGeneration: 1, relayedRevision: 1)));
        expect(bridge.playbackEnabled, isFalse);
        bridge.receive(ingress(UnityToFlutterMessages.bluetoothToggle, {'enabled': true}));
        bridge.receive(ingress(UnityToFlutterMessages.bluetoothSignal, {'swing': 10, 'delayMs': 100}));
        expect(bridge.lastIngressSnapshot!.bindings, hasLength(1));
        expect(bridge.lastIngressSnapshot!.dartReceivedAtMs, 0);
        expect(output.frames, isEmpty);
        if (change == 'account') {
          accountActive = false;
        } else {
          observations = [const UnityDeviceObservation(logicalDeviceId: 'a', connectionSessionId: 2,
            capability: null)];
        }
        time.elapse(const Duration(milliseconds: 100));
        expect(output.frames, isEmpty, reason: change);
        installer.dispose();
        tracker.dispose();
        unawaited(actions.states.close());
      });
    }
  });

  test('bridge.playback.transitioning-loss.preserves-healthy-branch', () {
    fakeAsync((time) {
      final actions = _Actions();
      final bridge = UnityDeviceBridge(clock: _Clock());
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => time.elapsed.inMilliseconds, onChanged: bridge.observeCleanupChanged);
      bridge.attachCleanupTracker(tracker);
      final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => time.elapsed.inMilliseconds, onEvent: (_) {});
      final installer = UnityReadyInstaller(bridge: bridge, preparations: preparations);
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      UnityDeviceCapabilitySnapshot capability(String id) => UnityDeviceCapabilitySnapshot(
        logicalDeviceId: id, connectionSessionId: 1, capabilityVersion: 1,
        supportedChannels: const {WaveformChannel.swing});
      bridge.observeDeviceChanges([for (final id in ['a', 'b']) UnityDeviceObservation(
        logicalDeviceId: id, connectionSessionId: 1, capability: capability(id))]);
      bridge.beginVisit(visit);
      bridge.confirmShown(visit);
      bridge.bindHostVisit(visit: visit, hostVisitToken: 7);
      final outputs = <String, _RecordingOutput>{};
      final grants = <String, DeviceOutputGrant>{};
      for (final id in ['a', 'b']) {
        final target = DeviceSignalControlTarget(logicalDeviceId: id, connectionSessionId: 1);
        final identity = preparations.register(visit: visit, logicalDeviceId: id, connectionSessionId: 1);
        preparations.observeFacts(identity: identity, capability: capability(id),
          target: DeviceTargetAvailable(target: target, product: OmaoProductId.omaoMio));
        final output = _RecordingOutput();
        outputs[id] = output;
        final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
          owner: DeviceOutputOwner.story, output: output);
        grants[id] = grant;
        actions.request.completion.complete(DeviceOutputGranted(grant));
        time.flushMicrotasks();
        expect(installer.watch(identity: identity, grant: grant, capability: capability(id)), isTrue);
        actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
      }
      bridge.updateIngressGate(visit: visit, canAcceptStart: true,
        closedSyncGeneration: 1, minimumRelayRevision: 1);
      UnityIngressMessage ingress(String type, Map<String, dynamic> data) => UnityIngressMessage(
        message: UnityMessage(type: type, data: data), dartReceivedAtMs: time.elapsed.inMilliseconds,
        nativeEvidence: UnityNativeIngressEvidence(ingressSequence: 1, hostVisitToken: 7,
          gateGeneration: bridge.gateGeneration, allowedAtIngress: true,
          closedSyncGeneration: 1, relayedRevision: 1));
      bridge.receive(ingress(UnityToFlutterMessages.bluetoothToggle, {'enabled': true}));
      expect(bridge.activeOutputs, hasLength(2));
      bridge.receive(ingress(UnityToFlutterMessages.bluetoothSignalEnded, {}));
      expect(outputs['a']!.stops, hasLength(1));
      expect(outputs['b']!.stops, hasLength(1));
      outputs['b']!.stops.single.complete(const DeviceOutputSubmissionResult.accepted());
      time.flushMicrotasks();
      final originalGate = bridge.gateGeneration;
      final originalRevision = bridge.availabilityPublisher.latest!.availabilityRevision;
      actions.states.add(DeviceOutputControlState.transitioning(grants['a']!.target, revision: 2));
      expect(bridge.connected, isTrue);
      expect(bridge.playbackEnabled, isTrue);
      expect(bridge.activeOutputs.single.grant, same(grants['b']));
      expect(bridge.gateGeneration, originalGate);
      expect(bridge.availabilityPublisher.latest!.availabilityRevision, originalRevision);
      expect(actions.releases, isEmpty);
      bridge.receive(ingress(UnityToFlutterMessages.bluetoothSignal, {'swing': 30}));
      time.flushMicrotasks();
      expect(outputs['b']!.frames, hasLength(1));
      time.elapse(const Duration(seconds: 2));
      final old = tracker.grantLedger.grants.singleWhere((record) => identical(record.grant, grants['a']));
      expect(old.cleanupUnknown, isTrue);
      expect(actions.releases, isEmpty);
      actions.states.add(DeviceOutputControlState.granted(grants['a']!, revision: 3));
      expect(actions.releases, [same(grants['a'])]);
      outputs['a']!.stops.single.complete(const DeviceOutputSubmissionResult.accepted());
      time.flushMicrotasks();
      expect(bridge.readyOutputs.single.grant, same(grants['b']));
      expect(bridge.playbackEnabled, isTrue);
      actions.states.add(DeviceOutputControlState.transitioning(grants['b']!.target, revision: 2));
      expect(bridge.connected, isFalse);
      expect(bridge.playbackEnabled, isFalse);
      expect(bridge.gateGeneration, greaterThan(originalGate));
      expect(bridge.availabilityPublisher.latest!.connected, isFalse);
      expect(bridge.availabilityPublisher.latest!.enabled, isFalse);
      expect(bridge.availabilityPublisher.latest!.publishRequested, isTrue);
      installer.dispose();
      tracker.dispose();
      unawaited(actions.states.close());
    });
  });

  test('bridge.playback.stale-submit.closes-exact-ready-route', () {
    fakeAsync((time) {
      final actions = _Actions();
      var accountActive = true;
      final bridge = UnityDeviceBridge(clock: _Clock(), isActiveSession: (_) => accountActive);
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => time.elapsed.inMilliseconds, onChanged: bridge.observeCleanupChanged);
      bridge.attachCleanupTracker(tracker);
      final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => time.elapsed.inMilliseconds, onEvent: (_) {});
      final installer = UnityReadyInstaller(bridge: bridge, preparations: preparations);
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      const target = DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 1);
      final capability = UnityDeviceCapabilitySnapshot(logicalDeviceId: 'a', connectionSessionId: 1,
        capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing});
      bridge.observeDeviceChanges([UnityDeviceObservation(logicalDeviceId: 'a',
        connectionSessionId: 1, capability: capability)]);
      bridge.beginVisit(visit);
      final identity = preparations.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      preparations.observeFacts(identity: identity, capability: capability,
        target: const DeviceTargetAvailable(target: target, product: OmaoProductId.omaoMio));
      final output = _PendingSubmitOutput();
      final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: output);
      actions.request.completion.complete(DeviceOutputGranted(grant));
      time.flushMicrotasks();
      expect(installer.watch(identity: identity, grant: grant, capability: capability), isTrue);
      actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
      bridge.confirmShown(visit);
      bridge.bindHostVisit(visit: visit, hostVisitToken: 7);
      bridge.updateIngressGate(visit: visit, canAcceptStart: true,
        closedSyncGeneration: 1, minimumRelayRevision: 1);
      UnityIngressMessage ingress(String type, Map<String, dynamic> data) => UnityIngressMessage(
        message: UnityMessage(type: type, data: data), dartReceivedAtMs: time.elapsed.inMilliseconds,
        nativeEvidence: UnityNativeIngressEvidence(ingressSequence: 1, hostVisitToken: 7,
          gateGeneration: bridge.gateGeneration, allowedAtIngress: true,
          closedSyncGeneration: 1, relayedRevision: 1));
      bridge.receive(ingress(UnityToFlutterMessages.bluetoothToggle, {'enabled': true}));
      bridge.receive(ingress(UnityToFlutterMessages.bluetoothSignal, {'swing': 20}));
      expect(output.calls, 1);
      final oldGate = bridge.gateGeneration;
      accountActive = false;
      output.submission.complete(const DeviceOutputSubmissionResult.accepted());
      time.flushMicrotasks();
      expect(bridge.connected, isFalse);
      expect(bridge.playbackEnabled, isFalse);
      expect(bridge.readyOutputs, isEmpty);
      expect(bridge.gateGeneration, greaterThan(oldGate));
      expect(actions.releases, [same(grant)]);
      installer.dispose();
      tracker.dispose();
      unawaited(actions.states.close());
    });
  });

  test('bridge.preparation.late-result.tracks-exact-old-grant', () {
    fakeAsync((async) {
      final actions = _Actions();
      final bridge = UnityDeviceBridge(clock: _Clock());
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => async.elapsed.inMilliseconds, onChanged: bridge.observeCleanupChanged);
      bridge.attachCleanupTracker(tracker);
      late final DevicePreparationCoordinator preparations;
      preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => async.elapsed.inMilliseconds,
        onEvent: (event) => bridge.observePreparationEvent(event, preparations));
      const first = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      const next = UnityDeviceVisit(sessionGeneration: 1, token: 2);
      const target = DeviceSignalControlTarget(logicalDeviceId: 'a', connectionSessionId: 1);
      final capability = UnityDeviceCapabilitySnapshot(logicalDeviceId: 'a', connectionSessionId: 1,
        capabilityVersion: 1, supportedChannels: const {WaveformChannel.swing});
      bridge.observeDeviceChanges([UnityDeviceObservation(logicalDeviceId: 'a',
        connectionSessionId: 1, capability: capability)]);
      bridge.beginVisit(first);
      final identity = preparations.register(visit: first, logicalDeviceId: 'a', connectionSessionId: 1);
      bridge.trackInitialPreparation(identity, preparations);
      preparations.observeFacts(identity: identity, capability: capability,
        target: const DeviceTargetAvailable(target: target, product: OmaoProductId.omaoMio));
      bridge.endVisit(first);
      bridge.beginVisit(next);
      final oldGrant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
        owner: DeviceOutputOwner.story, output: _Output());
      actions.request.completion.complete(DeviceOutputGranted(oldGrant));
      async.flushMicrotasks();
      expect(actions.releases, isEmpty);
      expect(tracker.grantLedger.grants.single.grant, same(oldGrant));
      expect(tracker.grantLedger.grants.single.cleanupRequested, isTrue);
      expect(bridge.visit?.token, next.token);
      expect(bridge.readyOutputs, isEmpty);
      expect(bridge.entryIntent, isTrue);
      tracker.dispose();
    });
  });

  test('bridge.initial-join.next-preserves-deadline-and-invalidates-session', () {
    fakeAsync((async) {
      final actions = _Actions();
      final bridge = UnityDeviceBridge(clock: _Clock());
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => async.elapsed.inMilliseconds, onChanged: bridge.observeCleanupChanged);
      bridge.attachCleanupTracker(tracker);
      late final DevicePreparationCoordinator preparations;
      preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => async.elapsed.inMilliseconds,
        onEvent: (event) => bridge.observePreparationEvent(event, preparations));
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      UnityDeviceObservation observation(String id, int session) => UnityDeviceObservation(
        logicalDeviceId: id, connectionSessionId: session, capability: null,
      );
      bridge.observeDeviceChanges([observation('a', 1), observation('b', 1)]);
      bridge.beginVisit(visit);
      final a = preparations.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 1);
      final b = preparations.register(visit: visit, logicalDeviceId: 'b', connectionSessionId: 1);
      bridge.trackInitialPreparation(a, preparations);
      bridge.trackInitialPreparation(b, preparations);
      expect(bridge.pendingInitialTargets, hasLength(2));
      async.elapse(const Duration(seconds: 2));
      bridge.observeDeviceChanges([observation('a', 2), observation('b', 1)]);
      expect(bridge.pendingInitialTargets.map((target) => target.logicalDeviceId), ['b']);
      bridge.nextStory(visit);
      expect(preparations.register(visit: visit, logicalDeviceId: 'b', connectionSessionId: 1), same(b));
      expect(b.deadlineMs, 10000);
      expect(bridge.pendingInitialTargets.map((target) => target.logicalDeviceId), ['b']);
      // The new session is a separate candidate; the old session cannot rejoin.
      final replacement = preparations.register(visit: visit, logicalDeviceId: 'a', connectionSessionId: 2);
      bridge.trackInitialPreparation(replacement, preparations);
      expect(bridge.pendingInitialTargets, hasLength(2));
      async.elapse(const Duration(seconds: 8));
      expect(bridge.pendingInitialTargets.map((target) => target.connectionSessionId), [2]);
      expect(bridge.entryIntent, isTrue);
      async.elapse(const Duration(seconds: 2));
      expect(bridge.pendingInitialTargets, isEmpty);
      expect(bridge.entryIntent, isFalse);
      tracker.dispose();
    });
  });

  test('bridge.initial-join.ready-adds-only-future-signals', () {
    fakeAsync((async) {
      final actions = _Actions();
      final bridge = UnityDeviceBridge(clock: _Clock());
      final tracker = DeviceCleanupTracker(actions: actions,
        nowMs: () => async.elapsed.inMilliseconds, onChanged: bridge.observeCleanupChanged);
      bridge.attachCleanupTracker(tracker);
      final preparations = DevicePreparationCoordinator(actions: actions, cleanupTracker: tracker,
        nowMs: () => async.elapsed.inMilliseconds, onEvent: (_) {});
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      UnityDeviceCapabilitySnapshot facts(String id) => UnityDeviceCapabilitySnapshot(
        logicalDeviceId: id, connectionSessionId: 1, capabilityVersion: 1,
        supportedChannels: const {WaveformChannel.swing},
      );
      bridge.observeDeviceChanges([
        for (final id in ['a', 'b', 'c']) UnityDeviceObservation(
          logicalDeviceId: id, connectionSessionId: 1, capability: facts(id),
        ),
      ]);
      bridge.beginVisit(visit);
      bridge.confirmShown(visit);
      bridge.bindHostVisit(visit: visit, hostVisitToken: 7);
      bridge.updateIngressGate(visit: visit, canAcceptStart: true,
        closedSyncGeneration: 1, minimumRelayRevision: 1);
      final identities = {
        for (final id in ['a', 'b', 'c']) id: preparations.register(
          visit: visit, logicalDeviceId: id, connectionSessionId: 1,
        ),
      };
      for (final identity in identities.values) {
        expect(bridge.trackInitialPreparation(identity, preparations), isTrue);
      }
      final outputs = <String, _RecordingOutput>{};
      final sequencers = <DeviceOutputSequencer>[];
      void ready(String id) {
        final target = DeviceSignalControlTarget(logicalDeviceId: id, connectionSessionId: 1);
        final identity = identities[id]!;
        preparations.observeFacts(identity: identity, capability: facts(id),
          target: DeviceTargetAvailable(target: target, product: OmaoProductId.omaoMio));
        final output = _RecordingOutput();
        outputs[id] = output;
        final grant = DeviceOutputGrant.internal(id: DeviceOutputGrantId(), target: target,
          owner: DeviceOutputOwner.story, output: output);
        actions.request.completion.complete(DeviceOutputGranted(grant));
        async.flushMicrotasks();
        actions.states.add(DeviceOutputControlState.granted(grant, revision: 1));
        expect(preparations.confirm(identity), isTrue);
        final executor = DeviceOutputExecutor(grant: grant, capability: facts(id));
        sequencers.add(DeviceOutputSequencer(executor: executor, cleanupTracker: tracker,
          nowMs: () => async.elapsed.inMilliseconds, isCurrent: bridge.isBindingCurrent,
          onResult: (_, __) {}, onIdleRequired: (_) {}, onFailure: (_, __) {}));
        expect(bridge.installConfirmedReady(identity: identity, grant: grant, executor: executor,
          state: DeviceOutputControlState.granted(grant, revision: 1), preparations: preparations), isTrue);
      }
      UnityIngressMessage signal(int value) => UnityIngressMessage(
        message: UnityMessage(type: UnityToFlutterMessages.bluetoothSignal, data: {'swing': value}),
        dartReceivedAtMs: async.elapsed.inMilliseconds,
        nativeEvidence: UnityNativeIngressEvidence(ingressSequence: 1, hostVisitToken: 7,
          gateGeneration: bridge.gateGeneration, allowedAtIngress: true,
          closedSyncGeneration: 1, relayedRevision: 1),
      );
      ready('a');
      expect(bridge.consumeEntryIntent(operation: bridge.currentOperation!, hostVisitToken: 7,
        closedSyncGeneration: 1, relayedRevision: 1), isTrue);
      bridge.receive(signal(10));
      async.flushMicrotasks();
      final original = bridge.lastIngressSnapshot!;
      expect(original.bindings, hasLength(1));
      ready('b');
      expect(bridge.activeOutputs, hasLength(2));
      expect(bridge.activeOutputs.map((binding) => binding.playbackGeneration).toSet(), hasLength(1));
      expect(original.bindings, hasLength(1));
      expect(outputs['b']!.frames, isEmpty);
      bridge.receive(signal(20));
      async.flushMicrotasks();
      expect(outputs['a']!.frames, hasLength(2));
      expect(outputs['b']!.frames, hasLength(1));
      expect(outputs['b']!.frames.single.levelOf(WaveformChannel.swing), 20);
      bridge.receive(UnityIngressMessage(
        message: const UnityMessage(type: UnityToFlutterMessages.bluetoothToggle, data: {'enabled': false}),
        dartReceivedAtMs: async.elapsed.inMilliseconds,
        nativeEvidence: UnityNativeIngressEvidence(ingressSequence: 2, hostVisitToken: 7,
          gateGeneration: bridge.gateGeneration, allowedAtIngress: true,
          closedSyncGeneration: 1, relayedRevision: 1),
      ));
      expect(bridge.pendingInitialTargets, isEmpty);
      ready('c');
      expect(bridge.playbackEnabled, isFalse);
      expect(bridge.activeOutputs, isEmpty);
      expect(bridge.readyOutputs, hasLength(3));
      bridge.receive(signal(30));
      expect(bridge.activeOutputs, hasLength(2));
      expect(outputs['c']!.frames, isEmpty);
      for (final sequencer in sequencers) { sequencer.dispose(); }
      tracker.dispose();
    });
  });
}
