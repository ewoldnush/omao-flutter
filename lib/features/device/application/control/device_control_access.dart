import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../connection/device_connection_store.dart';
import 'device_current_target_resolver.dart';
import 'device_control_providers.dart' show deviceSignalControlRegistryProvider;
import 'device_signal_control_registry.dart';
import 'signal_arbitration_policy.dart';
import 'signal_control_coordinator.dart';

/// Feature-neutral command entry point for the explicitly selected Device.
///
/// Features submit an intent and receive a business result. They never derive
/// a target from a nullable logical id or access a BLE arbitrator/lease.
class DeviceControlAccess {
  DeviceControlAccess({
    required DeviceSignalControlRegistry registry,
    required DeviceCurrentTarget Function() currentTarget,
  }) : _registry = registry,
       _currentTarget = currentTarget;

  final DeviceSignalControlRegistry _registry;
  final DeviceCurrentTarget Function() _currentTarget;

  DeviceCurrentTarget get target => _currentTarget();

  DeviceControlState? get currentState {
    final resolved = resolveDeviceSignalControlTarget(target);
    return resolved == null ? null : _registry.stateOf(resolved);
  }

  Future<SignalControlResult> handle(SignalControlIntent intent) {
    final resolved = resolveDeviceSignalControlTarget(target);
    if (resolved == null) {
      return Future<SignalControlResult>.value(
        SignalControlRejected(
          SignalControlFailure.connectionUnavailable,
          reason: target.availability.name,
        ),
      );
    }
    // A selected target can become visible before its control domain is
    // attached (notably during startup and reconnect). Treat that window as
    // a typed unavailability, never as an exception leaking into a Feature
    // Notifier. The catch also preserves lightweight registry fakes used by
    // application tests, which may implement handle() without stateOf().
    try {
      return _registry.handle(resolved, intent);
    } on StateError {
      return Future<SignalControlResult>.value(
        const SignalControlRejected(
          SignalControlFailure.connectionUnavailable,
          reason: 'controlDomainUnavailable',
        ),
      );
    }
  }
}

final deviceControlAccessProvider = Provider<DeviceControlAccess>((ref) {
  return DeviceControlAccess(
    registry: ref.watch(deviceSignalControlRegistryProvider),
    currentTarget: () => ref.read(deviceCurrentTargetProvider),
  );
});
