import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/domain/models/device_capability.dart';
import 'package:omao_app/features/device/domain/models/device_context.dart';

void main() {
  test('device.context.available-derives-scope-and-preserves-facts', () {
    final context = DeviceContextAvailable(
      logicalDeviceId: 'mio-1',
      product: OmaoProductId.omaoMio,
      capability: DeviceCapability.create(
        supportedChannels: const <WaveformChannel>[WaveformChannel.vibration],
        version: 1,
      ),
      capabilitySource: DeviceCapabilitySource.bindingCache,
    );

    expect(context.configurationScope, ConfigurationScope.omaoMio);
    expect(context.capabilitySource, DeviceCapabilitySource.bindingCache);
    expect(context.product, OmaoProductId.omaoMio);
    expect(
      context.capability.supportsChannel(WaveformChannel.vibration),
      isTrue,
    );
  });

  test('device.context.available-exposes-confirmed-facts', () {
    final context = DeviceContextAvailable(
      logicalDeviceId: 'one-1',
      product: OmaoProductId.omaoOne,
      capability: DeviceCapability.create(
        supportedChannels: const <WaveformChannel>[
          WaveformChannel.swing,
          WaveformChannel.vibration,
        ],
        version: 1,
      ),
      capabilitySource: DeviceCapabilitySource.confirmedConnection,
    );

    expect(context.configurationScope, ConfigurationScope.omaoOne);
    expect(
      context.capabilitySource,
      DeviceCapabilitySource.confirmedConnection,
    );
    expect(context.capability.supportsChannel(WaveformChannel.swing), isTrue);
  });

  test('device.context.unavailable-exposes-only-a-typed-reason', () {
    const context = DeviceContextUnavailable(
      logicalDeviceId: 'one-1',
      reason: DeviceContextUnavailableReason.unknownProfile,
    );

    expect(context.logicalDeviceId, 'one-1');
    expect(context.reason, DeviceContextUnavailableReason.unknownProfile);
    expect(context, isA<DeviceContext>());
  });
}
