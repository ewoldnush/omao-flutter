import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/device_context.dart';
import '../../domain/models/device_status.dart';
import '../control/device_target_provider.dart';
import '../status/device_status_provider.dart';
import 'device_context_provider.dart';
import 'device_runtime_catalog.dart';

/// Immutable display-oriented aggregation for one logical device.
class DeviceDetail {
  const DeviceDetail({
    required this.context,
    required this.runtime,
    required this.status,
    required this.target,
  });

  final DeviceContext context;
  final DeviceRuntimeSnapshot? runtime;
  final DeviceStatusSnapshot status;
  final DeviceTargetAvailability target;
}

/// Complete read model for a single logical device.
final deviceDetailProvider = FutureProvider.autoDispose
    .family<DeviceDetail, String>((ref, logicalDeviceId) async {
      final context = await ref.watch(
        deviceContextProvider(logicalDeviceId).future,
      );
      return DeviceDetail(
        context: context,
        runtime: ref.watch(deviceRuntimeProvider(logicalDeviceId)),
        status: ref.watch(deviceStatusProvider(logicalDeviceId)),
        target: ref.watch(deviceTargetProvider(logicalDeviceId)),
      );
    });
