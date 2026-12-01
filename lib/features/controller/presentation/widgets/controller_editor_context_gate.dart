import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../device/application/connection/device_context_provider.dart';
import '../../../device/domain/models/device_context.dart';
import '../models/controller_editor_route_context.dart';

/// Revalidates route identity instead of trusting an old capability snapshot.
class ControllerEditorContextGate extends ConsumerWidget {
  const ControllerEditorContextGate({
    required this.routeContext,
    required this.child,
    super.key,
  });

  final ControllerEditorRouteContext routeContext;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final logicalDeviceId = routeContext.logicalDeviceId;
    if (logicalDeviceId == null) return child;
    return ref
        .watch(deviceContextProvider(logicalDeviceId))
        .when(
          loading:
              () => const Scaffold(
                body: Center(child: CircularProgressIndicator()),
              ),
          error: (_, __) => const _EditorUnavailable(),
          data:
              (device) => switch (device) {
                DeviceContextAvailable() =>
                  device.configurationScope == routeContext.scope &&
                          device.capability.supportsChannel(
                            routeContext.channel,
                          )
                      ? child
                      : const _EditorUnavailable(),
                DeviceContextUnavailable() => const _EditorUnavailable(),
              },
        );
  }
}

class _EditorUnavailable extends StatelessWidget {
  const _EditorUnavailable();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(),
    body: const Center(child: Text('设备配置暂不可用，请重新连接设备')),
  );
}
