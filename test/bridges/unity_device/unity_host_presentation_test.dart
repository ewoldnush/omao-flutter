import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/unity_communication_coordinator.dart';
import 'package:omao_app/bridges/unity_device/unity_device_bridge.dart';
import 'package:omao_app/bridges/unity_device/unity_host_visit_lifecycle.dart';
import 'package:omao_app/core/platform/unity_host_protocol.dart';

class _Clock implements UnityDeviceClock {
  _Clock(this.read);
  final int Function() read;
  @override
  int get elapsedMilliseconds => read();
}

UnityHostEvent _state({
  required int revision,
  required bool presented,
  required bool canRelay,
  int token = 7,
  String entry = '1:1:1',
}) => UnityHostEvent.fromMap({
  'type': 'hostState',
  'entryOperationId': entry,
  'hostVisitToken': token,
  'hostPresented': presented,
  'hostStateRevision': revision,
  'canRelay': canRelay,
});

void main() {
  test('bridge.host-presentation.early-event-beats-older-snapshot', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(
        clock: _Clock(() => time.elapsed.inMilliseconds),
      );
      final pending = Completer<UnityHostHandshake>();
      final communication = UnityCommunicationCoordinator(
        bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds,
        submit:
            (e) async => UnityHostSubmissionResult(
              hostVisitToken: e.hostVisitToken,
              availabilityRevision: e.availabilityRevision,
              attemptId: e.attemptId,
              status: UnityHostSubmissionStatus.queued,
            ),
      );
      final host = UnityHostVisitLifecycle(
        bridge: bridge,
        communication: communication,
        handshake: (_) => pending.future,
        show: (_) async {},
        cancel: (_) async {},
      );
      final changes = <bool>[];
      host.setPresentationObserver((_, value) => changes.add(value));
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      expect(bridge.beginVisit(visit), isTrue);
      expect(host.begin(visit), isTrue);
      communication.handleHostEvent(
        _state(revision: 2, presented: true, canRelay: false),
      );
      communication.handleHostEvent(
        _state(revision: 99, presented: true, canRelay: true, token: 8),
      );
      expect(bridge.shown, isFalse);
      pending.complete(
        const UnityHostHandshake(
          entryOperationId: '1:1:1',
          hostVisitToken: 7,
          hostPresented: false,
          hostStateRevision: 1,
          canRelay: false,
        ),
      );
      time.flushMicrotasks();
      expect(changes, [true]);
      expect(bridge.shown, isTrue);
      expect(communication.hostPresented, isTrue);
      expect(communication.bridgeReady, isFalse);
      communication.handleHostEvent(
        _state(revision: 3, presented: false, canRelay: false),
      );
      communication.handleHostEvent(
        _state(revision: 2, presented: true, canRelay: true),
      );
      expect(changes, [true, false]);
      expect(communication.hostPresented, isFalse);
      expect(communication.bridgeReady, isFalse);
      host.end(visit);
      bridge.endVisit(visit);
      host.dispose();
    });
  });

  test('bridge.host-presentation.relay-does-not-imply-readiness', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(
        clock: _Clock(() => time.elapsed.inMilliseconds),
      );
      final sent = <UnityHostStateEnvelope>[];
      final communication = UnityCommunicationCoordinator(
        bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds,
        submit: (e) async {
          sent.add(e);
          return UnityHostSubmissionResult(
            hostVisitToken: e.hostVisitToken,
            availabilityRevision: e.availabilityRevision,
            attemptId: e.attemptId,
            status: UnityHostSubmissionStatus.queued,
          );
        },
      );
      final host = UnityHostVisitLifecycle(
        bridge: bridge,
        communication: communication,
        handshake:
            (_) async => const UnityHostHandshake(
              entryOperationId: '1:1:1',
              hostVisitToken: 7,
              canRelay: false,
              hostPresented: false,
              hostStateRevision: 1,
            ),
        show: (_) async {},
        cancel: (_) async {},
      );
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      host.begin(visit);
      time.flushMicrotasks();
      final target = sent.last;
      communication.handleHostEvent(
        UnityHostEvent.fromMap({
          'type': 'relayCompleted',
          'entryOperationId': '1:1:1',
          'hostVisitToken': 7,
          'availabilityRevision': target.availabilityRevision,
          'attemptId': target.attemptId,
          'closedSyncGeneration': target.closedSyncGeneration,
        }),
      );
      expect(communication.bridgeReady, isFalse);
      expect(communication.initialClosed, isFalse);
      communication.handleHostEvent(
        _state(revision: 2, presented: true, canRelay: true),
      );
      expect(communication.bridgeReady, isTrue);
      expect(communication.initialClosed, isTrue);
      host.end(visit);
      bridge.endVisit(visit);
      host.dispose();
      communication.dispose();
    });
  });

  test('bridge.host-presentation.optimistic-ready-is-not-evidence', () {
    fakeAsync((time) {
      final bridge = UnityDeviceBridge(
        clock: _Clock(() => time.elapsed.inMilliseconds),
      );
      final communication = UnityCommunicationCoordinator(
        bridge: bridge,
        nowMs: () => time.elapsed.inMilliseconds,
        submit:
            (e) async => UnityHostSubmissionResult(
              hostVisitToken: e.hostVisitToken,
              availabilityRevision: e.availabilityRevision,
              attemptId: e.attemptId,
              status: UnityHostSubmissionStatus.queued,
            ),
      );
      final host = UnityHostVisitLifecycle(
        bridge: bridge,
        communication: communication,
        handshake:
            (_) async => const UnityHostHandshake(
              entryOperationId: '1:1:1',
              hostVisitToken: 7,
              canRelay: true,
            ),
        show: (_) async {},
        cancel: (_) async {},
      );
      const visit = UnityDeviceVisit(sessionGeneration: 1, token: 1);
      bridge.beginVisit(visit);
      host.begin(visit);
      time.flushMicrotasks();
      communication.handleHostEvent(
        UnityHostEvent.fromMap({
          'type': 'hostState',
          'entryOperationId': '1:1:1',
          'hostVisitToken': 7,
          'canRelay': true,
        }),
      );
      expect(bridge.shown, isFalse);
      expect(communication.hostPresented, isFalse);
      expect(communication.bridgeReady, isFalse);
      communication.handleHostEvent(
        _state(revision: 1, presented: false, canRelay: true),
      );
      expect(communication.bridgeReady, isFalse);
      communication.handleHostEvent(
        _state(revision: 2, presented: true, canRelay: true, token: 8),
      );
      expect(bridge.shown, isFalse);
      communication.handleHostEvent(
        _state(revision: 2, presented: true, canRelay: true),
      );
      expect(bridge.shown, isTrue);
      expect(communication.bridgeReady, isTrue);
      host.end(visit);
      bridge.endVisit(visit);
      host.dispose();
    });
  });
}
