import '../../domain/models/device_capability.dart';
import '../facts/device_profile_fact_catalog.dart';

/// Business capability definitions indexed by confirmed profile identity.
class DeviceCapabilityCatalog {
  const DeviceCapabilityCatalog._();

  static const _facts = DeviceProfileFactCatalog();

  static DeviceCapability? resolve(String profileId, {int? version}) =>
      (version == null
              ? _facts.resolveConfirmed(profileId)
              : _facts.resolveBinding(profileId, version))
          ?.capability;
}
