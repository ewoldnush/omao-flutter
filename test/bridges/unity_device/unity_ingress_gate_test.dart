import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/unity_ingress_gate.dart';

void main() {
  test('bridge.ingress.closed-evidence.stays-rejected', () {
    final gate =
        UnityIngressGate()..begin(entryOperationId: 'one', deadlineMs: 30);
    expect(
      gate.bindHost(entryOperationId: 'one', hostVisitToken: 1, nowMs: 0),
      isTrue,
    );
    gate.update(
      canAcceptStart: true,
      closedSyncGeneration: 1,
      minimumRelayRevision: 1,
    );
    final evidence = UnityIngressEvidence(
      hostVisitToken: 1,
      gateGeneration: gate.gateGeneration,
      allowedAtIngress: false,
      closedSyncGeneration: 1,
      relayedRevision: 1,
    );
    expect(gate.permits(evidence), isFalse);
    expect(gate.permits(null), isFalse);
  });

  test('bridge.ingress.old-generation.stays-rejected', () {
    final gate =
        UnityIngressGate()..begin(entryOperationId: 'one', deadlineMs: 30);
    gate.bindHost(entryOperationId: 'one', hostVisitToken: 1, nowMs: 0);
    gate.update(
      canAcceptStart: true,
      closedSyncGeneration: 1,
      minimumRelayRevision: 1,
    );
    final evidence = UnityIngressEvidence(
      hostVisitToken: 1,
      gateGeneration: gate.gateGeneration,
      allowedAtIngress: true,
      closedSyncGeneration: 1,
      relayedRevision: 1,
    );
    expect(gate.permits(evidence), isTrue);
    gate.update(
      canAcceptStart: false,
      closedSyncGeneration: 1,
      minimumRelayRevision: 1,
    );
    gate.update(
      canAcceptStart: true,
      closedSyncGeneration: 1,
      minimumRelayRevision: 1,
    );
    expect(gate.permits(evidence), isFalse);
  });

  test('bridge.ingress.stale-relay.is-rejected', () {
    final gate =
        UnityIngressGate()..begin(entryOperationId: 'one', deadlineMs: 30);
    gate.bindHost(entryOperationId: 'one', hostVisitToken: 1, nowMs: 0);
    gate.update(
      canAcceptStart: true,
      closedSyncGeneration: 2,
      minimumRelayRevision: 8,
    );
    UnityIngressEvidence evidence(int revision) => UnityIngressEvidence(
      hostVisitToken: 1,
      gateGeneration: gate.gateGeneration,
      allowedAtIngress: true,
      closedSyncGeneration: 2,
      relayedRevision: revision,
    );
    expect(gate.permits(evidence(7)), isFalse);
    expect(gate.permits(evidence(8)), isTrue);
    expect(gate.permits(evidence(9)), isTrue);
    expect(
      () => gate.update(
        canAcceptStart: true,
        closedSyncGeneration: 2,
        minimumRelayRevision: 7,
      ),
      throwsArgumentError,
    );
  });

  test('bridge.handshake.stale-result.cannot-bind', () {
    final gate =
        UnityIngressGate()..begin(entryOperationId: 'old', deadlineMs: 30);
    gate.begin(entryOperationId: 'new', deadlineMs: 60);
    expect(
      gate.bindHost(entryOperationId: 'old', hostVisitToken: 1, nowMs: 10),
      isFalse,
    );
    expect(
      gate.bindHost(entryOperationId: 'new', hostVisitToken: 2, nowMs: 60),
      isFalse,
    );
    expect(gate.hostVisitToken, isNull);
  });
}
