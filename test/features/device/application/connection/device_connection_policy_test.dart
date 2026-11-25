import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/connection/device_connection_orchestrator.dart';
import 'package:omao_app/features/device/application/connection/device_connection_policy.dart';

void main() {
  const policy = DeviceConnectionPolicy(
    maxActiveConnectionsByProduct: <OmaoProductId, int>{
      OmaoProductId.omaoOne: 1,
      OmaoProductId.omaoMio: 1,
    },
  );

  test('device.connection-policy.empty-candidates.keeps-discovering', () {
    final decision = policy.evaluateDiscovery(
      const DeviceDiscoveryPolicyInput(
        discoverySessionId: 1,
        candidates: <DeviceDiscoveryCandidate>[],
        scanEnded: false,
      ),
    );

    expect(decision, isA<KeepDiscovering>());
    expect((decision as KeepDiscovering).candidates, isEmpty);
    expect(policy.autoConnectDelay, const Duration(seconds: 2));
  });

  test('device.connection-policy.completed-empty-candidates-completes', () {
    final decision = policy.evaluateDiscovery(
      const DeviceDiscoveryPolicyInput(
        discoverySessionId: 1,
        candidates: <DeviceDiscoveryCandidate>[],
        scanEnded: true,
      ),
    );

    expect(
      decision,
      isA<CompleteDiscovery>().having(
        (value) => value.reason,
        'reason',
        DeviceDiscoveryCompletionReason.noCandidates,
      ),
    );
  });

  test(
    'device.connection-policy.admission.prioritizes-unconfirmed-identity',
    () {
      final decision = policy.evaluateAdmission(
        _admissionInput(
          productIntent: OmaoProductId.omaoMio,
          identity: const ConfirmedDeviceIdentity(isConfirmed: false),
          active: const <String>{'other-device'},
        ),
      );

      expect(
        decision,
        isA<RejectConnection>().having(
          (value) => value.failure,
          'failure',
          DeviceConnectionOperationFailure.identityUnconfirmed,
        ),
      );
    },
  );

  test('device.connection-policy.admission.rejects-incomplete-identity', () {
    final missingLogicalDeviceId = policy.evaluateAdmission(
      _admissionInput(
        identity: const ConfirmedDeviceIdentity(
          isConfirmed: true,
          product: OmaoProductId.omaoOne,
        ),
      ),
    );
    final missingProduct = policy.evaluateAdmission(
      _admissionInput(
        identity: const ConfirmedDeviceIdentity(
          isConfirmed: true,
          logicalDeviceId: 'device',
        ),
      ),
    );

    expect(
      missingLogicalDeviceId,
      isA<RejectConnection>().having(
        (value) => value.failure,
        'failure',
        DeviceConnectionOperationFailure.identityUnconfirmed,
      ),
    );
    expect(
      missingProduct,
      isA<RejectConnection>().having(
        (value) => value.failure,
        'failure',
        DeviceConnectionOperationFailure.identityUnconfirmed,
      ),
    );
  });

  test('device.connection-policy.admission.prioritizes-product-mismatch', () {
    final decision = policy.evaluateAdmission(
      _admissionInput(
        productIntent: OmaoProductId.omaoMio,
        identity: const ConfirmedDeviceIdentity(
          isConfirmed: true,
          logicalDeviceId: 'one-device',
          product: OmaoProductId.omaoOne,
        ),
        active: const <String>{'other-device'},
      ),
    );

    expect(
      decision,
      isA<RejectConnection>().having(
        (value) => value.failure,
        'failure',
        DeviceConnectionOperationFailure.productMismatch,
      ),
    );
  });

  test('device.connection-policy.admission.enforces-other-device-limit', () {
    final rejected = policy.evaluateAdmission(
      _admissionInput(
        identity: const ConfirmedDeviceIdentity(
          isConfirmed: true,
          logicalDeviceId: 'new-device',
          product: OmaoProductId.omaoOne,
        ),
        active: const <String>{'existing-device'},
      ),
    );
    final acceptedReconnect = policy.evaluateAdmission(
      _admissionInput(
        identity: const ConfirmedDeviceIdentity(
          isConfirmed: true,
          logicalDeviceId: 'existing-device',
          product: OmaoProductId.omaoOne,
        ),
        active: const <String>{'existing-device'},
      ),
    );

    expect(
      rejected,
      isA<RejectConnection>().having(
        (value) => value.failure,
        'failure',
        DeviceConnectionOperationFailure.productConnectionLimitReached,
      ),
    );
    expect(acceptedReconnect, isA<AcceptConnection>());
  });

  test('device.connection-policy.admission.counts-pending-reservations', () {
    final decision = policy.evaluateAdmission(
      _admissionInput(
        identity: const ConfirmedDeviceIdentity(
          isConfirmed: true,
          logicalDeviceId: 'new-device',
          product: OmaoProductId.omaoOne,
        ),
        pending: const <String>{'reserved-device'},
      ),
    );

    expect(
      decision,
      isA<RejectConnection>().having(
        (value) => value.failure,
        'failure',
        DeviceConnectionOperationFailure.productConnectionLimitReached,
      ),
    );
  });
}

DeviceConnectionAdmissionInput _admissionInput({
  OmaoProductId? productIntent,
  required ConfirmedDeviceIdentity identity,
  Set<String> active = const <String>{},
  Set<String> pending = const <String>{},
}) => DeviceConnectionAdmissionInput(
  productIntent: productIntent,
  identity: identity,
  occupancy: DeviceConnectionAdmissionOccupancy(
    committedLogicalDeviceIdsByProduct: <OmaoProductId, Set<String>>{
      OmaoProductId.omaoOne: active,
    },
    pendingLogicalDeviceIdsByProduct: <OmaoProductId, Set<String>>{
      OmaoProductId.omaoOne: pending,
    },
  ),
);
