import 'dart:async';

import '../logging/app_logger.dart';
import 'ble_device_profile.dart';
import 'ble_output_dispatch.dart';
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

/// Per-target outcome for one already-arbitrated output dispatch.
///
/// A failed target never prevents another ready target from receiving the
/// same logical signal. Callers can use [failedTargets] for diagnostics and
/// decide independently whether a partial delivery is acceptable.
class BleDeviceOutputBatchResult {
  BleDeviceOutputBatchResult(Map<BleDeviceOutputTarget, bool> outcomes)
    : outcomes = Map<BleDeviceOutputTarget, bool>.unmodifiable(outcomes);

  final Map<BleDeviceOutputTarget, bool> outcomes;

  Iterable<BleDeviceOutputTarget> get acceptedTargets =>
      outcomes.entries.where((entry) => entry.value).map((entry) => entry.key);

  Iterable<BleDeviceOutputTarget> get failedTargets =>
      outcomes.entries.where((entry) => !entry.value).map((entry) => entry.key);

  bool get hasAcceptedTarget => outcomes.values.any((value) => value);

  bool get allAccepted =>
      outcomes.isNotEmpty && outcomes.values.every((value) => value);
}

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
    _validateTarget(target);
    final existing = _domains[target.logicalDeviceId];
    if (existing != null) {
      await existing.sender.terminateSessionOutput();
      existing.sender.unbindProfile();
      _publish(existing.target, DeviceOutputAvailability.unavailable);
    }
    final sender = BleSignalSender.forProfile(transport, profile)
      ..activateSessionOutput(sessionGeneration: sessionGeneration);
    _domains[target.logicalDeviceId] = _OutputDomain(target, sender, profile);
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
    BleOutputDispatch? dispatch,
  }) {
    if (!_isValidTarget(target)) return false;
    final domain = _domains[target.logicalDeviceId];
    if (domain == null || domain.target != target) {
      AppLogger().info(
        '$_tag: rejected ${source.name} output for unavailable target '
        '${target.logicalDeviceId}/${target.connectionSessionId}',
      );
      return false;
    }
    domain.sender.updateDeviceSignal(signal, dispatch: dispatch);
    return true;
  }

  /// Fans one already-arbitrated signal out to explicit current targets.
  ///
  /// This does not choose targets or arbitrate sources. A stale, unavailable,
  /// or failed target is reported in the result while remaining targets are
  /// still attempted.
  BleDeviceOutputBatchResult submitAll(
    Iterable<BleDeviceOutputTarget> targets, {
    required SignalSource source,
    required DeviceSignal signal,
  }) {
    final outcomes = <BleDeviceOutputTarget, bool>{};
    for (final target in targets.toSet()) {
      outcomes[target] = submit(target, source: source, signal: signal);
    }
    return BleDeviceOutputBatchResult(outcomes);
  }

  /// Stops output only for the exact current target.
  Future<bool> stop(BleDeviceOutputTarget target) async {
    if (!_isValidTarget(target)) return false;
    final domain = _domains[target.logicalDeviceId];
    if (domain == null || domain.target != target) return false;
    return domain.sender.stopAndSendSafetyStop();
  }

  /// Sends an independent safety stop to every explicit target.
  ///
  /// All targets are attempted even if one stop fails; callers receive a
  /// per-target result rather than losing the successful stops.
  Future<BleDeviceOutputBatchResult> stopAll(
    Iterable<BleDeviceOutputTarget> targets,
  ) async {
    final uniqueTargets = targets.toSet();
    final outcomes = await Future.wait(
      uniqueTargets.map(
        (target) async =>
            MapEntry<BleDeviceOutputTarget, bool>(target, await stop(target)),
      ),
    );
    return BleDeviceOutputBatchResult(Map.fromEntries(outcomes));
  }

  DeviceOutputAvailability availabilityOf(BleDeviceOutputTarget target) {
    if (!_isValidTarget(target)) return DeviceOutputAvailability.unavailable;
    final domain = _domains[target.logicalDeviceId];
    return domain != null && domain.target == target
        ? DeviceOutputAvailability.ready
        : DeviceOutputAvailability.unavailable;
  }

  /// Returns the Profile confirmed for this exact ready output target.
  ///
  /// The Router retains the protocol Profile as session metadata; consumers
  /// must translate its ID to their own domain facts instead of depending on
  /// BLE encoder details.
  String? confirmedProfileIdOf(BleDeviceOutputTarget target) {
    if (!_isValidTarget(target)) return null;
    final domain = _domains[target.logicalDeviceId];
    return domain != null && domain.target == target ? domain.profile.id : null;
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
    if (!_isValidTarget(target)) return;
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

  static bool _isValidTarget(BleDeviceOutputTarget target) =>
      target.logicalDeviceId.trim().isNotEmpty &&
      target.connectionSessionId > 0;

  static void _validateTarget(BleDeviceOutputTarget target) {
    if (_isValidTarget(target)) return;
    throw ArgumentError.value(
      target,
      'target',
      'A Router target requires a non-empty logicalDeviceId and a positive '
          'connectionSessionId.',
    );
  }
}

class _OutputDomain {
  const _OutputDomain(this.target, this.sender, this.profile);

  final BleDeviceOutputTarget target;
  final BleSignalSender sender;
  final BleDeviceProfile profile;
}

class _AvailabilityEvent {
  const _AvailabilityEvent(this.target, this.availability);

  final BleDeviceOutputTarget target;
  final DeviceOutputAvailability availability;
}
