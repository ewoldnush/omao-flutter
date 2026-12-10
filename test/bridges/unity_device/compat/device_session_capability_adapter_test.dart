import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/bridges/unity_device/compat/device_session_capability_adapter.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/connection/device_context_provider.dart';
import 'package:omao_app/features/device/application/facts/device_profile_fact_catalog.dart';
import 'package:omao_app/features/device/domain/models/device_capability.dart';

void main() {
  test('bridge.capability.session.copies-frozen-facts', () {
    final source = DeviceContextRuntimeSource(
      connectionSessionId: 7,
      profileFacts: DeviceProfileFacts(
        profileId: 'test',
        product: OmaoProductId.omaoMio,
        capability: DeviceCapability.create(
          supportedChannels: [WaveformChannel.vibration],
          version: 2,
        ),
        telemetrySupport: const DeviceProfileTelemetrySupport(
          batteryLevel: false,
          remainingTime: false,
        ),
      ),
      activeConnectionsForProduct: 1,
    );
    final container = ProviderContainer(
      overrides: [
        deviceContextRuntimeSourceProvider(
          'device',
        ).overrideWith((ref) => source),
      ],
    );
    addTearDown(container.dispose);
    final snapshot = container.read(deviceSessionCapabilityProvider('device'))!;
    expect(snapshot.connectionSessionId, 7);
    expect(snapshot.capabilityVersion, 2);
    expect(snapshot.supportedChannels, {WaveformChannel.vibration});
    expect(
      () => snapshot.supportedChannels.add(WaveformChannel.swing),
      throwsUnsupportedError,
    );
  });

  test('bridge.capability.missing-facts.stays-unavailable', () {
    final container = ProviderContainer(
      overrides: [
        deviceContextRuntimeSourceProvider('device').overrideWith(
          (ref) => const DeviceContextRuntimeSource(
            connectionSessionId: 7,
            profileFacts: null,
            activeConnectionsForProduct: 0,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(deviceSessionCapabilityProvider('device')), isNull);
  });
}
