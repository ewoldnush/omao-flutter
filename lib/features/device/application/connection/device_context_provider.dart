import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/omao_product_id.dart';
import '../facts/device_profile_fact_catalog.dart';
import '../providers/device_binding_providers.dart';
import '../../domain/models/device_binding.dart';
import '../../domain/models/device_context.dart';
import 'device_connection_policy.dart';
import 'device_runtime_store.dart';

/// Minimal runtime projection required to resolve one device context.
///
/// It intentionally excludes telemetry, display state and other devices of a
/// different product. Equality is semantic so a repeated Registry connection
/// snapshot cannot restart a context lookup or replace a feature route.
class DeviceContextRuntimeSource {
  const DeviceContextRuntimeSource({
    required this.connectionSessionId,
    required this.profileFacts,
    required this.activeConnectionsForProduct,
  });

  factory DeviceContextRuntimeSource.fromRuntime(
    DeviceRuntimeState runtime,
    String logicalDeviceId,
  ) {
    final entry = runtime.entriesByLogicalDeviceId[logicalDeviceId];
    final facts = entry?.profileFacts;
    final activeConnectionsForProduct =
        facts == null
            ? 0
            : runtime
                    .summary()
                    .activeLogicalDeviceIdsByProduct[facts.product]
                    ?.length ??
                0;
    return DeviceContextRuntimeSource(
      connectionSessionId: entry?.snapshot.connectionSessionId,
      profileFacts: facts,
      activeConnectionsForProduct: activeConnectionsForProduct,
    );
  }

  final int? connectionSessionId;
  final DeviceProfileFacts? profileFacts;
  final int activeConnectionsForProduct;

  @override
  bool operator ==(Object other) =>
      other is DeviceContextRuntimeSource &&
      connectionSessionId == other.connectionSessionId &&
      activeConnectionsForProduct == other.activeConnectionsForProduct &&
      _sameProfileFacts(profileFacts, other.profileFacts);

  @override
  int get hashCode => Object.hash(
    connectionSessionId,
    activeConnectionsForProduct,
    profileFacts?.profileId,
    profileFacts?.product,
    profileFacts?.capability.version,
    Object.hashAll(profileFacts?.capability.supportedChannels ?? const []),
  );
}

bool _sameProfileFacts(DeviceProfileFacts? left, DeviceProfileFacts? right) {
  if (identical(left, right)) return true;
  if (left == null || right == null) return false;
  if (left.profileId != right.profileId ||
      left.product != right.product ||
      left.capability.version != right.capability.version ||
      left.capability.supportedChannels.length !=
          right.capability.supportedChannels.length) {
    return false;
  }
  for (
    var index = 0;
    index < left.capability.supportedChannels.length;
    index += 1
  ) {
    if (left.capability.supportedChannels[index] !=
        right.capability.supportedChannels[index]) {
      return false;
    }
  }
  return left.telemetrySupport.sameValueAs(right.telemetrySupport);
}

/// Selects only the runtime facts that can change one device's context.
final deviceContextRuntimeSourceProvider =
    Provider.family<DeviceContextRuntimeSource, String>((ref, logicalDeviceId) {
      return ref.watch(
        deviceRuntimeStoreProvider.select(
          (runtime) =>
              DeviceContextRuntimeSource.fromRuntime(runtime, logicalDeviceId),
        ),
      );
    });

final deviceContextProvider = FutureProvider.autoDispose.family<
  DeviceContext,
  String
>((ref, logicalDeviceId) async {
  final runtimeSource = ref.watch(
    deviceContextRuntimeSourceProvider(logicalDeviceId),
  );
  final maximumConnectionsByProduct =
      ref.watch(deviceConnectionPolicyProvider).maxActiveConnectionsByProduct;
  // A Catalog entry wins over the offline binding even if it is a legacy
  // entry without frozen facts. Such an entry is online but cannot grant a
  // context; treating it as offline would both grant stale capability and
  // unnecessarily initialize binding storage.
  if (runtimeSource.connectionSessionId != null) {
    return DeviceContextResolver.resolve(
      logicalDeviceId: logicalDeviceId,
      onlineFacts: runtimeSource.profileFacts,
      activeConnectionsForProduct: runtimeSource.activeConnectionsForProduct,
      maximumConnectionsByProduct: maximumConnectionsByProduct,
      profileFactCatalog: ref.read(deviceProfileFactCatalogProvider),
    );
  }

  final binding = await ref.watch(
    deviceBindingByLogicalDeviceProvider(logicalDeviceId).future,
  );
  // A binding lookup may have completed after a runtime entry appeared.
  // Online confirmed facts always win over the historical binding cache.
  final latestRuntimeSource = ref.read(
    deviceContextRuntimeSourceProvider(logicalDeviceId),
  );
  return DeviceContextResolver.resolve(
    logicalDeviceId: logicalDeviceId,
    onlineFacts: latestRuntimeSource.profileFacts,
    activeConnectionsForProduct:
        latestRuntimeSource.activeConnectionsForProduct,
    maximumConnectionsByProduct: maximumConnectionsByProduct,
    binding: binding,
    profileFactCatalog: ref.read(deviceProfileFactCatalogProvider),
  );
});

/// Pure projection from admitted runtime facts or an offline binding.
///
/// Online facts are frozen by the Runtime reducer. A binding is deliberately
/// ignored while those facts exist, even when the binding is stale or invalid.
class DeviceContextResolver {
  const DeviceContextResolver._();

  static DeviceContext resolve({
    required String logicalDeviceId,
    required DeviceProfileFacts? onlineFacts,
    required int activeConnectionsForProduct,
    required Map<OmaoProductId, int> maximumConnectionsByProduct,
    DeviceBinding? binding,
    required DeviceProfileFactCatalog profileFactCatalog,
  }) {
    if (onlineFacts case final facts?) {
      final maximum = maximumConnectionsByProduct[facts.product];
      if (maximum is! int || activeConnectionsForProduct > maximum) {
        return DeviceContextUnavailable(
          logicalDeviceId: logicalDeviceId,
          reason: DeviceContextUnavailableReason.conflictingDevices,
        );
      }
      return DeviceContextAvailable(
        logicalDeviceId: logicalDeviceId,
        product: facts.product,
        capability: facts.capability,
        capabilitySource: DeviceCapabilitySource.confirmedConnection,
      );
    }

    if (binding == null || !binding.isActive) {
      return DeviceContextUnavailable(
        logicalDeviceId: logicalDeviceId,
        reason: DeviceContextUnavailableReason.bindingNotFound,
      );
    }
    if (binding.identityStatus != DeviceBindingIdentityStatus.resolved ||
        binding.profileId == null) {
      return DeviceContextUnavailable(
        logicalDeviceId: logicalDeviceId,
        reason: DeviceContextUnavailableReason.identityUnconfirmed,
      );
    }
    final facts = profileFactCatalog.resolveBinding(
      binding.profileId!,
      binding.capabilityVersion,
    );
    if (facts == null) {
      return DeviceContextUnavailable(
        logicalDeviceId: logicalDeviceId,
        reason:
            profileFactCatalog.resolveConfirmed(binding.profileId!) == null
                ? DeviceContextUnavailableReason.unknownProfile
                : DeviceContextUnavailableReason.unsupportedCapabilityVersion,
      );
    }
    return DeviceContextAvailable(
      logicalDeviceId: logicalDeviceId,
      product: facts.product,
      capability: facts.capability,
      capabilitySource: DeviceCapabilitySource.bindingCache,
    );
  }
}
