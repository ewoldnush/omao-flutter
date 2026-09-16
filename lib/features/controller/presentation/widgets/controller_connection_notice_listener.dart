import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/platform/unity_surface_visibility.dart';
import '../../../../core/router/app_router.dart';
import '../../../../shared/widgets/top_banner_toast.dart';
import '../../application/providers/controller_connection_flow.dart';

/// Presents controller connection information on every Flutter surface.
///
/// Scan results are produced by the controller flow, but the flow may finish
/// after its originating page has been left. Keeping this listener at the app
/// root prevents page ownership from deciding whether feedback is visible.
/// Unity owns its foreground feedback, so messages are consumed but hidden
/// while the Unity surface is visible.
class ControllerConnectionNoticeListener extends ConsumerStatefulWidget {
  const ControllerConnectionNoticeListener({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<ControllerConnectionNoticeListener> createState() =>
      _ControllerConnectionNoticeListenerState();
}

class _ControllerConnectionNoticeListenerState
    extends ConsumerState<ControllerConnectionNoticeListener> {
  @override
  void initState() {
    super.initState();
    ref.listenManual<ControllerConnectionFlowState>(
      controllerConnectionFlowProvider,
      (previous, next) {
        final message = next.infoMessage;
        if (message == null || message == previous?.infoMessage) return;

        // Consume first so a route rebuild or a Unity/Flutter transition
        // cannot replay a stale scan result.
        ref.read(controllerConnectionFlowProvider.notifier).clearInfo();
        if (ref.read(unitySurfaceVisibleProvider)) return;

        final navigator = rootNavigatorKey.currentState;
        final overlay = navigator?.overlay;
        if (overlay == null || !overlay.mounted) return;
        final topPadding =
            MediaQuery.maybeOf(navigator!.context)?.padding.top ?? 0;
        TopBannerToast.showOnOverlay(
          overlay,
          message: message,
          isError: false,
          topPadding: topPadding,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
