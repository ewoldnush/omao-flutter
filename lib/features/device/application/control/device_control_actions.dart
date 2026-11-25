import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'device_control_manager.dart';
import 'device_signal_control_registry.dart';
import 'device_signal_output_port.dart';

enum DeviceOutputOwner { preset, resonance, story }

enum DeviceOutputControlStatus {
  idle,
  transitioning,
  granted,
  revoked,
  unavailable,
}

enum DeviceOutputRejectionReason {
  targetUnavailable,
  outputDomainUnavailable,
  policyRejected,
  safetyStopFailed,
}

enum DeviceOutputRevocationReason {
  replaced,
  productConflict,
  connectionLost,
  sessionReplaced,
  targetUnavailable,
  outputWriteFailed,
  safetyStopFailed,
}

/// Identity of one issued grant. Equality intentionally remains object identity.
final class DeviceOutputGrantId {
  DeviceOutputGrantId();
}

final class DeviceOutputControlState {
  const DeviceOutputControlState.idle(
    DeviceSignalControlTarget target, {
    int revision = 0,
  }) : this._(target, DeviceOutputControlStatus.idle, revision: revision);

  const DeviceOutputControlState.transitioning(
    DeviceSignalControlTarget target, {
    int revision = 0,
  }) : this._(
         target,
         DeviceOutputControlStatus.transitioning,
         revision: revision,
       );

  DeviceOutputControlState.granted(DeviceOutputGrant grant, {int revision = 0})
    : this._(
        grant.target,
        DeviceOutputControlStatus.granted,
        revision: revision,
        activeOwner: grant.owner,
        activeGrantId: grant.id,
      );

  const DeviceOutputControlState.revoked(
    DeviceSignalControlTarget target,
    DeviceOutputRevocationReason reason, {
    int revision = 0,
  }) : this._(
         target,
         DeviceOutputControlStatus.revoked,
         revision: revision,
         revocationReason: reason,
       );

  const DeviceOutputControlState.unavailable(
    DeviceSignalControlTarget target, {
    int revision = 0,
  }) : this._(
         target,
         DeviceOutputControlStatus.unavailable,
         revision: revision,
       );

  const DeviceOutputControlState._(
    this.target,
    this.status, {
    required this.revision,
    this.activeOwner,
    this.activeGrantId,
    this.revocationReason,
  });

  final DeviceSignalControlTarget target;
  final DeviceOutputControlStatus status;

  /// Monotonically increases for observable changes of one exact target.
  final int revision;
  final DeviceOutputOwner? activeOwner;
  final DeviceOutputGrantId? activeGrantId;
  final DeviceOutputRevocationReason? revocationReason;

  bool isActive(DeviceOutputGrant grant) =>
      status == DeviceOutputControlStatus.granted &&
      target == grant.target &&
      activeOwner == grant.owner &&
      identical(activeGrantId, grant.id);

  DeviceOutputControlState withRevision(int value) => switch (status) {
    DeviceOutputControlStatus.idle => DeviceOutputControlState.idle(
      target,
      revision: value,
    ),
    DeviceOutputControlStatus.transitioning =>
      DeviceOutputControlState.transitioning(target, revision: value),
    DeviceOutputControlStatus.granted => DeviceOutputControlState._(
      target,
      status,
      revision: value,
      activeOwner: activeOwner,
      activeGrantId: activeGrantId,
    ),
    DeviceOutputControlStatus.revoked => DeviceOutputControlState._(
      target,
      status,
      revision: value,
      revocationReason: revocationReason,
    ),
    DeviceOutputControlStatus.unavailable =>
      DeviceOutputControlState.unavailable(target, revision: value),
  };
}

sealed class DeviceOutputGrantResult {
  const DeviceOutputGrantResult();
}

class DeviceOutputGranted extends DeviceOutputGrantResult {
  const DeviceOutputGranted(this.grant);
  final DeviceOutputGrant grant;
}

class DeviceOutputRejected extends DeviceOutputGrantResult {
  const DeviceOutputRejected(this.reason);
  final DeviceOutputRejectionReason reason;
}

abstract interface class DeviceSignalOutput {
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame);
  Future<DeviceOutputSubmissionResult> submitIdle();
}

class DeviceOutputGrant {
  const DeviceOutputGrant.internal({
    required this.id,
    required this.target,
    required this.owner,
    required this.output,
  });

  final DeviceOutputGrantId id;
  final DeviceSignalControlTarget target;
  final DeviceOutputOwner owner;
  final DeviceSignalOutput output;
}

abstract interface class DeviceControlActions {
  Future<DeviceOutputGrantResult> acquireOutput({
    required DeviceSignalControlTarget target,
    required DeviceOutputOwner owner,
  });

  Future<void> releaseOutput(DeviceOutputGrant grant);
}

final _deviceOutputControlStreamProvider = StreamProvider.autoDispose
    .family<DeviceOutputControlState, DeviceSignalControlTarget>((ref, target) {
      return ref.watch(deviceControlManagerProvider).watch(target);
    });

final deviceOutputControlStateProvider = Provider.autoDispose
    .family<DeviceOutputControlState, DeviceSignalControlTarget>((ref, target) {
      final manager = ref.watch(deviceControlManagerProvider);
      return ref.watch(_deviceOutputControlStreamProvider(target)).value ??
          manager.stateOf(target);
    });

final deviceControlActionsProvider = Provider<DeviceControlActions>((ref) {
  return ref.watch(deviceControlManagerProvider);
});
