import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/omao_product_id.dart';
import '../../domain/models/device_connection_state.dart';
import '../connection/device_runtime_catalog.dart';
import 'device_control_manager.dart';
import 'device_control_target.dart';

enum DeviceTargetUnavailableReason {
  deviceMissing,
  productUnknown,
  productConflict,
  connectionNotReady,

  /// The exact output domain is performing its normal safety stop and will
  /// become targetable again when that stop completes.
  outputStopping,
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
  DeviceRuntimeSnapshot? device, {
  DeviceOutputDomainAvailability? outputDomain,
  bool hasProductConflict = false,
}) {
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
  if (hasProductConflict) {
    return const DeviceTargetUnavailable(
      DeviceTargetUnavailableReason.productConflict,
    );
  }
  if (device.connectionState != DeviceConnectionState.ready) {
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
  if (domain case DeviceOutputDomainUnavailable(
    reason: DeviceOutputDomainUnavailableReason.stopPending,
  )) {
    return const DeviceTargetUnavailable(
      DeviceTargetUnavailableReason.outputStopping,
    );
  }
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
  final catalog = ref.watch(deviceConnectionRuntimeCatalogProvider);
  final controlManager = ref.watch(deviceControlManagerProvider);
  final device = catalog.deviceOf(logicalDeviceId);
  final exactSessionKey =
      device == null
          ? null
          : '${device.logicalDeviceId}#${device.connectionSessionId}';
  final domain =
      exactSessionKey == null
          ? null
          : ref.watch(_deviceOutputDomainProvider(exactSessionKey)).value ??
              // StreamProvider starts in loading while it attaches to a
              // freshly connected target. Do not turn that short observer
              // gap into a rejected Controller strength action: the manager
              // already owns the authoritative current-domain snapshot.
              // The stream still rebuilds this provider for later changes.
              controlManager.outputDomainOf(
                logicalDeviceId: device!.logicalDeviceId,
                connectionSessionId: device.connectionSessionId,
              );
  return resolveDeviceTargetAvailability(
    device,
    outputDomain: domain,
    hasProductConflict:
        device?.product != null &&
        catalog.devices
                .where((candidate) => candidate.product == device!.product)
                .length >
            1,
  );
});
