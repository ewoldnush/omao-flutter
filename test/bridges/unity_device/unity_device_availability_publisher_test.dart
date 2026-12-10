import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/unity_device_availability_publisher.dart';
import 'package:omao_app/core/platform/unity_host_protocol.dart';
import 'package:omao_app/core/platform/unity_message.dart';

void main() {
  test('bridge.availability.projection.keeps-latest-and-orders-payloads', () {
    final publisher = UnityDeviceAvailabilityPublisher();
    void record({required bool enabled, required UnityAvailabilityReason reason,
        bool publish = true, bool force = false}) => publisher.record(
      sessionGeneration: 1, visitToken: 2, playbackGeneration: enabled ? 1 : null,
      connected: true, enabled: enabled, gateGeneration: 3, canAcceptStart: true,
      reason: reason, requestPublish: publish, force: force,
    );
    record(enabled: true, reason: UnityAvailabilityReason.playback);
    final open = publisher.latest!;
    expect(open.messages.map((message) => message.type), [
      FlutterToUnityMessages.bluetoothState, FlutterToUnityMessages.bluetoothToggle,
    ]);
    expect(open.messages.first.data, {'connected': true, 'deviceModel': null});
    expect(open.messages.last.data, {'enabled': true});
    final envelope = open.envelope(hostVisitToken: 4, attemptId: 5, closedSyncGeneration: 6);
    record(enabled: false, reason: UnityAvailabilityReason.ordinaryPlayback, publish: false);
    final closed = publisher.latest!;
    expect(closed.availabilityRevision, greaterThan(open.availabilityRevision));
    expect(closed.publishRequested, isFalse);
    expect(publisher.publishPending, isTrue);
    expect(closed.messages.map((message) => message.type), [
      FlutterToUnityMessages.bluetoothToggle, FlutterToUnityMessages.bluetoothState,
    ]);
    expect(publisher.markQueued(open, envelope, UnityHostSubmissionResult(
      hostVisitToken: 4, availabilityRevision: open.availabilityRevision, attemptId: 5,
      status: UnityHostSubmissionStatus.queued)), isFalse);
    final latestEnvelope = closed.envelope(hostVisitToken: 4, attemptId: 6, closedSyncGeneration: 6);
    expect(publisher.markQueued(closed, latestEnvelope, UnityHostSubmissionResult(
      hostVisitToken: 4, availabilityRevision: closed.availabilityRevision, attemptId: 6,
      status: UnityHostSubmissionStatus.dropped)), isFalse);
    expect(publisher.markQueued(closed, latestEnvelope, UnityHostSubmissionResult(
      hostVisitToken: 4, availabilityRevision: closed.availabilityRevision, attemptId: 6,
      status: UnityHostSubmissionStatus.queued)), isTrue);
    expect(publisher.publishPending, isFalse);
    record(enabled: false, reason: UnityAvailabilityReason.resync, force: true);
    expect(publisher.latest!.availabilityRevision, greaterThan(closed.availabilityRevision));
    expect(publisher.latest!.reason, UnityAvailabilityReason.resync);
    expect(publisher.publishPending, isTrue);
  });

  test('bridge.availability.invalid-projection.rejects-open-without-ready', () {
    final publisher = UnityDeviceAvailabilityPublisher();
    expect(() => publisher.record(sessionGeneration: 1, visitToken: 1,
      playbackGeneration: 1, connected: false, enabled: true, gateGeneration: 1,
      canAcceptStart: false, reason: UnityAvailabilityReason.playback), throwsStateError);
    expect(publisher.latest, isNull);
  });
}
