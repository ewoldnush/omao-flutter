import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/unity_availability_send_pump.dart';
import 'package:omao_app/bridges/unity_device/unity_device_availability_publisher.dart';
import 'package:omao_app/core/platform/unity_host_protocol.dart';

void main() {
  test('bridge.availability.expired-attempt.stale-timer-keeps-recovery', () {
    fakeAsync((time) {
      var now = 0;
      final events = <void Function()>[];
      final faults = <UnityHostStateEnvelope>[];
      final envelopes = <UnityHostStateEnvelope>[];
      final completions = <Completer<UnityHostSubmissionResult>>[];
      final publisher = UnityDeviceAvailabilityPublisher();
      final pump = UnityAvailabilitySendPump(publisher: publisher, nowMs: () => now,
        dispatch: events.add, onDeliveryUnknown: faults.add, submit: (envelope) {
          envelopes.add(envelope);
          final completion = Completer<UnityHostSubmissionResult>();
          completions.add(completion);
          return completion.future;
        });
      publisher.record(sessionGeneration: 1, visitToken: 1, playbackGeneration: 1,
        connected: true, enabled: true, gateGeneration: 1, canAcceptStart: true,
        reason: UnityAvailabilityReason.playback);
      pump.bindHost(sessionGeneration: 1, visitToken: 1, hostVisitToken: 4, closedSyncGeneration: 1);
      time.elapse(const Duration(seconds: 2)); // Timer callback is queued, not reduced.
      now = 2000;
      pump.settleDueAttempts();
      expect(faults, hasLength(1));
      pump.recover(closedSyncGeneration: 2);
      final old = envelopes.single;
      completions.single.complete(UnityHostSubmissionResult(hostVisitToken: old.hostVisitToken,
        availabilityRevision: old.availabilityRevision, attemptId: old.attemptId,
        status: UnityHostSubmissionStatus.queued));
      time.flushMicrotasks();
      events.removeLast()();
      expect(envelopes, hasLength(2));
      events.removeAt(0)();
      expect(faults, hasLength(1));
      expect(pump.faulted, isFalse);
      expect(pump.inFlightCount, 1);
    });
  });

  test('bridge.availability.stale-ack-timer.ignores-completed-attempt', () {
    fakeAsync((time) {
      var now = 0;
      final events = <void Function()>[];
      final faults = <UnityHostStateEnvelope>[];
      final publisher = UnityDeviceAvailabilityPublisher();
      final completion = Completer<UnityHostSubmissionResult>();
      late UnityHostStateEnvelope sent;
      final pump = UnityAvailabilitySendPump(publisher: publisher,
        nowMs: () => now, dispatch: events.add, onDeliveryUnknown: faults.add,
        submit: (envelope) { sent = envelope; return completion.future; });
      publisher.record(sessionGeneration: 1, visitToken: 1, playbackGeneration: 1,
        connected: true, enabled: true, gateGeneration: 1, canAcceptStart: true,
        reason: UnityAvailabilityReason.playback);
      pump.bindHost(sessionGeneration: 1, visitToken: 1, hostVisitToken: 4, closedSyncGeneration: 1);
      time.elapse(const Duration(seconds: 2));
      completion.complete(UnityHostSubmissionResult(hostVisitToken: sent.hostVisitToken,
        availabilityRevision: sent.availabilityRevision, attemptId: sent.attemptId,
        status: UnityHostSubmissionStatus.queued));
      time.flushMicrotasks();
      expect(events, hasLength(2));
      events.removeLast()();
      now = 2000;
      events.removeAt(0)();
      expect(faults, isEmpty);
      expect(pump.inFlightCount, 0);
    });
  });

  test('bridge.availability.slots.bound-pending-and-preserve-timeout', () {
    fakeAsync((async) {
      final publisher = UnityDeviceAvailabilityPublisher();
      final envelopes = <UnityHostStateEnvelope>[];
      final completions = <Completer<UnityHostSubmissionResult>>[];
      final faults = <UnityHostStateEnvelope>[];
      final pump = UnityAvailabilitySendPump(publisher: publisher,
        nowMs: () => async.elapsed.inMilliseconds, onDeliveryUnknown: faults.add,
        submit: (envelope) {
          envelopes.add(envelope);
          final completer = Completer<UnityHostSubmissionResult>();
          completions.add(completer);
          return completer.future;
        });
      void record(int generation, {bool enabled = true, bool close = false}) => publisher.record(
        sessionGeneration: 1, visitToken: 1, playbackGeneration: enabled ? 1 : null,
        connected: true, enabled: enabled, gateGeneration: generation, canAcceptStart: !close,
        reason: close ? UnityAvailabilityReason.forcedClose : UnityAvailabilityReason.playback);
      record(1);
      expect(pump.inFlightCount, 0);
      pump.bindHost(sessionGeneration: 1, visitToken: 1, hostVisitToken: 4, closedSyncGeneration: 1);
      expect(pump.inFlightCount, 1);
      for (var i = 2; i < 102; i++) { record(i); }
      expect(envelopes, hasLength(1));
      expect(pump.hasPending, isTrue);
      record(102, enabled: false, close: true);
      expect(envelopes, hasLength(2));
      expect(envelopes.last.enabled, isFalse);
      record(103, enabled: false, close: true);
      expect(envelopes, hasLength(2));
      expect(pump.inFlightCount, 2);
      async.elapse(const Duration(seconds: 2));
      expect(faults, hasLength(2));
      expect(pump.inFlightCount, 2);
      expect(pump.faulted, isTrue);
      for (var i = 0; i < 2; i++) {
        final e = envelopes[i];
        completions[i].complete(UnityHostSubmissionResult(hostVisitToken: e.hostVisitToken,
          availabilityRevision: e.availabilityRevision, attemptId: e.attemptId,
          status: UnityHostSubmissionStatus.queued));
      }
      async.flushMicrotasks();
      expect(pump.inFlightCount, 0);
      expect(envelopes, hasLength(2));
      expect(publisher.lastQueued, isNull);
      pump.recover(closedSyncGeneration: 2);
      expect(envelopes, hasLength(3));
      expect(envelopes.last.availabilityRevision, publisher.latest!.availabilityRevision);
      expect(envelopes.last.closedSyncGeneration, 2);
      final last = envelopes.last;
      completions.last.complete(UnityHostSubmissionResult(hostVisitToken: last.hostVisitToken,
        availabilityRevision: last.availabilityRevision, attemptId: last.attemptId,
        status: UnityHostSubmissionStatus.queued));
      async.flushMicrotasks();
      expect(pump.inFlightCount, 0);
      expect(publisher.lastQueued, same(publisher.latest));
    });
  });

  test('bridge.availability.failure.waits-for-explicit-recovery', () {
    fakeAsync((async) {
      final publisher = UnityDeviceAvailabilityPublisher();
      final attempts = <UnityHostStateEnvelope>[];
      final completions = <Completer<UnityHostSubmissionResult>>[];
      final pump = UnityAvailabilitySendPump(publisher: publisher,
        nowMs: () => async.elapsed.inMilliseconds, onDeliveryUnknown: (_) {}, submit: (envelope) {
          attempts.add(envelope);
          final completer = Completer<UnityHostSubmissionResult>();
          completions.add(completer);
          return completer.future;
        });
      publisher.record(sessionGeneration: 1, visitToken: 1, playbackGeneration: 1,
        connected: true, enabled: true, gateGeneration: 1, canAcceptStart: true,
        reason: UnityAvailabilityReason.playback);
      pump.bindHost(sessionGeneration: 1, visitToken: 1, hostVisitToken: 3, closedSyncGeneration: 1);
      completions.single.completeError(StateError('transport failure'));
      async.flushMicrotasks();
      expect(pump.faulted, isTrue);
      expect(attempts, hasLength(1));
      expect(pump.hasPending, isTrue);
      pump.recover(closedSyncGeneration: 2);
      expect(attempts, hasLength(2));
      final envelope = attempts.last;
      completions.last.complete(UnityHostSubmissionResult(hostVisitToken: envelope.hostVisitToken,
        availabilityRevision: envelope.availabilityRevision, attemptId: envelope.attemptId,
        status: UnityHostSubmissionStatus.queued));
      async.flushMicrotasks();
      expect(pump.inFlightCount, 0);
    });
  });

  test('bridge.availability.visit-change.retains-original-slots', () {
    fakeAsync((async) {
      final publisher = UnityDeviceAvailabilityPublisher();
      final envelopes = <UnityHostStateEnvelope>[];
      final completions = <Completer<UnityHostSubmissionResult>>[];
      final pump = UnityAvailabilitySendPump(publisher: publisher,
        nowMs: () => async.elapsed.inMilliseconds, onDeliveryUnknown: (_) {}, submit: (envelope) {
          envelopes.add(envelope);
          final completer = Completer<UnityHostSubmissionResult>();
          completions.add(completer);
          return completer.future;
        });
      void record(int visit) => publisher.record(sessionGeneration: 1, visitToken: visit,
        playbackGeneration: 1, connected: true, enabled: true, gateGeneration: visit,
        canAcceptStart: true, reason: UnityAvailabilityReason.playback);
      record(1);
      pump.bindHost(sessionGeneration: 1, visitToken: 1, hostVisitToken: 10, closedSyncGeneration: 1);
      pump.unbindHost();
      record(2);
      pump.bindHost(sessionGeneration: 1, visitToken: 2, hostVisitToken: 11, closedSyncGeneration: 1);
      expect(pump.inFlightCount, 1);
      expect(envelopes, hasLength(1));
      final old = envelopes.first;
      completions.first.complete(UnityHostSubmissionResult(hostVisitToken: old.hostVisitToken,
        availabilityRevision: old.availabilityRevision, attemptId: old.attemptId,
        status: UnityHostSubmissionStatus.queued));
      async.flushMicrotasks();
      expect(envelopes, hasLength(2));
      expect(envelopes.last.hostVisitToken, 11);
      expect(envelopes.last.availabilityRevision, publisher.latest!.availabilityRevision);
      final current = envelopes.last;
      completions.last.complete(UnityHostSubmissionResult(hostVisitToken: current.hostVisitToken,
        availabilityRevision: current.availabilityRevision, attemptId: current.attemptId,
        status: UnityHostSubmissionStatus.queued));
      async.flushMicrotasks();
      expect(pump.inFlightCount, 0);
    });
  });
}
