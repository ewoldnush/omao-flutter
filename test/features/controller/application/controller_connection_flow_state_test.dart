import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/controller/application/providers/controller_connection_flow.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';

void main() {
  test('controller.connection-contracts.keep-ble-out-of-feature-read-models', () {
    final flowSource =
        File(
          'lib/features/controller/application/providers/controller_connection_flow.dart',
        ).readAsStringSync();
    final usageSource =
        File(
          'lib/features/controller/application/services/waveform_usage_log_service.dart',
        ).readAsStringSync();

    expect(flowSource.contains('managedConnections'), isFalse);
    expect(usageSource.contains('BleConnectionManager'), isFalse);
    expect(usageSource.contains('BleManagedConnection'), isFalse);
  });

  test(
    'controller.architecture.device-boundary.rejects-ble-compatibility-dependencies',
    () {
      const featureRoots = <String>[
        'lib/features/controller/application',
        'lib/features/controller/presentation',
        'lib/features/resonance/application',
        'lib/features/resonance/presentation',
        'lib/features/story/application',
        'lib/features/story/presentation',
      ];
      const prohibitedReferences = <String>[
        'BleManagedConnection',
        'BleOutputLease',
        'BleSignalArbitrator',
        'bleConnectionRegistryProvider',
        'bleConnectionManagerProvider',
        'core/bluetooth/ble_session_participant.dart',
        'core/bluetooth/profiles/',
        'ble_device_output_encoder.dart',
      ];

      for (final root in featureRoots) {
        for (final entity in Directory(root).listSync(recursive: true)) {
          if (entity is! File || !entity.path.endsWith('.dart')) continue;
          final source = entity.readAsStringSync();
          for (final prohibited in prohibitedReferences) {
            expect(
              source.contains(prohibited),
              isFalse,
              reason:
                  '${entity.path} must consume Device context/control/output '
                  'contracts instead of $prohibited.',
            );
          }
        }
      }
    },
  );

  test('controller.binding.compatibility-entry.remains-removed', () {
    const controllerProviderFiles = <String>[
      'lib/features/controller/application/providers/controller_providers.dart',
      'lib/features/controller/application/providers/controller_providers.g.dart',
    ];

    for (final sourceFile in controllerProviderFiles) {
      final source = File(sourceFile).readAsStringSync();
      expect(source.contains('deviceBindingsProvider'), isFalse);
      expect(source.contains('activeDeviceBindingProvider'), isFalse);
      expect(source.contains('getActiveDeviceBindings'), isFalse);
      expect(source.contains('getActiveDeviceBinding'), isFalse);
    }
  });

  test('controller.preset-control-state.hides-device-arbitration-facts', () {
    const sourceFile =
        'lib/features/controller/application/providers/controller_providers.dart';
    final source = File(sourceFile).readAsStringSync();
    final stateStart = source.indexOf('class PresetControlState');
    final stateEnd = source.indexOf(
      'class ControllerPresetOutputControl',
      stateStart,
    );
    final stateSource = source.substring(stateStart, stateEnd);

    expect(stateSource, contains('DeviceOutputGrantId? grantId'));
    for (final internalFact in const <String>[
      'DeviceOutputControlState',
      'activeOwner',
      'activeGrantId',
      'requestGeneration',
    ]) {
      expect(
        stateSource,
        isNot(contains(internalFact)),
        reason:
            'PresetControlState must publish only its own source projection, '
            'not Device arbitration facts.',
      );
    }
  });

  test(
    'feature.source-coordinators-are-the-only-raw-output-state-listeners',
    () {
      const featureRoots = <String>[
        'lib/features/controller',
        'lib/features/resonance',
        'lib/features/story',
      ];
      const rawStateReferences = <String>[
        'DeviceOutputControlState',
        'watchOutputState(',
      ];
      const rawStateProviders = <String>[
        'deviceOutputControlStateProvider',
        'deviceOutputSessionStateProvider',
      ];

      for (final root in featureRoots) {
        for (final entity in Directory(root).listSync(recursive: true)) {
          if (entity is! File || !entity.path.endsWith('.dart')) continue;
          final source = entity.readAsStringSync();
          for (final provider in rawStateProviders) {
            expect(
              source,
              isNot(contains(provider)),
              reason:
                  '${entity.path} must consume its source projection, not a raw '
                  'Device output-state provider.',
            );
          }
          final allowedRange = switch (entity.path) {
            'lib/features/controller/application/providers/'
                'controller_providers.dart' =>
              (
                start: source.indexOf('class ControllerPresetOutputControl'),
                end: source.indexOf('class ControllerSelectedDeviceContext'),
              ),
            'lib/features/resonance/application/services/'
                'resonance_output_coordinator.dart' =>
              (
                start: source.indexOf('class ResonanceOutputCoordinator'),
                end: source.indexOf('enum ResonanceTargetSyncStatus'),
              ),
            'lib/features/story/application/providers/story_providers.dart' => (
              start: source.indexOf(
                'final storyControlLeaseCoordinatorProvider',
              ),
              end: source.indexOf('@riverpod\nStoryRepository'),
            ),
            _ => null,
          };
          for (final reference in rawStateReferences) {
            var occurrence = source.indexOf(reference);
            while (occurrence != -1) {
              final isCoordinatorInternal =
                  allowedRange != null &&
                  occurrence >= allowedRange.start &&
                  occurrence < allowedRange.end;
              expect(
                isCoordinatorInternal,
                isTrue,
                reason:
                    '${entity.path} must not observe raw Device output state '
                    'outside its source coordinator.',
              );
              occurrence = source.indexOf(
                reference,
                occurrence + reference.length,
              );
            }
          }
        }
      }
    },
  );

  test('device.runtime-contracts.removes-global-current-selection', () {
    const runtimeFiles = <String>[
      'lib/features/device/application/connection/device_runtime_store.dart',
      'lib/features/device/application/connection/device_runtime_reducer.dart',
      'lib/features/device/application/connection/device_connection_orchestrator.dart',
    ];
    const removedReferences = <String>[
      'currentLogicalDeviceId',
      'RuntimeCurrentDeviceSelected',
      'selectCurrent(',
    ];

    for (final sourceFile in runtimeFiles) {
      final source = File(sourceFile).readAsStringSync();
      for (final removed in removedReferences) {
        expect(
          source.contains(removed),
          isFalse,
          reason: '$sourceFile must not restore a global current-device fact.',
        );
      }
    }
  });

  test('device.connection-contracts.keep-managed-handles-internal', () {
    const publicConnectionFiles = <String>[
      'lib/features/device/application/connection/device_runtime_catalog.dart',
      'lib/features/device/application/connection/device_runtime_store.dart',
    ];

    for (final sourceFile in publicConnectionFiles) {
      final source = File(sourceFile).readAsStringSync();
      expect(
        source.contains('final BleManagedConnection managedConnection'),
        isFalse,
        reason: '$sourceFile must publish scalar Device facts only.',
      );
      expect(
        source.contains('List<BleManagedConnection> get managedConnections'),
        isFalse,
        reason: '$sourceFile must not reopen the raw connection collection.',
      );
    }
  });

  test('controller.connection.product-view.hides-other-connected-product', () {
    const global = ControllerConnectionFlowState();
    final catalog = _RuntimeCatalog([
      _runtime('one-a', 'OMAO-ONE 测试设备', OmaoProductId.omaoOne),
    ]);

    final one = global.productView(OmaoProductId.omaoOne, catalog);
    final mio = global.productView(OmaoProductId.omaoMio, catalog);

    expect(one.isConnected, isTrue);
    expect(one.deviceName, 'OMAO-ONE 测试设备');
    expect(mio.isConnected, isFalse);
    expect(mio.deviceName, 'OMAO');
  });

  test(
    'controller.connection.product-view.never-falls-back-to-feature-connection-facts',
    () {
      const staleFeatureState = ControllerConnectionFlowState(
        deviceName: 'stale ONE',
        batteryLevel: 99,
        connectionStatus: DeviceConnectionStatus.connected,
      );

      final view = staleFeatureState.productView(
        OmaoProductId.omaoOne,
        const _RuntimeCatalog([]),
      );

      expect(view.isConnected, isFalse);
      expect(view.connectionStatus, DeviceConnectionStatus.disconnected);
      expect(view.deviceName, 'OMAO');
      expect(view.batteryLevel, 0);
      expect(view.productLogicalDeviceId, isNull);
      expect(view.isSelectedControlTarget, isFalse);
    },
  );

  test('controller.connection.product-view.exposes-only-own-operation', () {
    const global = ControllerConnectionFlowState(
      connectionStatus: DeviceConnectionStatus.connecting,
      isSearching: true,
      operationProduct: OmaoProductId.omaoMio,
    );

    const catalog = _RuntimeCatalog([]);
    final one = global.productView(OmaoProductId.omaoOne, catalog);
    final mio = global.productView(OmaoProductId.omaoMio, catalog);

    expect(one.connectionStatus, DeviceConnectionStatus.disconnected);
    expect(mio.connectionStatus, DeviceConnectionStatus.connecting);
    expect(mio.isConnecting, isTrue);
  });

  test('controller.connection.product-view.projects-device-disconnecting', () {
    const global = ControllerConnectionFlowState();
    final catalog = _RuntimeCatalog([
      _runtime(
        'mio-a',
        'MIO-A',
        OmaoProductId.omaoMio,
        connectionState: DeviceConnectionState.disconnecting,
        isOutputAvailable: false,
      ),
    ]);

    final one = global.productView(OmaoProductId.omaoOne, catalog);
    final mio = global.productView(OmaoProductId.omaoMio, catalog);

    expect(one.connectionStatus, DeviceConnectionStatus.disconnected);
    expect(mio.deviceName, 'MIO-A');
    expect(mio.isConnected, isFalse);
    expect(mio.connectionStatus, DeviceConnectionStatus.disconnecting);
  });

  test('controller.connection.product-view.keeps-products-independent', () {
    final oneConnection = _runtime('one-a', 'ONE-A', OmaoProductId.omaoOne);
    final mioConnection = _runtime('mio-a', 'MIO-A', OmaoProductId.omaoMio);
    const global = ControllerConnectionFlowState();
    final catalog = _RuntimeCatalog([oneConnection, mioConnection]);
    final one = global.productView(OmaoProductId.omaoOne, catalog);
    final mio = global.productView(OmaoProductId.omaoMio, catalog);

    expect(one.isConnected, isTrue);
    expect(one.deviceName, 'ONE-A');
    expect(one.isSelectedControlTarget, isTrue);
    expect(mio.isConnected, isTrue);
    expect(mio.deviceName, 'MIO-A');
    expect(mio.isSelectedControlTarget, isTrue);
  });

  test(
    'controller.connection.product-view.blocks-conflicting-product-devices',
    () {
      final oneA = _runtime('one-a', 'ONE-A', OmaoProductId.omaoOne);
      final oneB = _runtime('one-b', 'ONE-B', OmaoProductId.omaoOne);

      final view = const ControllerConnectionFlowState().productView(
        OmaoProductId.omaoOne,
        _RuntimeCatalog([oneA, oneB]),
      );

      expect(view.hasConflictingDevices, isTrue);
      expect(view.isConnected, isFalse);
      expect(view.productLogicalDeviceId, isNull);
    },
  );
  test('controller.preset-output-control.owns-a-fixed-device-owner', () {
    final source =
        File(
          'lib/features/controller/application/providers/'
          'controller_providers.dart',
        ).readAsStringSync();

    expect(source, contains('owner: DeviceOutputOwner.preset'));
    expect(
      source,
      isNot(contains('setEnabled(bool enabled, DeviceOutputOwner')),
    );
  });
}

class _RuntimeCatalog implements DeviceConnectionRuntimeCatalog {
  const _RuntimeCatalog(this.devices);

  @override
  final List<DeviceRuntimeSnapshot> devices;

  @override
  List<DeviceRuntimeSnapshot> get readyOutputDevices =>
      devices.where((device) => device.isOutputAvailable).toList();

  @override
  DeviceRuntimeSnapshot? deviceOf(String logicalDeviceId) {
    for (final device in devices) {
      if (device.logicalDeviceId == logicalDeviceId) return device;
    }
    return null;
  }

  @override
  DeviceConnectionAvailability availabilityOf(String logicalDeviceId) {
    final runtime = deviceOf(logicalDeviceId);
    return runtime == null
        ? const DeviceConnectionUnavailable(
          reason: DeviceConnectionUnavailableReason.unknown,
          connectionSessionId: null,
        )
        : DeviceConnectionAvailable(runtime);
  }
}

DeviceRuntimeSnapshot _runtime(
  String logicalDeviceId,
  String displayName,
  OmaoProductId product, {
  DeviceConnectionState connectionState = DeviceConnectionState.ready,
  bool isOutputAvailable = true,
}) => DeviceRuntimeSnapshot(
  logicalDeviceId: logicalDeviceId,
  connectionSessionId: 1,
  connectionState: connectionState,
  displayName: displayName,
  isOutputAvailable: isOutputAvailable,
  product: product,
);
