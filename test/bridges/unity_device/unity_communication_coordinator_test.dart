import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/unity_communication_coordinator.dart';
import 'package:omao_app/bridges/unity_device/unity_device_bridge.dart';
import 'package:omao_app/core/platform/unity_host_protocol.dart';
import 'package:omao_app/core/platform/unity_bridge.dart';
import 'package:omao_app/core/platform/unity_message.dart';

final class _Clock implements UnityDeviceClock {
  _Clock(this.now);
  final int Function() now;
  @override
  int get elapsedMilliseconds => now();
}

int _hostRevision = 0;
UnityHostEvent _event(String type, UnityHostStateEnvelope envelope, {bool? ready}) =>
    UnityHostEvent.fromMap({
      'type': type, 'entryOperationId': '1:1:1', 'hostVisitToken': envelope.hostVisitToken,
      if (type == 'hostState') ...{'canRelay': ready, 'hostPresented': true, 'hostStateRevision': ++_hostRevision} else ...{
        'availabilityRevision': envelope.availabilityRevision,
        'attemptId': envelope.attemptId,
        'closedSyncGeneration': envelope.closedSyncGeneration,
      },
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('bridge.lifecycle.resume.expired-pending-entry-stays-closed', () {
    fakeAsync((time) {
      var now = 0;
      final bridge = UnityDeviceBridge(clock: _Clock(() => now));
      final sent = <UnityHostStateEnvelope>[];
      final coordinator = UnityCommunicationCoordinator(bridge: bridge, nowMs: () => now,
        submit: (message) async {
          sent.add(message);
          return UnityHostSubmissionResult(hostVisitToken: message.hostVisitToken,
            availabilityRevision: message.availabilityRevision, attemptId: message.attemptId,
            status: UnityHostSubmissionStatus.queued);
        });
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit, startupDeadlineMs: 120000);
      final operation = bridge.currentOperation!;
      coordinator.begin(operation);
      coordinator.bindHandshake(operation, const UnityHostHandshake(entryOperationId: '1:1:1',
        hostVisitToken: 7, canRelay: true, hostPresented: true, hostStateRevision: 0));
      time.flushMicrotasks();
      coordinator.handleHostEvent(_event('relayCompleted', sent.first));
      coordinator.handleHostEvent(UnityHostEvent.fromMap({'type': 'hostState',
        'entryOperationId': '1:1:1', 'hostVisitToken': 7, 'canRelay': false,
        'hostPresented': false, 'hostStateRevision': ++_hostRevision, 'lifecycle': 'suspended'}));
      final before = sent.length;
      now = 120000; // Simulate a delayed Timer; the event must check the clock itself.
      coordinator.handleHostEvent(UnityHostEvent.fromMap({'type': 'hostState',
        'entryOperationId': '1:1:1', 'hostVisitToken': 7, 'canRelay': true,
        'hostPresented': true, 'hostStateRevision': ++_hostRevision, 'lifecycle': 'foreground'}));
      time.flushMicrotasks();
      expect(coordinator.fault, UnityCommunicationFault.startupUnknown);
      expect(coordinator.entryCompleted, isFalse);
      expect(bridge.playbackEnabled, isFalse);
      expect(sent, hasLength(before));
      coordinator.end(); bridge.endVisit(visit); coordinator.dispose(); bridge.dispose();
    });
  });

  test('bridge.lifecycle.resume.after-visit-exit-cannot-reopen', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final sent = <UnityHostStateEnvelope>[];
      final coordinator = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds, submit: (message) async {
          sent.add(message);
          return UnityHostSubmissionResult(hostVisitToken: message.hostVisitToken,
            availabilityRevision: message.availabilityRevision, attemptId: message.attemptId,
            status: UnityHostSubmissionStatus.queued);
        });
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      final operation = bridge.currentOperation!;
      coordinator.begin(operation);
      coordinator.bindHandshake(operation, const UnityHostHandshake(entryOperationId: '1:1:1',
        hostVisitToken: 7, canRelay: true, hostPresented: true, hostStateRevision: 0));
      time.flushMicrotasks();
      coordinator.handleHostEvent(_event('relayCompleted', sent.first));
      expect(coordinator.markEntryCompleted(visit), isTrue);
      coordinator.handleHostEvent(UnityHostEvent.fromMap({'type': 'hostState', 'entryOperationId': '1:1:1',
        'hostVisitToken': 7, 'hostStateRevision': ++_hostRevision, 'hostPresented': false,
        'canRelay': false, 'lifecycle': 'suspended'}));
      coordinator.end();
      bridge.endVisit(visit);
      final count = sent.length;
      coordinator.handleHostEvent(UnityHostEvent.fromMap({'type': 'hostState', 'entryOperationId': '1:1:1',
        'hostVisitToken': 7, 'hostStateRevision': ++_hostRevision, 'hostPresented': true,
        'canRelay': true, 'lifecycle': 'foreground'}));
      time.flushMicrotasks();
      expect(bridge.visit, isNull);
      expect(bridge.playbackEnabled, isFalse);
      expect(coordinator.entryCompleted, isFalse);
      expect(sent, hasLength(count));
      coordinator.dispose(); bridge.dispose();
    });
  });

  test('bridge.lifecycle.pause.completed-preserves-visit-and-recloses', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final sent = <UnityHostStateEnvelope>[];
      final coordinator = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds, submit: (message) async {
          sent.add(message);
          return UnityHostSubmissionResult(hostVisitToken: message.hostVisitToken,
            availabilityRevision: message.availabilityRevision, attemptId: message.attemptId,
            status: UnityHostSubmissionStatus.queued);
        });
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      final operation = bridge.currentOperation!;
      coordinator.begin(operation);
      coordinator.bindHandshake(operation, const UnityHostHandshake(entryOperationId: '1:1:1',
        hostVisitToken: 7, canRelay: true, hostPresented: true, hostStateRevision: 0));
      time.flushMicrotasks();
      coordinator.handleHostEvent(_event('relayCompleted', sent.first));
      expect(coordinator.markEntryCompleted(visit), isTrue);
      coordinator.handleHostEvent(UnityHostEvent.fromMap({'type': 'hostState',
        'entryOperationId': '1:1:1', 'hostVisitToken': 7, 'canRelay': false,
        'hostPresented': false, 'hostStateRevision': ++_hostRevision, 'lifecycle': 'suspended'}));
      expect(coordinator.suspended, isTrue);
      expect(coordinator.entryCompleted, isTrue);
      expect(bridge.visit, visit);
      expect(bridge.playbackEnabled, isFalse);
      time.elapse(const Duration(seconds: 35));
      expect(coordinator.fault, isNull);
      coordinator.handleHostEvent(UnityHostEvent.fromMap({'type': 'hostState',
        'entryOperationId': '1:1:1', 'hostVisitToken': 7, 'canRelay': true,
        'hostPresented': true, 'hostStateRevision': ++_hostRevision, 'lifecycle': 'foreground'}));
      time.flushMicrotasks();
      expect(coordinator.entryCompleted, isTrue);
      expect(coordinator.suspended, isFalse);
      expect(bridge.visit, visit);
      expect(coordinator.closedSyncGeneration, greaterThan(1));
      expect(sent.last.enabled, isFalse);
      expect(bridge.playbackEnabled, isFalse);
      coordinator.end();
    });
  });

  test('bridge.lifecycle.pause.pending-preserves-original-deadline', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final sent = <UnityHostStateEnvelope>[];
      final coordinator = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds, submit: (message) async {
          sent.add(message);
          return UnityHostSubmissionResult(hostVisitToken: message.hostVisitToken,
            availabilityRevision: message.availabilityRevision, attemptId: message.attemptId,
            status: UnityHostSubmissionStatus.queued);
        });
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      final operation = bridge.currentOperation!;
      coordinator.begin(operation);
      coordinator.bindHandshake(operation, const UnityHostHandshake(entryOperationId: '1:1:1',
        hostVisitToken: 7, canRelay: true, hostPresented: true, hostStateRevision: 0));
      time.flushMicrotasks();
      coordinator.handleHostEvent(_event('relayCompleted', sent.first));
      coordinator.handleHostEvent(UnityHostEvent.fromMap({'type': 'hostState',
        'entryOperationId': '1:1:1', 'hostVisitToken': 7, 'canRelay': false,
        'hostPresented': false, 'hostStateRevision': ++_hostRevision, 'lifecycle': 'suspended'}));
      time.elapse(const Duration(seconds: 30));
      expect(coordinator.fault, UnityCommunicationFault.startupUnknown);
      expect(bridge.playbackEnabled, isFalse);
      coordinator.end();
    });
  });

  test('bridge.lifecycle.pause.old-ack-deadline-survives-resume', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final pending = Completer<UnityHostSubmissionResult>();
      final coordinator = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds, submit: (_) => pending.future);
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      final operation = bridge.currentOperation!;
      coordinator.begin(operation);
      coordinator.bindHandshake(operation, const UnityHostHandshake(entryOperationId: '1:1:1',
        hostVisitToken: 7, canRelay: true, hostPresented: true, hostStateRevision: 0));
      coordinator.handleHostEvent(UnityHostEvent.fromMap({'type': 'hostState',
        'entryOperationId': '1:1:1', 'hostVisitToken': 7, 'canRelay': false,
        'hostPresented': false, 'hostStateRevision': ++_hostRevision, 'lifecycle': 'suspended'}));
      time.elapse(const Duration(seconds: 1));
      coordinator.handleHostEvent(UnityHostEvent.fromMap({'type': 'hostState',
        'entryOperationId': '1:1:1', 'hostVisitToken': 7, 'canRelay': true,
        'hostPresented': true, 'hostStateRevision': ++_hostRevision, 'lifecycle': 'foreground'}));
      time.elapse(const Duration(seconds: 1));
      expect(coordinator.fault, UnityCommunicationFault.deliveryUnknown);
      expect(coordinator.pump.inFlightCount, greaterThan(0));
      coordinator.end();
    });
  });

  test('bridge.communication.next-entry.preserves-startup-deadline', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final coordinator = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds,
        submit: (_) => Completer<UnityHostSubmissionResult>().future);
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      coordinator.begin(bridge.currentOperation!);
      time.elapse(const Duration(seconds: 10));
      bridge.nextStory(visit);
      expect(coordinator.continueEntry(bridge.currentOperation!), isTrue);
      time.elapse(const Duration(milliseconds: 19999));
      expect(coordinator.fault, isNull);
      time.elapse(const Duration(milliseconds: 1));
      expect(coordinator.fault, UnityCommunicationFault.startupUnknown);
      coordinator.end();
    });
  });

  test('bridge.communication.next-entry.preserves-relay-deadline', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final coordinator = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds, submit: (envelope) async =>
          UnityHostSubmissionResult(hostVisitToken: envelope.hostVisitToken,
            availabilityRevision: envelope.availabilityRevision, attemptId: envelope.attemptId,
            status: UnityHostSubmissionStatus.queued));
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      final operation = bridge.currentOperation!;
      coordinator.begin(operation);
      coordinator.bindHandshake(operation, const UnityHostHandshake(
        entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: true, hostPresented: true, hostStateRevision: 0));
      time.flushMicrotasks();
      expect(coordinator.relayDeadlineMs, 2000);
      time.elapse(const Duration(seconds: 1));
      bridge.nextStory(visit);
      expect(coordinator.continueEntry(bridge.currentOperation!), isTrue);
      time.flushMicrotasks();
      expect(coordinator.relayDeadlineMs, 2000);
      time.elapse(const Duration(milliseconds: 999));
      expect(coordinator.fault, isNull);
      time.elapse(const Duration(milliseconds: 1));
      expect(coordinator.fault, UnityCommunicationFault.relayUnknown);
      coordinator.end();
    });
  });

  Future<void> verifyProductionIngress() async {
      const channel = MethodChannel('com.omao/unity');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final transport = UnityBridge();
      final bridge = UnityDeviceBridge(clock: _Clock(() => 0));
      final container = ProviderContainer(overrides: [
        unityBridgeProvider.overrideWith((ref) => transport),
        unityDeviceBridgeProvider.overrideWithValue(bridge),
      ]);
      container.read(unityDeviceCommunicationProvider);
      final broadcast = <String>[];
      final subscription = transport.messages.listen((message) => broadcast.add(message.type));
      addTearDown(() async {
        container.dispose();
        await subscription.cancel();
        transport.dispose();
      });
      for (final raw in [
        '{"type":"bluetoothToggle","data":{"enabled":true}}',
        '{"type":"bluetoothSignal","data":{"swing":10}}',
        '{"type":"bluetoothSignalEnded","data":{}}',
        '{"type":"unityReady","data":{}}',
        '{"type":"requestExit","data":{}}',
      ]) {
        await messenger.handlePlatformMessage(channel.name,
          channel.codec.encodeMethodCall(MethodCall('onUnityMessage', raw)), (_) {});
      }
      await Future<void>.delayed(Duration.zero);
      expect(bridge.rejectedStarts, 2);
      expect(broadcast, [UnityToFlutterMessages.unityReady, UnityToFlutterMessages.requestExit]);
  }
  test('bridge.communication.production-cutover.consumes-device-messages', verifyProductionIngress);

  test('bridge.communication.device-consumer.stops-legacy-broadcast', () async {
    const channel = MethodChannel('com.omao/unity');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final transport = UnityBridge();
    final bridge = UnityDeviceBridge(clock: _Clock(() => 0));
    final coordinator = UnityCommunicationCoordinator(bridge: bridge,
      nowMs: () => 0, submit: transport.submitUnityState);
    final unregister = transport.setIngressConsumer(clock: () => 0,
      consumer: coordinator.consumeDeviceIngress);
    final broadcast = <String>[];
    final subscription = transport.messages.listen((message) => broadcast.add(message.type));
    addTearDown(() async {
      unregister();
      coordinator.end();
      await subscription.cancel();
      transport.dispose();
    });
    for (final raw in [
      '{"type":"bluetoothToggle","data":{"enabled":true}}',
      '{"type":"bluetoothSignal","data":{"swing":10}}',
      '{"type":"bluetoothSignalEnded","data":{}}',
      '{"type":"unityReady","data":{}}',
      '{"type":"requestExit","data":{}}',
    ]) {
      await messenger.handlePlatformMessage(channel.name,
        channel.codec.encodeMethodCall(MethodCall('onUnityMessage', raw)), (_) {});
    }
    await Future<void>.delayed(Duration.zero);
    expect(broadcast, [UnityToFlutterMessages.unityReady, UnityToFlutterMessages.requestExit]);
    expect(bridge.playbackEnabled, isFalse);
  });

  test('bridge.communication.relay-before-ack.accepts-current-proof', () {
    fakeAsync((async) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => async.elapsed.inMilliseconds));
      final attempts = <UnityHostStateEnvelope>[];
      final completions = <Completer<UnityHostSubmissionResult>>[];
      final coordinator = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => async.elapsed.inMilliseconds, submit: (envelope) {
          attempts.add(envelope);
          final completion = Completer<UnityHostSubmissionResult>();
          completions.add(completion);
          return completion.future;
        });
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      final operation = bridge.currentOperation!;
      expect(coordinator.begin(operation), isTrue);
      async.elapse(const Duration(seconds: 3));
      expect(attempts, isEmpty);
      expect(coordinator.bindHandshake(operation, const UnityHostHandshake(
        entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: false)), isTrue);
      final sent = attempts.first;
      // Relay may precede ACK, but lifecycle and runtime readiness remain required.
      coordinator.handleHostEvent(_event('hostState', sent, ready: true));
      coordinator.handleHostEvent(_event('relayCompleted', sent));
      expect(coordinator.initialClosed, isTrue);
      expect(coordinator.fault, isNull);
      expect(coordinator.pump.inFlightCount, 1);
      completions.first.complete(UnityHostSubmissionResult(hostVisitToken: sent.hostVisitToken,
        availabilityRevision: sent.availabilityRevision, attemptId: sent.attemptId,
        status: UnityHostSubmissionStatus.queued));
      async.flushMicrotasks();
      expect(coordinator.initialClosed, isTrue);
      expect(coordinator.fault, isNull);
      coordinator.end();
    });
  });

  test('bridge.communication.cold-start.observes-relay-after-ready', () {
    fakeAsync((async) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => async.elapsed.inMilliseconds));
      final attempts = <UnityHostStateEnvelope>[];
      final completions = <Completer<UnityHostSubmissionResult>>[];
      final coordinator = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => async.elapsed.inMilliseconds, submit: (envelope) {
          attempts.add(envelope);
          final completion = Completer<UnityHostSubmissionResult>();
          completions.add(completion);
          return completion.future;
        });
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      final operation = bridge.currentOperation!;
      coordinator.begin(operation);
      coordinator.bindHandshake(operation, const UnityHostHandshake(
        entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: false));
      final sent = attempts.first;
      completions.first.complete(UnityHostSubmissionResult(hostVisitToken: sent.hostVisitToken,
        availabilityRevision: sent.availabilityRevision, attemptId: sent.attemptId,
        status: UnityHostSubmissionStatus.queued));
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 6));
      expect(coordinator.fault, isNull);
      expect(coordinator.relayDeadlineMs, isNull);
      coordinator.handleHostEvent(_event('hostState', sent, ready: true));
      expect(coordinator.relayDeadlineMs, 8000);
      async.elapse(const Duration(seconds: 2));
      expect(coordinator.fault, UnityCommunicationFault.relayUnknown);
      expect(bridge.playbackEnabled, isFalse);
      expect(coordinator.recover(operation), isTrue);
      expect(coordinator.closedSyncGeneration, 2);
      coordinator.handleHostEvent(_event('relayCompleted', sent));
      expect(coordinator.initialClosed, isFalse);
      coordinator.end();
    });
  });

  test('bridge.communication.handshake-timeout.rejects-late-token', () {
    fakeAsync((async) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => async.elapsed.inMilliseconds));
      final coordinator = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => async.elapsed.inMilliseconds,
        submit: (_) => Completer<UnityHostSubmissionResult>().future);
      bridge.beginVisit(const UnityDeviceVisit(sessionGeneration: 1, token: 1));
      final operation = bridge.currentOperation!;
      coordinator.begin(operation);
      async.elapse(const Duration(seconds: 30));
      expect(coordinator.fault, UnityCommunicationFault.startupUnknown);
      expect(coordinator.pump.inFlightCount, 0);
      expect(coordinator.bindHandshake(operation, const UnityHostHandshake(
        entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: true, hostPresented: true, hostStateRevision: 0)), isFalse);
      expect(coordinator.recover(operation), isTrue);
      expect(coordinator.entryOperationId, '1:1:2');
      expect(coordinator.bindHandshake(operation, const UnityHostHandshake(
        entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: true, hostPresented: true, hostStateRevision: 0)), isFalse);
      expect(coordinator.bindHandshake(operation, const UnityHostHandshake(
        entryOperationId: '1:1:2', hostVisitToken: 8, canRelay: true, hostPresented: true, hostStateRevision: 0)), isTrue);
      coordinator.end();
    });
  });

  test('bridge.communication.early-host-state.waits-for-matching-handshake', () {
    fakeAsync((async) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => async.elapsed.inMilliseconds));
      final sent = <UnityHostStateEnvelope>[];
      final coordinator = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => async.elapsed.inMilliseconds, submit: (envelope) async {
          sent.add(envelope);
          return UnityHostSubmissionResult(hostVisitToken: envelope.hostVisitToken,
            availabilityRevision: envelope.availabilityRevision, attemptId: envelope.attemptId,
            status: UnityHostSubmissionStatus.queued);
        });
      bridge.beginVisit(const UnityDeviceVisit(sessionGeneration: 1, token: 1));
      final operation = bridge.currentOperation!;
      coordinator.begin(operation);
      coordinator.handleHostEvent(UnityHostEvent.fromMap({
        'type': 'hostState', 'entryOperationId': '1:1:1', 'hostVisitToken': 7, 'canRelay': true, 'hostPresented': true, 'hostStateRevision': 1,
      }));
      async.elapse(const Duration(seconds: 3));
      expect(sent, isEmpty);
      expect(coordinator.fault, isNull);
      expect(coordinator.bindHandshake(operation, const UnityHostHandshake(
        entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: false)), isTrue);
      async.flushMicrotasks();
      expect(sent, hasLength(1));
      expect(coordinator.relayDeadlineMs, 5000);
      coordinator.end();
    });
  });

  test('bridge.communication.old-host-events.cannot-affect-new-visit', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final attempts = <UnityHostStateEnvelope>[];
      final completions = <Completer<UnityHostSubmissionResult>>[];
      final coordinator = UnityCommunicationCoordinator(bridge: bridge, nowMs: () => time.elapsed.inMilliseconds,
        submit: (envelope) { attempts.add(envelope); final pending = Completer<UnityHostSubmissionResult>();
          completions.add(pending); return pending.future; });
      const first = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      const second = UnityDeviceVisit(sessionGeneration: 1, token: 2);
      bridge.beginVisit(first);
      final firstOperation = bridge.currentOperation!;
      coordinator.begin(firstOperation);
      coordinator.bindHandshake(firstOperation, const UnityHostHandshake(
        entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: true, hostPresented: true, hostStateRevision: 0));
      final old = attempts.single;
      coordinator.end();
      bridge.endVisit(first);
      bridge.beginVisit(second);
      final nextOperation = bridge.currentOperation!;
      coordinator.begin(nextOperation);
      coordinator.bindHandshake(nextOperation, const UnityHostHandshake(
        entryOperationId: '1:2:2', hostVisitToken: 8, canRelay: true, hostPresented: true, hostStateRevision: 0));
      coordinator.handleHostEvent(_event('hostState', old, ready: false));
      coordinator.handleHostEvent(_event('relayCompleted', old));
      expect(coordinator.fault, isNull);
      expect(coordinator.initialClosed, isFalse);
      completions.first.complete(UnityHostSubmissionResult(hostVisitToken: old.hostVisitToken,
        availabilityRevision: old.availabilityRevision, attemptId: old.attemptId,
        status: UnityHostSubmissionStatus.queued));
      time.flushMicrotasks();
      expect(attempts, hasLength(2));
      final next = attempts.last;
      coordinator.handleHostEvent(UnityHostEvent.fromMap({
        'type': 'relayCompleted', 'entryOperationId': '1:2:2', 'hostVisitToken': 8,
        'availabilityRevision': next.availabilityRevision, 'attemptId': next.attemptId,
        'closedSyncGeneration': next.closedSyncGeneration,
      }));
      expect(coordinator.initialClosed, isTrue);
      expect(bridge.visit?.token, second.token);
      coordinator.end();
      bridge.endVisit(second);
    });
  });

  test('bridge.communication.late-proof.cannot-beat-absolute-deadline', () {
    fakeAsync((async) {
      var clockMs = 0;
      final bridge = UnityDeviceBridge(clock: _Clock(() => clockMs));
      final attempts = <UnityHostStateEnvelope>[];
      final completions = <Completer<UnityHostSubmissionResult>>[];
      final coordinator = UnityCommunicationCoordinator(bridge: bridge, nowMs: () => clockMs,
        submit: (envelope) {
          attempts.add(envelope);
          final completion = Completer<UnityHostSubmissionResult>();
          completions.add(completion);
          return completion.future;
        });
      bridge.beginVisit(const UnityDeviceVisit(sessionGeneration: 1, token: 1));
      final operation = bridge.currentOperation!;
      coordinator.begin(operation);
      coordinator.bindHandshake(operation, const UnityHostHandshake(
        entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: true, hostPresented: true, hostStateRevision: 0));
      final envelope = attempts.single;
      completions.single.complete(UnityHostSubmissionResult(hostVisitToken: envelope.hostVisitToken,
        availabilityRevision: envelope.availabilityRevision, attemptId: envelope.attemptId,
        status: UnityHostSubmissionStatus.queued));
      async.flushMicrotasks();
      expect(coordinator.relayDeadlineMs, 2000);
      // Advance the monotonic clock without executing the scheduled timer.
      clockMs = 2000;
      coordinator.handleHostEvent(_event('relayCompleted', envelope));
      expect(coordinator.initialClosed, isFalse);
      expect(coordinator.fault, UnityCommunicationFault.relayUnknown);
      coordinator.end();
    });
  });
}
