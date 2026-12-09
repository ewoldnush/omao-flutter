import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/controller/application/models/background_control_models.dart';
import 'package:omao_app/features/controller/application/providers/background_control_coordinator_provider.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/providers/controller_connection_flow.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_target_provider.dart';
import 'package:omao_app/features/device/domain/models/device_capability.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';
import 'package:omao_app/features/device/domain/models/device_context.dart';

DeviceRuntimeSnapshot _device(OmaoProductId id) => DeviceRuntimeSnapshot(
  product: id,
  logicalDeviceId: id.name,
  connectionSessionId: 1,
  displayName: id.name,
  isOutputAvailable: true,
  connectionState: DeviceConnectionState.ready,
);

class _Catalog implements DeviceConnectionRuntimeCatalog {
  _Catalog(this.devices);
  @override
  final List<DeviceRuntimeSnapshot> devices;
  @override
  List<DeviceRuntimeSnapshot> get readyOutputDevices => devices;
  @override
  DeviceRuntimeSnapshot? deviceOf(String id) =>
      devices.where((d) => d.logicalDeviceId == id).firstOrNull;
  @override
  DeviceConnectionAvailability availabilityOf(String id) =>
      throw UnimplementedError();
}

class _Flow extends ControllerConnectionFlowController {
  @override
  ControllerConnectionFlowState build() =>
      const ControllerConnectionFlowState();
}

class _One extends OneControllerStateNotifier {
  @override
  OneControllerUiState build() => OneControllerUiState(
    logicalDeviceId: OmaoProductId.omaoOne.name,
    connectionSessionId: 1,
    vibrationIntensity: 33,
  );
}

class _Mio extends MioControllerStateNotifier {
  @override
  MioControllerUiState build() => MioControllerUiState(
    logicalDeviceId: OmaoProductId.omaoMio.name,
    connectionSessionId: 1,
    isSelectedTarget: true,
    intensity: 33,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'controller.background-window.products.sync-membership-through-owner',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('com.omao/background_control');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final backgroundRequested = Completer<void>();
      final completeBackground = Completer<void>();
      final snapshots = <Map<Object?, Object?>>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'isOverlayPermissionGranted':
            return true;
          case 'showFloatingWindow':
          case 'syncFloatingUi':
            snapshots.add(Map<Object?, Object?>.from(call.arguments as Map));
            return true;
          case 'moveAppToBackground':
            backgroundRequested.complete();
            await completeBackground.future;
            return null;
        }
        return null;
      });
      final lifecycle = SessionLifecycle()..beginSession('account');
      addTearDown(lifecycle.dispose);
      final devices = StateProvider<List<DeviceRuntimeSnapshot>>(
        (ref) => [_device(OmaoProductId.omaoOne)],
      );
      final container = ProviderContainer(
        overrides: [
          sessionLifecycleProvider.overrideWithValue(lifecycle),
          deviceConnectionRuntimeCatalogProvider.overrideWith(
            (ref) => _Catalog(ref.watch(devices)),
          ),
          controllerConnectionFlowProvider.overrideWith(_Flow.new),
          oneControllerStateNotifierProvider.overrideWith(_One.new),
          mioControllerStateNotifierProvider.overrideWith(_Mio.new),
          for (final id in OmaoProductId.values)
            controllerProductDeviceContextProvider(id).overrideWith((ref) {
              final runtime =
                  ref.watch(devices).where((d) => d.product == id).firstOrNull;
              if (runtime == null) {
                return const ControllerSelectedDeviceContext(
                  logicalDeviceId: null,
                  runtime: null,
                  target: DeviceTargetUnavailable(
                    DeviceTargetUnavailableReason.deviceMissing,
                  ),
                  context: null,
                );
              }
              return ControllerSelectedDeviceContext(
                logicalDeviceId: runtime.logicalDeviceId,
                runtime: runtime,
                target: DeviceTargetAvailable(
                  product: id,
                  target: DeviceSignalControlTarget(
                    logicalDeviceId: runtime.logicalDeviceId,
                    connectionSessionId: 1,
                  ),
                ),
                context: AsyncData(
                  DeviceContextAvailable(
                    logicalDeviceId: runtime.logicalDeviceId,
                    product: id,
                    capability: DeviceCapability.create(
                      supportedChannels:
                          id == OmaoProductId.omaoOne
                              ? WaveformChannel.values
                              : [WaveformChannel.vibration],
                      version: 1,
                    ),
                    capabilitySource:
                        DeviceCapabilitySource.confirmedConnection,
                  ),
                ),
              );
            }),
        ],
      );
      addTearDown(container.dispose);
      final owner = container.read(
        backgroundControlCoordinatorProvider.notifier,
      );
      final enabling = owner.requestEnable(OmaoProductId.omaoOne);
      await backgroundRequested.future;
      final token = owner.permissionToken!;
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall('onFloatingHostVisibilityChanged', {
            'sessionGeneration': token.$1,
            'activationGeneration': token.$2,
            'visibility': 'background',
          }),
        ),
        (_) {},
      );
      completeBackground.complete();
      await enabling;
      expect(
        container.read(backgroundControlCoordinatorProvider).phase,
        BackgroundControlPhase.on,
      );

      container.read(devices.notifier).state = [_device(OmaoProductId.omaoMio)];
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      final last = snapshots.last;
      final members = (last['products'] as List).cast<Map>();
      expect(members.map((p) => p['productId']), ['omao_one', 'omao_mio']);
      expect(members.first['connectionStatus'], 'disconnected');
      expect(members.first['logicalDeviceId'], isNull);
      expect(members.last['connectionStatus'], 'connected');
      expect((members.last['channels'] as List).single['intensity'], 33);
      await owner.close();
    },
  );
}
