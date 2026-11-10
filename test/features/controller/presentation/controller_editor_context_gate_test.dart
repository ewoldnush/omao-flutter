import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/features/controller/presentation/models/controller_editor_route_context.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_editor_context_gate.dart';
import 'package:omao_app/features/device/application/connection/device_context_provider.dart';
import 'package:omao_app/features/device/domain/models/device_capability.dart';
import 'package:omao_app/features/device/domain/models/device_context.dart';

void main() {
  testWidgets('controller.editor.offline-one.allows-supported-channel', (tester) async {
    final device = DeviceContext(
      logicalDeviceId: 'one',
      configurationScope: 'omao_one',
      capability: DeviceCapability(
        supportedChannels: [WaveformChannel.swing, WaveformChannel.vibration],
        version: 1,
      ),
      capabilitySource: DeviceCapabilitySource.bindingCache,
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [deviceContextProvider('one').overrideWith((ref) async => device)],
      child: const MaterialApp(home: ControllerEditorContextGate(
        routeContext: ControllerEditorRouteContext(
          logicalDeviceId: 'one', scope: ConfigurationScope.omaoOne,
          channel: WaveformChannel.vibration,
        ),
        child: Text('editor'),
      )),
    ));
    await tester.pumpAndSettle();
    expect(find.text('editor'), findsOneWidget);
  });

  testWidgets('controller.editor.invalid-capability.blocks-access', (tester) async {
    final device = DeviceContext(
      logicalDeviceId: 'one',
      configurationScope: 'omao_one',
      capability: DeviceCapability(supportedChannels: [WaveformChannel.vibration], version: 1),
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [deviceContextProvider('one').overrideWith((ref) async => device)],
      child: const MaterialApp(home: ControllerEditorContextGate(
        routeContext: ControllerEditorRouteContext(
          logicalDeviceId: 'one', scope: ConfigurationScope.omaoOne,
          channel: WaveformChannel.swing,
        ),
        child: Text('editor'),
      )),
    ));
    await tester.pumpAndSettle();
    expect(find.text('editor'), findsNothing);
    expect(find.text('设备配置暂不可用，请重新连接设备'), findsOneWidget);
  });

  testWidgets('controller.editor.mio-scope.blocks-unisolated-storage', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: ControllerEditorContextGate(
      routeContext: ControllerEditorRouteContext(
        logicalDeviceId: 'mio', scope: ConfigurationScope.omaoMio,
        channel: WaveformChannel.vibration,
      ),
      child: Text('editor'),
    ))));
    expect(find.text('editor'), findsNothing);
    expect(find.text('该设备配置功能尚未开放'), findsOneWidget);
  });
}
