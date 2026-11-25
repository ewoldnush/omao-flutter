import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/devices/models/omao_product_id.dart';
import '../connection/device_connection_store.dart';
import 'device_control_manager.dart';
import 'device_signal_control_registry.dart';

enum DeviceTargetUnavailableReason {
  deviceMissing,
  productUnknown,
  productConflict,
  connectionNotReady,
  outputUnavailable,
}

sealed class DeviceTargetAvailability {
  const DeviceTargetAvailability();
}

class DeviceTargetAvailable extends DeviceTargetAvailability {
  const DeviceTargetAvailable({required this.target, required this.product});

  final DeviceSignalControlTarget target;
  final OmaoProductId product;
}

class DeviceTargetUnavailable extends DeviceTargetAvailability {
  const DeviceTargetUnavailable(this.reason);

  final DeviceTargetUnavailableReason reason;
}

final _deviceOutputDomainProvider = StreamProvider.autoDispose
    .family<DeviceOutputDomainAvailability, String>((ref, exactSessionKey) {
      final separator = exactSessionKey.lastIndexOf('#');
      final connectionSessionId = int.tryParse(
        exactSessionKey.substring(separator + 1),
      );
      if (separator <= 0 || connectionSessionId == null) {
        return Stream<DeviceOutputDomainAvailability>.value(
          const DeviceOutputDomainUnavailable(
            DeviceOutputDomainUnavailableReason.slotMissing,
          ),
        );
      }
      return ref
          .watch(deviceControlManagerProvider)
          .watchOutputDomain(
            logicalDeviceId: exactSessionKey.substring(0, separator),
            connectionSessionId: connectionSessionId,
          );
    });

/// Resolves the exact, requested device only; it never selects a fallback.
DeviceTargetAvailability resolveDeviceTargetAvailability(
  DeviceConnectionStoreState state,
  String logicalDeviceId, {
  DeviceOutputDomainAvailability? outputDomain,
}) {
  final device = state.deviceOf(logicalDeviceId);
  if (device == null) {
    return const DeviceTargetUnavailable(
      DeviceTargetUnavailableReason.deviceMissing,
    );
  }
  final product = device.product;
  if (product == null) {
    return const DeviceTargetUnavailable(
      DeviceTargetUnavailableReason.productUnknown,
    );
  }
  if (state.hasConflictingDevicesForProduct(product)) {
    return const DeviceTargetUnavailable(
      DeviceTargetUnavailableReason.productConflict,
    );
  }
  if (device.connectionState != BleConnectionState.ready) {
    return const DeviceTargetUnavailable(
      DeviceTargetUnavailableReason.connectionNotReady,
    );
  }
  if (!device.isOutputAvailable) {
    return const DeviceTargetUnavailable(
      DeviceTargetUnavailableReason.outputUnavailable,
    );
  }
  if (device.logicalDeviceId.trim().isEmpty ||
      device.connectionSessionId <= 0) {
    throw StateError('invalid Device runtime session');
  }
  final domain = outputDomain ?? const DeviceOutputDomainReady();
  if (domain is! DeviceOutputDomainReady) {
    return const DeviceTargetUnavailable(
      DeviceTargetUnavailableReason.outputUnavailable,
    );
  }
  final target = DeviceSignalControlTarget(
    logicalDeviceId: device.logicalDeviceId,
    connectionSessionId: device.connectionSessionId,
  );
  return DeviceTargetAvailable(target: target, product: product);
}

/// Availability of an explicitly requested logical device's current session.
final deviceTargetProvider = Provider.family<DeviceTargetAvailability, String>((
  ref,
  logicalDeviceId,
) {
  final state = ref.watch(deviceConnectionStoreProvider);
  final device = state.deviceOf(logicalDeviceId);
  final exactSessionKey =
      device == null
          ? null
          : '${device.logicalDeviceId}#${device.connectionSessionId}';
  final domain =
      exactSessionKey == null
          ? null
          : ref.watch(_deviceOutputDomainProvider(exactSessionKey)).value ??
              ref
                  .watch(deviceControlManagerProvider)
                  .outputDomainOf(
                    logicalDeviceId: device!.logicalDeviceId,
                    connectionSessionId: device.connectionSessionId,
                  );
  return resolveDeviceTargetAvailability(
    state,
    logicalDeviceId,
    outputDomain: domain,
  );
});
