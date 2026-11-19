import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../providers/device_binding_providers.dart';
import '../../domain/models/device_binding.dart';
import '../../domain/models/device_context.dart';
import '../../domain/services/ble_profile_product_resolver.dart';
import 'device_capability_catalog.dart';
import 'device_connection_store.dart';

final deviceContextProvider = FutureProvider.autoDispose
    .family<DeviceContext, String>((ref, logicalDeviceId) async {
      final store = ref.watch(deviceConnectionStoreProvider);
      final online = store.deviceOf(logicalDeviceId);
      if (online != null &&
          online.connectionState == BleConnectionState.ready) {
        final product = online.product;
        if (product != null && store.hasConflictingDevicesForProduct(product)) {
          return DeviceContextUnavailable(
            logicalDeviceId: logicalDeviceId,
            reason: DeviceContextUnavailableReason.conflictingDevices,
          );
        }
        final capability = DeviceCapabilityCatalog.resolve(online.profileId);
        if (capability == null || product == null) {
          return DeviceContextUnavailable(
            logicalDeviceId: logicalDeviceId,
            reason: DeviceContextUnavailableReason.unknownProfile,
          );
        }
        return DeviceContextAvailable(
          logicalDeviceId: logicalDeviceId,
          product: product,
          capability: capability,
          capabilitySource: DeviceCapabilitySource.confirmedConnection,
        );
      }

      final binding = await ref.watch(
        deviceBindingByLogicalDeviceProvider(logicalDeviceId).future,
      );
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
      final profileId = binding.profileId!;
      final product = BleProfileProductResolver.tryResolveProfileId(profileId);
      final knownCapability = DeviceCapabilityCatalog.resolve(profileId);
      if (knownCapability == null || product == null) {
        return DeviceContextUnavailable(
          logicalDeviceId: logicalDeviceId,
          reason: DeviceContextUnavailableReason.unknownProfile,
        );
      }
      final version = binding.capabilityVersion;
      final capability =
          version == null
              ? null
              : DeviceCapabilityCatalog.resolve(profileId, version: version);
      if (capability == null) {
        return DeviceContextUnavailable(
          logicalDeviceId: logicalDeviceId,
          reason: DeviceContextUnavailableReason.unsupportedCapabilityVersion,
        );
      }
      return DeviceContextAvailable(
        logicalDeviceId: logicalDeviceId,
        product: product,
        capability: capability,
        capabilitySource: DeviceCapabilitySource.bindingCache,
      );
    });
