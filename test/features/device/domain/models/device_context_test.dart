import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/domain/models/device_capability.dart';
import 'package:omao_app/features/device/domain/models/device_context.dart';

void main() {
  final capability = DeviceCapability(
    supportedChannels: const [WaveformChannel.vibration],
    version: 1,
  );

  test('device.context.constructor.rejects-inconsistent-facts', () {
    DeviceContext valid({
      String logicalDeviceId = 'mio-1',
      DeviceCapability? deviceCapability,
      DeviceCapabilitySource? capabilitySource,
      String? configurationScope,
      DeviceContextConnectionState connectionState =
          DeviceContextConnectionState.offline,
      bool isOutputAvailable = false,
      int? connectionSessionId,
      DeviceContextUnavailableReason? unavailableReason,
    }) => DeviceContext(
      logicalDeviceId: logicalDeviceId,
      product: OmaoProductId.omaoMio,
      capability: deviceCapability,
      capabilitySource: capabilitySource,
      configurationScope: configurationScope,
      connectionState: connectionState,
      isOutputAvailable: isOutputAvailable,
      connectionSessionId: connectionSessionId,
      unavailableReason: unavailableReason,
    );

    expect(() => valid(logicalDeviceId: '  '), throwsArgumentError);
    expect(() => valid(deviceCapability: capability), throwsArgumentError);
    expect(
      () => valid(capabilitySource: DeviceCapabilitySource.bindingCache),
      throwsArgumentError,
    );
    expect(
      () => valid(
        deviceCapability: capability,
        capabilitySource: DeviceCapabilitySource.bindingCache,
      ),
      throwsArgumentError,
    );
    expect(
      () => valid(
        deviceCapability: capability,
        capabilitySource: DeviceCapabilitySource.confirmedConnection,
        configurationScope:
            ConfigurationScope.forProduct(OmaoProductId.omaoMio).storageCode,
        isOutputAvailable: true,
      ),
      throwsArgumentError,
    );
    expect(
      () => valid(
        deviceCapability: capability,
        capabilitySource: DeviceCapabilitySource.confirmedConnection,
        configurationScope:
            ConfigurationScope.forProduct(OmaoProductId.omaoMio).storageCode,
        connectionState: DeviceContextConnectionState.ready,
        connectionSessionId: 1,
        unavailableReason: DeviceContextUnavailableReason.unknownProfile,
      ),
      throwsArgumentError,
    );
  });
}
