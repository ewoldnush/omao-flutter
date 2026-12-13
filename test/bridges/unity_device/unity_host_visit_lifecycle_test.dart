import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/unity_communication_coordinator.dart';
import 'package:omao_app/bridges/unity_device/unity_device_bridge.dart';
import 'package:omao_app/bridges/unity_device/unity_host_visit_lifecycle.dart';
import 'package:omao_app/core/platform/unity_host_protocol.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/story/application/services/story_control_lease_coordinator.dart';

final class _Clock implements UnityDeviceClock {
  _Clock(this.now);
  final int Function() now;
  @override
  int get elapsedMilliseconds => now();
}

void main() {
  test('bridge.terminal.timeout.retains-slot-until-original-call-finishes', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final communication = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds,
        submit: (envelope) async => UnityHostSubmissionResult(hostVisitToken: envelope.hostVisitToken,
          availabilityRevision: envelope.availabilityRevision, attemptId: envelope.attemptId,
          status: UnityHostSubmissionStatus.queued));
      final terminal = Completer<UnityHostTerminalResult>();
      final calls = <String>[];
      final host = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (entry) async => UnityHostHandshake(entryOperationId: entry, hostVisitToken: 7, canRelay: false),
        show: (_) async {}, cancel: (_) async {},
        finish: (entry, {required notifyUnity, required reason}) {
          calls.add(entry);
          return terminal.future;
        });
      const old = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      const next = UnityDeviceVisit(sessionGeneration: 1, token: 2);
      expect(bridge.beginVisit(old), isTrue);
      expect(host.begin(old), isTrue);
      time.flushMicrotasks();
      expect(host.end(old, reason: 'flutter-story-route-exit'), isTrue);
      bridge.endVisit(old);
      time.elapse(const Duration(seconds: 2));
      time.flushMicrotasks();
      expect(host.terminalBusy, isTrue);
      expect(host.lastTerminalResult?.hostState, 'unknown');
      expect(calls, ['1:1:1']);
      expect(bridge.beginVisit(next), isTrue);
      expect(host.begin(next), isFalse);
      terminal.complete(const UnityHostTerminalResult(notification: 'unknown', hostState: 'ended'));
      time.flushMicrotasks();
      expect(host.terminalBusy, isFalse);
      expect(calls, ['1:1:1']);
      expect(host.begin(next), isTrue);
      host.end(next);
      bridge.endVisit(next);
      time.flushMicrotasks();
      host.dispose(); communication.dispose(); bridge.dispose();
    });
  });
  test('bridge.runtime-loss.requires-matching-entry-incarnation-and-token', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final communication = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds,
        submit: (envelope) async => UnityHostSubmissionResult(hostVisitToken: envelope.hostVisitToken,
          availabilityRevision: envelope.availabilityRevision, attemptId: envelope.attemptId,
          status: UnityHostSubmissionStatus.queued));
      final handshake = Completer<UnityHostHandshake>();
      final host = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (_) => handshake.future, handshakeAdmitted: (_, __) => handshake.future,
        show: (_) async {}, cancel: (_) async {});
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      final lost = <UnityDeviceVisit>[];
      host.setRuntimeLostObserver(lost.add);
      bridge.beginVisit(visit);
      host.begin(visit, admission: const UnityHostAdmissionEvidence(nativeIncarnation: 'native', admissionRevision: 1));
      void send(String entry, String incarnation, int token) => communication.handleHostEvent(UnityHostEvent.fromMap({
        'type': 'runtimeLost', 'entryOperationId': entry, 'nativeIncarnation': incarnation, 'hostVisitToken': token}));
      send('1:1:1', 'other', 7);
      send('1:1:1', 'native', 8);
      handshake.complete(const UnityHostHandshake(entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: false));
      time.flushMicrotasks();
      expect(lost, isEmpty);
      send('1:1:1', 'native', 7);
      expect(lost, [visit]);
      host.end(visit);
      bridge.endVisit(visit);
      send('1:1:1', 'native', 7);
      expect(lost, hasLength(1));
      host.dispose();
      communication.dispose();
      bridge.dispose();
    });
  });
  test('bridge.runtime-loss.before-handshake.retains-original-host-identity', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final communication = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds,
        submit: (envelope) async => UnityHostSubmissionResult(hostVisitToken: envelope.hostVisitToken,
          availabilityRevision: envelope.availabilityRevision, attemptId: envelope.attemptId,
          status: UnityHostSubmissionStatus.queued));
      final handshake = Completer<UnityHostHandshake>();
      final host = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (_) => handshake.future, handshakeAdmitted: (_, __) => handshake.future,
        show: (_) async {}, cancel: (_) async {});
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      final lost = <UnityDeviceVisit>[];
      host.setRuntimeLostObserver(lost.add);
      bridge.beginVisit(visit);
      host.begin(visit, admission: const UnityHostAdmissionEvidence(nativeIncarnation: 'native', admissionRevision: 1));
      communication.handleHostEvent(UnityHostEvent.fromMap({'type': 'runtimeLost', 'entryOperationId': '1:1:1',
        'nativeIncarnation': 'native', 'hostVisitToken': 7}));
      communication.handleHostEvent(UnityHostEvent.fromMap({'type': 'runtimeLost', 'entryOperationId': '1:1:1',
        'nativeIncarnation': 'native', 'hostVisitToken': 8}));
      expect(lost, isEmpty);
      handshake.complete(const UnityHostHandshake(entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: false));
      time.flushMicrotasks();
      expect(lost, [visit]);
      host.end(visit);
      bridge.endVisit(visit);
      host.dispose(); communication.dispose(); bridge.dispose();
    });
  });
  test('bridge.next-entry.expired-ack.late-result-keeps-new-recovery', () {
    fakeAsync((time) {
      var now = 0;
      final bridge = UnityDeviceBridge(clock: _Clock(() => now));
      final sent = <UnityHostStateEnvelope>[];
      final replies = <Completer<UnityHostSubmissionResult>>[];
      final communication = UnityCommunicationCoordinator(bridge: bridge, nowMs: () => now,
        submit: (envelope) {
          sent.add(envelope);
          final reply = Completer<UnityHostSubmissionResult>();
          replies.add(reply);
          return reply.future;
        });
      final host = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (id) async => UnityHostHandshake(entryOperationId: id, hostVisitToken: 7, canRelay: true, hostPresented: true, hostStateRevision: 0),
        show: (_) async {}, cancel: (_) async {});
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      host.begin(visit);
      time.flushMicrotasks();
      host.showVisit(visit);
      time.flushMicrotasks();
      final old = sent.first;
      now = 2000; // The original ACK timer has not been executed.
      expect(host.nextStory(visit), isTrue);
      final phase = communication.closedSyncGeneration;
      expect(communication.fault, UnityCommunicationFault.deliveryUnknown);
      expect(communication.pump.inFlightCount, 1);
      replies.first.complete(UnityHostSubmissionResult(hostVisitToken: old.hostVisitToken,
        availabilityRevision: old.availabilityRevision, attemptId: old.attemptId,
        status: UnityHostSubmissionStatus.queued));
      time.flushMicrotasks();
      expect(communication.closedSyncGeneration, phase);
      expect(communication.fault, UnityCommunicationFault.deliveryUnknown);
      expect(sent.length, greaterThan(1));
      final current = sent.last;
      replies.last.complete(UnityHostSubmissionResult(hostVisitToken: current.hostVisitToken,
        availabilityRevision: current.availabilityRevision, attemptId: current.attemptId,
        status: UnityHostSubmissionStatus.queued));
      time.flushMicrotasks();
      communication.handleHostEvent(UnityHostEvent.fromMap({
        'type': 'relayCompleted', 'entryOperationId': '1:1:1',
        'hostVisitToken': current.hostVisitToken, 'availabilityRevision': current.availabilityRevision,
        'attemptId': current.attemptId, 'closedSyncGeneration': current.closedSyncGeneration,
      }));
      expect(communication.fault, isNull);
      expect(communication.initialClosed, isTrue);
      host.end(visit);
      bridge.endVisit(visit);
    });
  });

  test('bridge.next-entry.deadline.settles-current-phase-before-advancing', () {
    for (final kind in ['startup', 'ack', 'relay']) {
      for (final delta in [-1, 0, 1]) {
        fakeAsync((time) {
          var now = 0;
          final bridge = UnityDeviceBridge(clock: _Clock(() => now));
          final handshakes = <String, Completer<UnityHostHandshake>>{};
          final communication = UnityCommunicationCoordinator(bridge: bridge, nowMs: () => now,
            submit: (envelope) {
              if (kind == 'ack') return Completer<UnityHostSubmissionResult>().future;
              return Future.value(UnityHostSubmissionResult(hostVisitToken: envelope.hostVisitToken,
                availabilityRevision: envelope.availabilityRevision, attemptId: envelope.attemptId,
                status: UnityHostSubmissionStatus.queued));
            });
          final host = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
            handshake: (id) => (handshakes[id] = Completer<UnityHostHandshake>()).future,
            show: (_) async {}, cancel: (_) async {});
          const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
          bridge.beginVisit(visit);
          host.begin(visit);
          if (kind != 'startup') {
            handshakes['1:1:1']!.complete(UnityHostHandshake(
              entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: kind == 'relay', hostPresented: kind == 'relay', hostStateRevision: 0));
            time.flushMicrotasks();
            if (kind == 'relay') {
              host.showVisit(visit);
              time.flushMicrotasks();
            }
          }
          final initial = communication.closedSyncGeneration;
          final oldOperation = bridge.currentOperation!;
          now = (kind == 'startup' ? 30000 : 2000) + delta;
          expect(host.nextStory(visit), isTrue, reason: '$kind / $delta');
          final nextOperation = bridge.currentOperation!;
          expect(nextOperation.entryGeneration, greaterThan(oldOperation.entryGeneration));
          expect(communication.closedSyncGeneration, delta < 0 ? initial : initial + 1,
            reason: '$kind / $delta');
          expect(communication.isRecovering, delta >= 0, reason: '$kind / $delta');
          expect(bridge.isCurrentOperation(oldOperation), isFalse);
          host.end(visit);
          bridge.endVisit(visit);
          time.flushMicrotasks();
        });
      }
    }
  });

  test('bridge.host.resync.ready-host-starts-original-relay-budget', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final sent = <UnityHostStateEnvelope>[];
      final communication = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds, submit: (envelope) async {
          sent.add(envelope);
          return UnityHostSubmissionResult(hostVisitToken: envelope.hostVisitToken,
            availabilityRevision: envelope.availabilityRevision, attemptId: envelope.attemptId,
            status: UnityHostSubmissionStatus.queued);
        });
      final host = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (id) async => UnityHostHandshake(entryOperationId: id, hostVisitToken: 7, canRelay: true, hostPresented: true, hostStateRevision: 0),
        show: (_) async {}, cancel: (_) async {});
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      host.begin(visit);
      time.flushMicrotasks();
      bool? shown;
      host.showVisit(visit).then((value) => shown = value);
      time.flushMicrotasks();
      expect(shown, isTrue);
      time.elapse(const Duration(seconds: 2));
      time.flushMicrotasks();
      expect(communication.fault, UnityCommunicationFault.relayUnknown);
      expect(bridge.requestResync(visit), isTrue);
      time.flushMicrotasks();
      expect(communication.relayDeadlineMs, 4000);
      final phase = communication.closedSyncGeneration;
      time.elapse(const Duration(seconds: 1));
      expect(bridge.requestResync(visit), isTrue);
      expect(communication.closedSyncGeneration, phase);
      expect(communication.relayDeadlineMs, 4000);
      final current = sent.last;
      communication.handleHostEvent(UnityHostEvent.fromMap({
        'type': 'relayCompleted', 'entryOperationId': '1:1:1',
        'hostVisitToken': current.hostVisitToken, 'availabilityRevision': current.availabilityRevision,
        'attemptId': current.attemptId, 'closedSyncGeneration': current.closedSyncGeneration,
      }));
      expect(communication.fault, isNull);
      expect(communication.initialClosed, isTrue);
      expect(bridge.playbackEnabled, isFalse);
      host.end(visit);
      bridge.endVisit(visit);
    });
  });

  test('bridge.host.resync.recovers-same-visit-after-closed-relay', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final sent = <UnityHostStateEnvelope>[];
      final communication = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds, submit: (envelope) async {
          sent.add(envelope);
          return UnityHostSubmissionResult(hostVisitToken: envelope.hostVisitToken,
            availabilityRevision: envelope.availabilityRevision, attemptId: envelope.attemptId,
            status: UnityHostSubmissionStatus.queued);
        });
      final host = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (id) async => UnityHostHandshake(entryOperationId: id, hostVisitToken: 7, canRelay: true, hostPresented: true, hostStateRevision: 0),
        show: (_) async {}, cancel: (_) async {});
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      var hostRevision = 0;
      UnityHostEvent hostState(bool ready) => UnityHostEvent.fromMap({
        'type': 'hostState', 'entryOperationId': '1:1:1', 'hostVisitToken': 7,
        'hostPresented': true, 'hostStateRevision': ++hostRevision, 'canRelay': ready,
      });
      UnityHostEvent proof(UnityHostStateEnvelope envelope) => UnityHostEvent.fromMap({
        'type': 'relayCompleted', 'entryOperationId': '1:1:1',
        'hostVisitToken': envelope.hostVisitToken, 'availabilityRevision': envelope.availabilityRevision,
        'attemptId': envelope.attemptId, 'closedSyncGeneration': envelope.closedSyncGeneration,
      });
      bridge.beginVisit(visit);
      host.begin(visit);
      time.flushMicrotasks();
      communication.handleHostEvent(proof(sent.last));
      bool? shown;
      host.showVisit(visit).then((value) => shown = value);
      time.flushMicrotasks();
      expect(shown, isTrue);
      communication.handleHostEvent(proof(sent.last));
      time.flushMicrotasks();
      final old = sent.last;
      communication.handleHostEvent(hostState(false));
      expect(communication.fault, UnityCommunicationFault.relayUnknown);
      expect(bridge.requestResync(visit), isTrue);
      final phase = communication.closedSyncGeneration;
      final deadline = bridge.startupDeadlineMs;
      expect(communication.fault, UnityCommunicationFault.relayUnknown);
      expect(bridge.requestResync(visit), isTrue);
      expect(communication.closedSyncGeneration, phase);
      expect(bridge.startupDeadlineMs, deadline);
      communication.handleHostEvent(proof(old));
      expect(communication.initialClosed, isFalse);
      communication.handleHostEvent(hostState(true));
      time.flushMicrotasks();
      expect(communication.fault, UnityCommunicationFault.relayUnknown);
      expect(communication.initialClosed, isFalse);
      final current = sent.last;
      expect(current.closedSyncGeneration, phase);
      communication.handleHostEvent(proof(current));
      expect(communication.initialClosed, isTrue);
      expect(communication.fault, isNull);
      expect(bridge.playbackEnabled, isFalse);
      expect(bridge.entryIntent, isFalse);
      communication.handleHostEvent(hostState(false));
      expect(communication.fault, UnityCommunicationFault.relayUnknown);
      final failedPhase = communication.closedSyncGeneration;
      communication.handleHostEvent(hostState(true));
      time.flushMicrotasks();
      final recoveredPhase = communication.closedSyncGeneration;
      expect(recoveredPhase, greaterThan(failedPhase));
      communication.handleHostEvent(hostState(true));
      expect(communication.closedSyncGeneration, recoveredPhase);
      communication.handleHostEvent(proof(sent.last));
      expect(communication.fault, isNull);
      expect(bridge.playbackEnabled, isFalse);
      host.end(visit);
      bridge.endVisit(visit);
    });
  });

  test('bridge.host.handshake-timeout.releases-original-lease-and-keeps-new-visit', () {
    fakeAsync((time) {
      final account = SessionLifecycle()..beginSession('account');
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds),
        isActiveSession: account.isActiveGeneration);
      final communication = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds,
        submit: (_) => Completer<UnityHostSubmissionResult>().future);
      final handshakes = <String, Completer<UnityHostHandshake>>{};
      final cancelled = <String>[];
      final host = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (id) => (handshakes[id] = Completer<UnityHostHandshake>()).future,
        show: (_) async {}, cancel: (id) async { cancelled.add(id); });
      final owner = StoryControlLeaseCoordinator(sessionLifecycle: account,
        enterStoryControl: () {}, exitStoryControl: () {}, onLeaseRegistered: (lease) {
          final visit = UnityDeviceVisit(sessionGeneration: lease.sessionGeneration, token: lease.token);
          bridge.beginVisit(visit);
          host.begin(visit);
        }, onLeaseReleased: (lease) {
          final visit = UnityDeviceVisit(sessionGeneration: lease.sessionGeneration, token: lease.token);
          bridge.endVisit(visit);
          host.end(visit);
        });
      StoryControlLease? first;
      owner.acquire().then((lease) => first = lease);
      time.flushMicrotasks();
      final original = first!;
      bool? shown;
      host.showVisit(UnityDeviceVisit(sessionGeneration: original.sessionGeneration, token: original.token))
        .then((value) {
          shown = value;
          if (!value) owner.release(original.token, reason: 'startup-failed');
        });
      time.elapse(const Duration(seconds: 30));
      time.flushMicrotasks();
      expect(shown, isFalse);
      expect(owner.currentLease, isNull);
      expect(bridge.visit, isNull);
      StoryControlLease? second;
      owner.acquire().then((lease) => second = lease);
      time.flushMicrotasks();
      handshakes['1:1:1']!.complete(const UnityHostHandshake(
        entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: false));
      time.flushMicrotasks();
      expect(owner.currentLease?.token, second!.token);
      expect(bridge.visit?.token, second!.token);
      expect(cancelled, isNot(contains('1:2:2')));
      owner.release(second!.token, reason: 'test');
      time.flushMicrotasks();
      unawaited(owner.dispose());
      account.dispose();
    });
  });

  test('bridge.host.display-timeout.releases-wait-after-host-ready', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final sent = <UnityHostStateEnvelope>[];
      final communication = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds, submit: (envelope) async {
          sent.add(envelope);
          return UnityHostSubmissionResult(hostVisitToken: envelope.hostVisitToken,
            availabilityRevision: envelope.availabilityRevision, attemptId: envelope.attemptId,
            status: UnityHostSubmissionStatus.queued);
        });
      final showing = Completer<void>();
      final cancelled = <String>[];
      final host = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (id) async => UnityHostHandshake(entryOperationId: id, hostVisitToken: 7, canRelay: false, hostPresented: false, hostStateRevision: 0),
        show: (_) => showing.future, cancel: (id) async { cancelled.add(id); });
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      host.begin(visit);
      time.flushMicrotasks();
      bool? result;
      host.showVisit(visit).then((value) => result = value);
      time.flushMicrotasks();
      communication.handleHostEvent(UnityHostEvent.fromMap({
        'type': 'hostState', 'entryOperationId': '1:1:1', 'hostVisitToken': 7,
        'hostPresented': true, 'hostStateRevision': 1, 'canRelay': true,
      }));
      final envelope = sent.last;
      communication.handleHostEvent(UnityHostEvent.fromMap({
        'type': 'relayCompleted', 'entryOperationId': '1:1:1',
        'hostVisitToken': envelope.hostVisitToken, 'availabilityRevision': envelope.availabilityRevision,
        'attemptId': envelope.attemptId, 'closedSyncGeneration': envelope.closedSyncGeneration,
      }));
      expect(bridge.shown, isTrue);
      expect(result, isNull);
      time.elapse(const Duration(seconds: 30));
      time.flushMicrotasks();
      expect(result, isFalse);
      expect(communication.fault, UnityCommunicationFault.startupUnknown);
      expect(cancelled, contains('1:1:1'));
      expect(bridge.shown, isTrue);
      showing.complete();
      time.flushMicrotasks();
      expect(bridge.shown, isTrue);
      host.end(visit);
      bridge.endVisit(visit);
    });
  });

  test('bridge.host.handshake.binds-while-show-pending', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final sent = <UnityHostStateEnvelope>[];
      final communication = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds,
        submit: (envelope) {
          sent.add(envelope);
          return Completer<UnityHostSubmissionResult>().future;
        });
      final showing = Completer<void>();
      final calls = <String>[];
      final lifecycle = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (id) async => UnityHostHandshake(entryOperationId: id, hostVisitToken: 7, canRelay: false),
        show: (id) { calls.add(id); return showing.future; }, cancel: (_) async {});
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      expect(lifecycle.begin(visit), isTrue);
      bool? shown;
      lifecycle.showVisit(visit).then((value) => shown = value);
      time.flushMicrotasks();
      expect(calls, ['1:1:1']);
      expect(showing.isCompleted, isFalse);
      expect(shown, isNull);
      expect(bridge.shown, isFalse);
      expect(sent.single.hostVisitToken, 7);
      expect(sent.single.canAcceptStart, isFalse);
      lifecycle.end(visit);
      bridge.endVisit(visit);
      communication.end();
    });
  });

  test('bridge.host.handshake-timeout.cancels-original-entry', () {
    fakeAsync((async) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => async.elapsed.inMilliseconds));
      final communication = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => async.elapsed.inMilliseconds,
        submit: (_) => Completer<UnityHostSubmissionResult>().future);
      final pending = Completer<UnityHostHandshake>();
      final cancelled = <String>[];
      final lifecycle = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (_) => pending.future, show: (_) async {},
        cancel: (id) async { cancelled.add(id); });
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      expect(lifecycle.begin(visit), isTrue);
      async.elapse(const Duration(seconds: 30));
      async.flushMicrotasks();
      expect(cancelled, ['1:1:1']);
      expect(communication.fault, UnityCommunicationFault.startupUnknown);
      expect(communication.pump.inFlightCount, 0);
      lifecycle.end(visit);
      bridge.endVisit(visit);
    });
  });

  test('bridge.host.recovery.replaces-unbound-handshake-identity', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds));
      final communication = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds,
        submit: (_) => Completer<UnityHostSubmissionResult>().future);
      final handshakes = <String, Completer<UnityHostHandshake>>{};
      final cancelled = <String>[];
      final shown = <String>[];
      final lifecycle = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (id) => (handshakes[id] = Completer<UnityHostHandshake>()).future,
        show: (id) async { shown.add(id); }, cancel: (id) async { cancelled.add(id); });
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      expect(lifecycle.begin(visit), isTrue);
      time.elapse(const Duration(seconds: 30));
      time.flushMicrotasks();
      expect(communication.fault, UnityCommunicationFault.startupUnknown);
      expect(lifecycle.recover(visit), isTrue);
      expect(handshakes.keys, ['1:1:1', '1:1:2']);
      handshakes['1:1:1']!.complete(const UnityHostHandshake(
        entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: false));
      time.flushMicrotasks();
      expect(communication.entryOperationId, '1:1:2');
      expect(cancelled, contains('1:1:1'));
      handshakes['1:1:2']!.complete(const UnityHostHandshake(
        entryOperationId: '1:1:2', hostVisitToken: 8, canRelay: false));
      time.flushMicrotasks();
      bool? didShow;
      lifecycle.showVisit(visit).then((value) => didShow = value);
      time.flushMicrotasks();
      expect(didShow, isTrue);
      expect(shown, ['1:1:2']);
      lifecycle.end(visit);
      bridge.endVisit(visit);
    });
  });

  test('bridge.host.late-show.checks-original-startup-deadline', () {
    fakeAsync((time) {
      var now = 0;
      final bridge = UnityDeviceBridge(clock: _Clock(() => now));
      final communication = UnityCommunicationCoordinator(bridge: bridge, nowMs: () => now,
        submit: (_) => Completer<UnityHostSubmissionResult>().future);
      final showing = Completer<void>();
      final cancelled = <String>[];
      final lifecycle = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (id) async => UnityHostHandshake(entryOperationId: id, hostVisitToken: 7, canRelay: false),
        show: (_) => showing.future, cancel: (id) async { cancelled.add(id); });
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      lifecycle.begin(visit);
      time.flushMicrotasks();
      bool? result;
      lifecycle.showVisit(visit).then((value) => result = value);
      time.flushMicrotasks();
      now = 30000; // Timer remains queued; the result must check the clock itself.
      showing.complete();
      time.flushMicrotasks();
      expect(result, isFalse);
      expect(bridge.shown, isFalse);
      expect(communication.fault, UnityCommunicationFault.startupUnknown);
      expect(cancelled, contains('1:1:1'));
      lifecycle.end(visit);
      bridge.endVisit(visit);
    });
  });

  test('bridge.host.inactive-account.rejects-handshake-before-session-event', () {
    fakeAsync((time) {
      var active = true;
      final bridge = UnityDeviceBridge(clock: _Clock(() => time.elapsed.inMilliseconds),
        isActiveSession: (_) => active);
      final communication = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds,
        submit: (_) => Completer<UnityHostSubmissionResult>().future);
      final handshake = Completer<UnityHostHandshake>();
      final cancelled = <String>[];
      final lifecycle = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (_) => handshake.future, show: (_) async {}, cancel: (id) async { cancelled.add(id); });
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      lifecycle.begin(visit);
      active = false;
      handshake.complete(const UnityHostHandshake(entryOperationId: '1:1:1', hostVisitToken: 7, canRelay: true, hostPresented: true, hostStateRevision: 0));
      time.flushMicrotasks();
      expect(communication.pump.inFlightCount, 0);
      expect(cancelled, ['1:1:1']);
      expect(bridge.shown, isFalse);
      lifecycle.end(visit);
      bridge.endVisit(visit);
    });
  });

  test('bridge.host.handshake-after-exit.cannot-bind-new-visit', () {
    fakeAsync((async) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => async.elapsed.inMilliseconds));
      final communication = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => async.elapsed.inMilliseconds,
        submit: (envelope) async => UnityHostSubmissionResult(hostVisitToken: envelope.hostVisitToken,
          availabilityRevision: envelope.availabilityRevision, attemptId: envelope.attemptId,
          status: UnityHostSubmissionStatus.queued));
      final handshakes = <String, Completer<UnityHostHandshake>>{};
      final cancelled = <String>[];
      final lifecycle = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (id) => (handshakes[id] = Completer<UnityHostHandshake>()).future,
        show: (_) async {}, cancel: (id) async { cancelled.add(id); });
      const first = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      const second = UnityDeviceVisit(sessionGeneration: 1, token: 2);
      bridge.beginVisit(first);
      expect(lifecycle.begin(first), isTrue);
      expect(lifecycle.end(first), isTrue);
      bridge.endVisit(first);
      async.flushMicrotasks();
      bridge.beginVisit(second);
      expect(lifecycle.begin(second), isTrue);
      handshakes['1:1:1']!.complete(const UnityHostHandshake(
        entryOperationId: '1:1:1', hostVisitToken: 10, canRelay: false));
      async.flushMicrotasks();
      expect(cancelled, ['1:1:1']);
      expect(bridge.visit?.token, 2);
      handshakes['1:2:2']!.complete(const UnityHostHandshake(
        entryOperationId: '1:2:2', hostVisitToken: 11, canRelay: false));
      async.flushMicrotasks();
      expect(communication.entryOperationId, '1:2:2');
      expect(lifecycle.end(first), isFalse);
      expect(bridge.visit?.token, 2);
      lifecycle.end(second);
      bridge.endVisit(second);
    });
  });

  test('bridge.host.show-after-exit.cancels-only-original-entry', () {
    fakeAsync((async) {
      final bridge = UnityDeviceBridge(clock: _Clock(() => async.elapsed.inMilliseconds));
      final communication = UnityCommunicationCoordinator(bridge: bridge,
        nowMs: () => async.elapsed.inMilliseconds,
        submit: (envelope) async => UnityHostSubmissionResult(hostVisitToken: envelope.hostVisitToken,
          availabilityRevision: envelope.availabilityRevision, attemptId: envelope.attemptId,
          status: UnityHostSubmissionStatus.queued));
      final showing = Completer<void>();
      final cancelled = <String>[];
      final lifecycle = UnityHostVisitLifecycle(bridge: bridge, communication: communication,
        handshake: (id) async => UnityHostHandshake(entryOperationId: id, hostVisitToken: 7, canRelay: false),
        show: (_) => showing.future, cancel: (id) async { cancelled.add(id); });
      const first = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      const second = UnityDeviceVisit(sessionGeneration: 1, token: 2);
      bridge.beginVisit(first);
      lifecycle.begin(first);
      async.flushMicrotasks();
      bool? shown;
      lifecycle.showVisit(first).then((value) => shown = value);
      async.flushMicrotasks();
      lifecycle.end(first);
      bridge.endVisit(first);
      async.flushMicrotasks();
      bridge.beginVisit(second);
      lifecycle.begin(second);
      async.flushMicrotasks();
      showing.complete();
      async.flushMicrotasks();
      expect(shown, isFalse);
      expect(cancelled.where((entry) => entry == '1:1:1'), hasLength(1));
      expect(bridge.visit?.token, 2);
      expect(bridge.shown, isFalse);
      lifecycle.end(second);
      bridge.endVisit(second);
    });
  });
}
