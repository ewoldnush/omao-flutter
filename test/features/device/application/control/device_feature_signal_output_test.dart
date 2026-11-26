import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/connection/device_connection_store.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';
import 'package:omao_app/features/device/application/connection/device_usage_context.dart';
import 'package:omao_app/features/device/application/control/device_feature_signal_output.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:omao_app/features/device/application/control/device_signal_output_port.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';

void main() {
  test('device.feature-output.contracts.expose-target-bound-frames', () async {
    const target = DeviceSignalControlTarget(
      logicalDeviceId: 'device-1',
      connectionSessionId: 2,
    );
    final outputs = <DeviceFeatureSignalOutput>[
      _Output(target, DeviceOutputProducerId('preset')),
      _Output(target, DeviceOutputProducerId('resonance')),
      _Output(target, DeviceOutputProducerId('story')),
    ];

    for (final output in outputs) {
      expect(output.target, target);
      expect(output.producer.value, isNotEmpty);
      expect(
        (await output.submit(DeviceSignalFrame(levels: const {}))).isAccepted,
        isTrue,
      );
      expect((await output.submitIdle()).isAccepted, isTrue);
    }
  });

  test('device.connection-catalog.exposes-read-only-projections', () {
    final catalog = DeviceConnectionFacts(DeviceConnectionStoreState());

    expect(catalog.devices, isEmpty);
    expect(catalog.readyOutputDevices, isEmpty);
    expect(catalog.selectedDevice, isNull);
    expect(catalog.currentTarget.isAvailable, isFalse);
    expect(catalog.deviceOf('unknown'), isNull);
  });

  test('device.usage-context.no-selection-returns-typed-unavailable', () {
    final context = DeviceUsageContext.fromSelectedDevice(null);

    expect(context.availability, DeviceUsageAvailability.noSelectedDevice);
    expect(context.isAttributable, isFalse);
    expect(context.logicalDeviceId, isNull);
  });

  test('device.usage-context.captures-selected-runtime-snapshot', () {
    final context = DeviceUsageContext.fromSelectedDevice(
      const DeviceRuntimeSnapshot(
        logicalDeviceId: 'one-logical',
        connectionSessionId: 7,
        connectionState: DeviceConnectionState.ready,
        displayName: 'ONE',
        isOutputAvailable: true,
        product: OmaoProductId.omaoOne,
      ),
    );

    expect(context.availability, DeviceUsageAvailability.available);
    expect(context.isAttributable, isTrue);
    expect(context.logicalDeviceId, 'one-logical');
    expect(context.product, OmaoProductId.omaoOne);
    expect(context.displayName, 'ONE');
    expect(context.connectionSessionId, 7);
    expect(context.platformDeviceId, isNull);
    expect(context.serialNumber, isNull);
  });

  test(
    'device.usage-context.reads-selected-runtime-instead-of-legacy-store',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container
          .read(deviceRuntimeStoreProvider.notifier)
          .replace(
            DeviceRuntimeState(
              currentLogicalDeviceId: 'one-logical',
              devicesByLogicalDeviceId: const {
                'one-logical': DeviceRuntimeSnapshot(
                  logicalDeviceId: 'one-logical',
                  connectionSessionId: 7,
                  connectionState: DeviceConnectionState.ready,
                  displayName: 'ONE',
                  isOutputAvailable: true,
                  product: OmaoProductId.omaoOne,
                ),
              },
            ),
          );

      final context = container.read(deviceUsageContextProvider);

      expect(context.availability, DeviceUsageAvailability.available);
      expect(context.logicalDeviceId, 'one-logical');
      expect(context.connectionSessionId, 7);
    },
  );

  test('device.runtime-selection.requires-an-explicit-current-session', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container
        .read(deviceRuntimeStoreProvider.notifier)
        .replace(
          DeviceRuntimeState(
            devicesByLogicalDeviceId: const {
              'one': DeviceRuntimeSnapshot(
                logicalDeviceId: 'one',
                connectionSessionId: 1,
                connectionState: DeviceConnectionState.ready,
                displayName: 'ONE',
                isOutputAvailable: true,
                product: OmaoProductId.omaoOne,
              ),
            },
          ),
        );

    expect(container.read(selectedDeviceRuntimeProvider), isNull);
    expect(
      container.read(deviceUsageContextProvider).availability,
      DeviceUsageAvailability.noSelectedDevice,
    );
  });

  test('device.usage-context.selected-unready-runtime-is-typed', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container
        .read(deviceRuntimeStoreProvider.notifier)
        .replace(
          DeviceRuntimeState(
            currentLogicalDeviceId: 'one',
            devicesByLogicalDeviceId: const {
              'one': DeviceRuntimeSnapshot(
                logicalDeviceId: 'one',
                connectionSessionId: 3,
                connectionState: DeviceConnectionState.reconnecting,
                displayName: 'ONE',
                isOutputAvailable: false,
                product: OmaoProductId.omaoOne,
              ),
            },
          ),
        );

    final context = container.read(deviceUsageContextProvider);

    expect(context.availability, DeviceUsageAvailability.connectionNotReady);
    expect(context.logicalDeviceId, 'one');
    expect(context.connectionSessionId, 3);
  });

  test('device.usage-context.selected-output-unavailable-is-typed', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container
        .read(deviceRuntimeStoreProvider.notifier)
        .replace(
          DeviceRuntimeState(
            currentLogicalDeviceId: 'one',
            devicesByLogicalDeviceId: const {
              'one': DeviceRuntimeSnapshot(
                logicalDeviceId: 'one',
                connectionSessionId: 4,
                connectionState: DeviceConnectionState.ready,
                displayName: 'ONE',
                isOutputAvailable: false,
                product: OmaoProductId.omaoOne,
              ),
            },
          ),
        );

    expect(
      container.read(deviceUsageContextProvider).availability,
      DeviceUsageAvailability.outputUnavailable,
    );
  });
}

class _Output implements DeviceFeatureSignalOutput {
  _Output(this.target, this.producer);

  @override
  final DeviceSignalControlTarget target;

  @override
  final DeviceOutputProducerId producer;

  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async =>
      const DeviceOutputSubmissionResult.accepted();

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async =>
      const DeviceOutputSubmissionResult.accepted();
}
