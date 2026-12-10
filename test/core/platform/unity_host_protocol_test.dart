import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/platform/unity_host_protocol.dart';

void main() {
  UnityHostStateEnvelope envelope() => UnityHostStateEnvelope(
    hostVisitToken: 3,
    availabilityRevision: 4,
    attemptId: 5,
    closedSyncGeneration: 6,
    gateGeneration: 7,
    canAcceptStart: false,
    connected: true,
    enabled: false,
  );

  test('core.unity-host.entry.rejects-invalid-identity', () {
    expect(() => UnityHostEntryRequest(' '), throwsFormatException);
    expect(UnityHostEntryRequest('1:2:3').toMap(), {'entryOperationId': '1:2:3'});
    expect(
      () => UnityHostHandshake.fromMap(
        {'entryOperationId': 'old', 'hostVisitToken': 1, 'canRelay': true},
        expectedEntryOperationId: 'new',
      ),
      throwsFormatException,
    );
    expect(
      () => UnityHostHandshake.fromMap(
        {'entryOperationId': 'new', 'hostVisitToken': -1, 'canRelay': true},
        expectedEntryOperationId: 'new',
      ),
      throwsFormatException,
    );
  });

  test('core.unity-host.state.preserves-unity-payloads', () {
    final value = envelope().toMap();
    expect(value['hostVisitToken'], 3);
    expect(value['gateGeneration'], 7);
    expect(value['bluetoothState'], {
      'type': 'bluetoothState',
      'data': {'connected': true, 'deviceModel': null},
    });
    expect(value['bluetoothToggle'], {
      'type': 'bluetoothToggle',
      'data': {'enabled': false},
    });
    expect(() => UnityHostStateEnvelope(
      hostVisitToken: 1,
      availabilityRevision: -1,
      attemptId: 1,
      closedSyncGeneration: 1,
      gateGeneration: 1,
      canAcceptStart: false,
      connected: false,
      enabled: false,
    ), throwsFormatException);
  });

  test('core.unity-host.receipt.checks-submission-identity', () {
    final reply = <String, Object>{
      'hostVisitToken': 3,
      'availabilityRevision': 4,
      'attemptId': 5,
      'status': 'queued',
    };
    expect(UnityHostSubmissionResult.fromMap(reply, expected: envelope()).status,
        UnityHostSubmissionStatus.queued);
    reply['attemptId'] = 6;
    expect(() => UnityHostSubmissionResult.fromMap(reply, expected: envelope()),
        throwsFormatException);
    reply['attemptId'] = 5;
    reply['status'] = 'unknown';
    expect(() => UnityHostSubmissionResult.fromMap(reply, expected: envelope()),
        throwsFormatException);
  });

  test('core.unity-host.event.requires-correlated-fields', () {
    final host = UnityHostEvent.fromMap({
      'type': 'hostState',
      'entryOperationId': '1:2:3',
      'hostVisitToken': 3,
      'canRelay': true,
    });
    expect(host.canRelay, isTrue);
    final relay = UnityHostEvent.fromMap({
      'type': 'relayCompleted',
      'entryOperationId': '1:2:3',
      'hostVisitToken': 3,
      'availabilityRevision': 4,
      'attemptId': 5,
      'closedSyncGeneration': 6,
    });
    expect(relay.closedSyncGeneration, 6);
    expect(() => UnityHostEvent.fromMap({
      'type': 'relayCompleted',
      'entryOperationId': '1:2:3',
      'hostVisitToken': 3,
    }), throwsFormatException);
  });
}
