import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/omao_product_id.dart';
import 'device_connection_orchestrator.dart';

/// Pure Device-side rules for discovery progression and connection admission.
///
/// It accepts only normalized Device values. Registry access, timers and
/// persistence remain responsibilities of [DeviceConnectionCoordinator].
class DeviceConnectionPolicy {
  const DeviceConnectionPolicy({
    this.autoConnectDelay = const Duration(seconds: 2),
    required this.maxActiveConnectionsByProduct,
  });

  final Duration autoConnectDelay;
  final Map<OmaoProductId, int> maxActiveConnectionsByProduct;

  DeviceDiscoveryDecision evaluateDiscovery(DeviceDiscoveryPolicyInput input) {
    final candidates = _normalizeCandidates(input.candidates);
    return switch ((input.scanEnded, candidates.length)) {
      (true, 0) => const CompleteDiscovery(
        DeviceDiscoveryCompletionReason.noCandidates,
      ),
      (true, 1) => ConnectCandidateNow(candidates.single),
      (true, _) => RequireCandidateSelection(candidates),
      (false, 0) => KeepDiscovering(candidates),
      (false, 1) => ScheduleAutoConnect(
        candidate: candidates.single,
        delay: autoConnectDelay,
      ),
      (false, _) => RequireCandidateSelection(candidates),
    };
  }

  List<DeviceDiscoveryCandidate> _normalizeCandidates(
    List<DeviceDiscoveryCandidate> candidates,
  ) {
    final unique = <String, DeviceDiscoveryCandidate>{
      for (final candidate in candidates) candidate.ref.candidateId: candidate,
    };
    final normalized = unique.values.toList()
      ..sort((left, right) {
        final leftRssi = left.rssi;
        final rightRssi = right.rssi;
        if (leftRssi == null && rightRssi != null) return 1;
        if (leftRssi != null && rightRssi == null) return -1;
        if (leftRssi != null && rightRssi != null) {
          final order = rightRssi.compareTo(leftRssi);
          if (order != 0) return order;
        }
        return left.ref.candidateId.compareTo(right.ref.candidateId);
      });
    return List<DeviceDiscoveryCandidate>.unmodifiable(normalized);
  }

  DeviceConnectionAdmissionDecision evaluateAdmission(
    DeviceConnectionAdmissionInput input,
  ) {
    final identity = input.identity;
    final logicalDeviceId = identity.logicalDeviceId?.trim();
    final product = identity.product;
    if (!identity.isConfirmed ||
        logicalDeviceId == null ||
        logicalDeviceId.isEmpty ||
        product == null) {
      return const RejectConnection(
        DeviceConnectionOperationFailure.identityUnconfirmed,
      );
    }
    if (input.productIntent case final intent? when intent != product) {
      return const RejectConnection(
        DeviceConnectionOperationFailure.productMismatch,
      );
    }
    final configuredMaximum = maxActiveConnectionsByProduct[product];
    final maximum =
        configuredMaximum != null &&
            configuredMaximum >= 1 &&
            configuredMaximum <= 10
        ? configuredMaximum
        : 1;
    final active = <String>{
      ...?input.occupancy.committedLogicalDeviceIdsByProduct[product],
      ...?input.occupancy.pendingLogicalDeviceIdsByProduct[product],
    };
    final otherActiveDevices = active.where((id) => id != logicalDeviceId);
    if (otherActiveDevices.length >= maximum) {
      return const RejectConnection(
        DeviceConnectionOperationFailure.productConnectionLimitReached,
      );
    }
    return const AcceptConnection();
  }
}

/// Device composition for the current product-level connection limits.
final deviceConnectionPolicyProvider = Provider<DeviceConnectionPolicy>(
  (_) => const DeviceConnectionPolicy(
    maxActiveConnectionsByProduct: <OmaoProductId, int>{
      OmaoProductId.omaoOne: 1,
      OmaoProductId.omaoMio: 1,
    },
  ),
);

class DeviceDiscoveryPolicyInput {
  const DeviceDiscoveryPolicyInput({
    required this.discoverySessionId,
    required this.candidates,
    required this.scanEnded,
  });

  final int discoverySessionId;
  final List<DeviceDiscoveryCandidate> candidates;
  final bool scanEnded;
}

sealed class DeviceDiscoveryDecision {
  const DeviceDiscoveryDecision();
}

class KeepDiscovering extends DeviceDiscoveryDecision {
  const KeepDiscovering(this.candidates);

  final List<DeviceDiscoveryCandidate> candidates;
}

class ScheduleAutoConnect extends DeviceDiscoveryDecision {
  const ScheduleAutoConnect({required this.candidate, required this.delay});

  final DeviceDiscoveryCandidate candidate;
  final Duration delay;
}

class ConnectCandidateNow extends DeviceDiscoveryDecision {
  const ConnectCandidateNow(this.candidate);

  final DeviceDiscoveryCandidate candidate;
}

class RequireCandidateSelection extends DeviceDiscoveryDecision {
  const RequireCandidateSelection(this.candidates);

  final List<DeviceDiscoveryCandidate> candidates;
}

class CompleteDiscovery extends DeviceDiscoveryDecision {
  const CompleteDiscovery(this.reason);

  final DeviceDiscoveryCompletionReason reason;
}

class DeviceConnectionAdmissionInput {
  const DeviceConnectionAdmissionInput({
    required this.productIntent,
    required this.identity,
    required this.occupancy,
  });

  final OmaoProductId? productIntent;
  final ConfirmedDeviceIdentity identity;
  final DeviceConnectionAdmissionOccupancy occupancy;
}

class ConfirmedDeviceIdentity {
  const ConfirmedDeviceIdentity({
    required this.isConfirmed,
    this.logicalDeviceId,
    this.product,
  });

  final bool isConfirmed;
  final String? logicalDeviceId;
  final OmaoProductId? product;
}

class DeviceRuntimeSummary {
  const DeviceRuntimeSummary({required this.activeLogicalDeviceIdsByProduct});

  final Map<OmaoProductId, Set<String>> activeLogicalDeviceIdsByProduct;
}

class DeviceConnectionAdmissionOccupancy {
  const DeviceConnectionAdmissionOccupancy({
    required this.committedLogicalDeviceIdsByProduct,
    required this.pendingLogicalDeviceIdsByProduct,
  });

  final Map<OmaoProductId, Set<String>> committedLogicalDeviceIdsByProduct;
  final Map<OmaoProductId, Set<String>> pendingLogicalDeviceIdsByProduct;
}

sealed class DeviceConnectionAdmissionDecision {
  const DeviceConnectionAdmissionDecision();
}

class AcceptConnection extends DeviceConnectionAdmissionDecision {
  const AcceptConnection();
}

class RejectConnection extends DeviceConnectionAdmissionDecision {
  const RejectConnection(this.failure);

  final DeviceConnectionOperationFailure failure;
}
