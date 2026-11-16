import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/device_channel.dart';
import '../../../../core/devices/models/omao_product_id.dart';
import '../../domain/models/device_capability.dart';
import '../../domain/models/device_context.dart';
import 'device_connection_store.dart';
import 'device_context_provider.dart';

/// Feature-facing context for the explicitly selected logical device.
///
/// The target is always available synchronously, including while an offline
/// binding is being read. Features must use [isOutputAvailable] for output
/// decisions and may use a completed [context] for capability/scoped
/// configuration decisions. This prevents features from reinterpreting the
/// connection store or falling back to another ready device.
class SelectedDeviceContext {
  const SelectedDeviceContext({required this.target, this.context});

  final DeviceCurrentTarget target;
  final AsyncValue<DeviceContext>? context;

  String? get logicalDeviceId => target.logicalDeviceId;

  int? get connectionSessionId => target.connectionSessionId;

  bool get hasSelection => logicalDeviceId != null;

  DeviceContext? get device => context?.valueOrNull;

  OmaoProductId? get product => device?.product ?? target.product;

  DeviceCapability? get capability => device?.capability;

  String? get configurationScope => device?.configurationScope;

  /// True only for the exact selected session after both Device target and
  /// Device context (when already resolved) agree that output is currently
  /// possible. A ready typed target remains usable while its optional
  /// capability projection refreshes; a retained context from another
  /// session must never be accepted.
  bool get isOutputAvailable {
    final resolved = device;
    if (!target.isAvailable) return false;
    if (resolved == null) return true;
    return resolved.isOutputAvailable &&
        resolved.connectionSessionId == target.connectionSessionId;
  }

  bool supportsChannel(WaveformChannel channel) =>
      capability?.supportsChannel(channel) ?? false;

  bool isProduct(OmaoProductId expected) => product == expected;
}

/// The single Device projection business features consume for selected-device
/// identity, capability, scope and exact output availability.
///
/// It deliberately exposes neither [DeviceConnectionStoreState] nor a managed
/// BLE connection. The context value may be loading while Device restores an
/// offline binding, but the target still changes synchronously with selection
/// and connection-session changes.
final selectedDeviceContextProvider = Provider<SelectedDeviceContext>((ref) {
  final target = ref.watch(deviceCurrentTargetProvider);
  final logicalDeviceId = target.logicalDeviceId;
  return SelectedDeviceContext(
    target: target,
    context:
        logicalDeviceId == null
            ? null
            : ref.watch(deviceContextProvider(logicalDeviceId)),
  );
});
