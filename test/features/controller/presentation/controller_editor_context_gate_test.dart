import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/controller/presentation/models/controller_editor_route_context.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_editor_context_gate.dart';
import 'package:omao_app/features/device/application/connection/device_context_provider.dart';
import 'package:omao_app/features/device/domain/models/device_capability.dart';
import 'package:omao_app/features/device/domain/models/device_context.dart';

void main() {
  testWidgets('device.context.offline.permits-config-only', (tester) async {
    final device = _context(
      logicalDeviceId: 'mio-offline',
      product: OmaoProductId.omaoMio,
      channels: const [WaveformChannel.vibration],
      source: DeviceCapabilitySource.bindingCache,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deviceContextProvider(
            'mio-offline',
          ).overrideWith((ref) async => device),
        ],
        child: const MaterialApp(
          home: ControllerEditorContextGate(
            routeContext: ControllerEditorRouteContext(
              logicalDeviceId: 'mio-offline',
              scope: ConfigurationScope.omaoMio,
              channel: WaveformChannel.vibration,
            ),
            child: Text('offline MIO editor'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Binding-cache capability permits local configuration routes. Runtime
    // output eligibility is intentionally queried through the target API.
    expect(find.text('offline MIO editor'), findsOneWidget);
  });

  testWidgets('controller.editor.offline-one.allows-supported-channel', (
    tester,
  ) async {
    final device = _context(
      logicalDeviceId: 'one',
      product: OmaoProductId.omaoOne,
      channels: const [WaveformChannel.swing, WaveformChannel.vibration],
      source: DeviceCapabilitySource.bindingCache,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deviceContextProvider('one').overrideWith((ref) async => device),
        ],
        child: const MaterialApp(
          home: ControllerEditorContextGate(
            routeContext: ControllerEditorRouteContext(
              logicalDeviceId: 'one',
              scope: ConfigurationScope.omaoOne,
              channel: WaveformChannel.vibration,
            ),
            child: Text('editor'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('editor'), findsOneWidget);
  });

  testWidgets('controller.editor.invalid-capability.blocks-access', (
    tester,
  ) async {
    final device = _context(
      logicalDeviceId: 'one',
      product: OmaoProductId.omaoOne,
      channels: const [WaveformChannel.vibration],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deviceContextProvider('one').overrideWith((ref) async => device),
        ],
        child: const MaterialApp(
          home: ControllerEditorContextGate(
            routeContext: ControllerEditorRouteContext(
              logicalDeviceId: 'one',
              scope: ConfigurationScope.omaoOne,
              channel: WaveformChannel.swing,
            ),
            child: Text('editor'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('editor'), findsNothing);
    expect(find.text('设备配置暂不可用，请重新连接设备'), findsOneWidget);
  });

  testWidgets('controller.editor.mio-scope.allows-vibration-only-device', (
    tester,
  ) async {
    final device = _context(
      logicalDeviceId: 'mio',
      product: OmaoProductId.omaoMio,
      channels: const [WaveformChannel.vibration],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deviceContextProvider('mio').overrideWith((ref) async => device),
        ],
        child: const MaterialApp(
          home: ControllerEditorContextGate(
            routeContext: ControllerEditorRouteContext(
              logicalDeviceId: 'mio',
              scope: ConfigurationScope.omaoMio,
              channel: WaveformChannel.vibration,
            ),
            child: Text('editor'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('editor'), findsOneWidget);
  });

  testWidgets('controller.editor.mio-scope.rejects-unsupported-swing', (
    tester,
  ) async {
    final device = _context(
      logicalDeviceId: 'mio',
      product: OmaoProductId.omaoMio,
      channels: const [WaveformChannel.vibration],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deviceContextProvider('mio').overrideWith((ref) async => device),
        ],
        child: const MaterialApp(
          home: ControllerEditorContextGate(
            routeContext: ControllerEditorRouteContext(
              logicalDeviceId: 'mio',
              scope: ConfigurationScope.omaoMio,
              channel: WaveformChannel.swing,
            ),
            child: Text('editor'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('editor'), findsNothing);
    expect(find.text('设备配置暂不可用，请重新连接设备'), findsOneWidget);
  });
}

DeviceContextAvailable _context({
  required String logicalDeviceId,
  required OmaoProductId product,
  required List<WaveformChannel> channels,
  DeviceCapabilitySource source = DeviceCapabilitySource.confirmedConnection,
}) => DeviceContextAvailable(
  logicalDeviceId: logicalDeviceId,
  product: product,
  capability: DeviceCapability.create(supportedChannels: channels, version: 1),
  capabilitySource: source,
);
