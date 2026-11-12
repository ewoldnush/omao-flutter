import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/configuration_scope.dart';
import '../../../device/application/connection/device_context_provider.dart';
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
    // The MIO editor surface is not enabled yet; storage scope isolation does
    // not by itself expose an editing UI for a product without one.
    if (routeContext.scope != ConfigurationScope.omaoOne) {
      return const _EditorUnavailable(message: '该设备配置功能尚未开放');
    }
    return ref
        .watch(deviceContextProvider(routeContext.logicalDeviceId))
        .when(
          loading:
              () => const Scaffold(
                body: Center(child: CircularProgressIndicator()),
              ),
          error: (_, __) => const _EditorUnavailable(),
          data: (device) {
            if (device.configurationScope != routeContext.scope.storageCode ||
                device.capability?.supportsChannel(routeContext.channel) !=
                    true) {
              return const _EditorUnavailable();
            }
            return child;
          },
        );
  }
}

class _EditorUnavailable extends StatelessWidget {
  const _EditorUnavailable({this.message = '设备配置暂不可用，请重新连接设备'});

  final String message;

  @override
  Widget build(BuildContext context) =>
      Scaffold(appBar: AppBar(), body: Center(child: Text(message)));
}
