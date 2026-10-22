import 'dart:async';

import '../logging/app_logger.dart';
import 'ble_device_profile.dart';
import 'ble_signal_sender.dart';
import 'ble_signal_transport.dart';
import 'models/ble_signal.dart';
import 'models/device_signal.dart';

/// Identifies one physical-connection output domain for a logical device.
///
/// [connectionSessionId] is intentionally part of the target. A command for a
/// pre-reconnect session must never be routed to the replacement connection.
class BleDeviceOutputTarget {
  const BleDeviceOutputTarget({
    required this.logicalDeviceId,
    required this.connectionSessionId,
  });

  final String logicalDeviceId;
  final int connectionSessionId;

  @override
  bool operator ==(Object other) =>
      other is BleDeviceOutputTarget &&
      other.logicalDeviceId == logicalDeviceId &&
      other.connectionSessionId == connectionSessionId;

  @override
  int get hashCode => Object.hash(logicalDeviceId, connectionSessionId);
}

enum DeviceOutputAvailability { unavailable, ready }

/// Routes authorized logical signals to the sender belonging to one confirmed
/// device session.
///
/// This component deliberately has no GATT, Profile resolving, or arbitration
/// responsibilities. Callers must submit only signals that already hold the
/// required output lease.
class BleDeviceOutputRouter {
  static const _tag = 'BleDeviceOutputRouter';

  final Map<String, _OutputDomain> _domains = <String, _OutputDomain>{};
  final _availabilityController =
      StreamController<_AvailabilityEvent>.broadcast();

  /// Registers the ready Session output domain for [target].
  ///
  /// Re-registering a logical device for a newer connection tears down its old
  /// sender before the new Profile can accept output.
  Future<void> registerReadySession({
    required BleDeviceOutputTarget target,
    required BleDeviceProfile profile,
    required BleDeviceOutputTransport transport,
    int? sessionGeneration,
  }) async {
    final existing = _domains[target.logicalDeviceId];
    if (existing != null) {
      await existing.sender.terminateSessionOutput();
      existing.sender.unbindProfile();
      _publish(existing.target, DeviceOutputAvailability.unavailable);
    }
    final sender = BleSignalSender.forProfile(transport, profile)
      ..activateSessionOutput(sessionGeneration: sessionGeneration);
    _domains[target.logicalDeviceId] = _OutputDomain(target, sender);
    _publish(target, DeviceOutputAvailability.ready);
  }

  /// Accepts an already-authorized signal for the exact current target.
  ///
  /// [source] is intentionally retained for diagnostics and audit correlation;
  /// arbitration itself remains outside this router.
  bool submit(
    BleDeviceOutputTarget target, {
    required SignalSource source,
    required DeviceSignal signal,
  }) {
    final domain = _domains[target.logicalDeviceId];
    if (domain == null || domain.target != target) {
      AppLogger().info(
        '$_tag: rejected ${source.name} output for unavailable target '
        '${target.logicalDeviceId}/${target.connectionSessionId}',
      );
      return false;
    }
    domain.sender.updateDeviceSignal(signal);
    return true;
  }

  /// Stops output only for the exact current target.
  Future<bool> stop(BleDeviceOutputTarget target) async {
    final domain = _domains[target.logicalDeviceId];
    if (domain == null || domain.target != target) return false;
    return domain.sender.stopAndSendSafetyStop();
  }

  DeviceOutputAvailability availabilityOf(BleDeviceOutputTarget target) {
    final domain = _domains[target.logicalDeviceId];
    return domain != null && domain.target == target
        ? DeviceOutputAvailability.ready
        : DeviceOutputAvailability.unavailable;
  }

  Stream<DeviceOutputAvailability> watchAvailability(
    BleDeviceOutputTarget target,
  ) async* {
    yield availabilityOf(target);
    yield* _availabilityController.stream
        .where((event) => event.target == target)
        .map((event) => event.availability);
  }

  /// Removes a target only when its connection generation still matches.
  Future<void> invalidate(BleDeviceOutputTarget target) async {
    final domain = _domains[target.logicalDeviceId];
    if (domain == null || domain.target != target) return;
    _domains.remove(target.logicalDeviceId);
    await domain.sender.terminateSessionOutput();
    domain.sender.unbindProfile();
    _publish(target, DeviceOutputAvailability.unavailable);
  }

  Future<void> dispose() async {
    final domains = _domains.values.toList(growable: false);
    _domains.clear();
    for (final domain in domains) {
      await domain.sender.terminateSessionOutput();
      domain.sender.unbindProfile();
      _publish(domain.target, DeviceOutputAvailability.unavailable);
    }
    await _availabilityController.close();
  }

  void _publish(
    BleDeviceOutputTarget target,
    DeviceOutputAvailability availability,
  ) {
    if (!_availabilityController.isClosed) {
      _availabilityController.add(_AvailabilityEvent(target, availability));
    }
  }
}

class _OutputDomain {
  const _OutputDomain(this.target, this.sender);

  final BleDeviceOutputTarget target;
  final BleSignalSender sender;
}

class _AvailabilityEvent {
  const _AvailabilityEvent(this.target, this.availability);

  final BleDeviceOutputTarget target;
  final DeviceOutputAvailability availability;
}
