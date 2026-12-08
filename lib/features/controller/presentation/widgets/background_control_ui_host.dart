import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/session/session_lifecycle.dart';
import '../../../../shared/widgets/top_banner_toast.dart';
import '../../application/models/background_control_models.dart';
import '../../application/providers/background_control_coordinator_provider.dart';
import 'android_overlay_permission_sheet.dart';

/// Owns overlay permission and recovery UI independently of product routes.
class BackgroundControlUiHost extends ConsumerStatefulWidget {
  const BackgroundControlUiHost({
    super.key,
    required this.navigatorKey,
    required this.child,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  ConsumerState<BackgroundControlUiHost> createState() =>
      _BackgroundControlUiHostState();
}

class _BackgroundControlUiHostState
    extends ConsumerState<BackgroundControlUiHost> {
  late final BackgroundControlCoordinatorOwner _owner;
  late final StreamSubscription<BackgroundControlUiEvent> _events;
  ModalBottomSheetRoute<bool>? _permissionRoute;
  (int, int)? _permissionToken;
  (int, int)? _ownedPermissionToken;
  Route<void>? _recoveryRoute;
  bool _recoveryPending = false;
  bool _pendingRecoveryIsAutomatic = false;

  @override
  void initState() {
    super.initState();
    _owner = ref.read(backgroundControlCoordinatorProvider.notifier);
    _events = _owner.events.listen(_onEvent);
    ref.listenManual<BackgroundDeviceControlUiState>(
      backgroundControlCoordinatorProvider,
      (previous, next) {
        if (next.phase ==
            BackgroundControlPhase.awaitingPermissionConfirmation) {
          _ownedPermissionToken = _owner.permissionToken;
        } else if (next.phase !=
            BackgroundControlPhase.awaitingSystemPermission) {
          _ownedPermissionToken = null;
        }
        _schedulePermissionReconcile();
        if (next.phase == BackgroundControlPhase.cleanupFailed &&
            previous?.phase != BackgroundControlPhase.cleanupFailed) {
          _scheduleRecovery(automatic: true);
        } else if (next.phase != BackgroundControlPhase.cleanupFailed) {
          _dismissRecovery();
        }
      },
      fireImmediately: true,
    );
  }

  void _dismissRecovery() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          ref.read(backgroundControlCoordinatorProvider).phase ==
              BackgroundControlPhase.cleanupFailed) {
        return;
      }
      final route = _recoveryRoute;
      _recoveryRoute = null;
      if (route != null && route.isActive) route.navigator?.removeRoute(route);
    });
  }

  @override
  void dispose() {
    unawaited(_events.cancel());
    unawaited(_owner.permissionHostDestroyed(_ownedPermissionToken));
    super.dispose();
  }

  void _schedulePermissionReconcile() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final waiting =
          ref.read(backgroundControlCoordinatorProvider).phase ==
          BackgroundControlPhase.awaitingPermissionConfirmation;
      final token = _owner.permissionToken;
      final route = _permissionRoute;
      if (route != null && (!waiting || token != _permissionToken)) {
        _permissionRoute = null;
        _permissionToken = null;
        if (route.isActive) route.navigator?.removeRoute(route);
      }
      if (waiting && token != null && _permissionRoute == null) {
        _showPermission(token);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _showPermission((int, int) token) async {
    final navigator = widget.navigatorKey.currentState;
    if (navigator == null || !navigator.mounted) {
      if (_owner.permissionToken == token) await _owner.close();
      return;
    }
    final route = AndroidOverlayPermissionSheet.createRoute(navigator.context);
    _permissionRoute = route;
    _permissionToken = token;
    final confirmed = await navigator.push(route);
    if (identical(_permissionRoute, route)) {
      _permissionRoute = null;
      _permissionToken = null;
    }
    if (!mounted ||
        _owner.permissionToken != token ||
        ref.read(backgroundControlCoordinatorProvider).phase !=
            BackgroundControlPhase.awaitingPermissionConfirmation) {
      return;
    }
    if (confirmed == true) {
      await _owner.confirmPermission();
    } else {
      await _owner.close();
    }
  }

  void _onEvent(BackgroundControlUiEvent event) {
    if (event.recoveryRequested) {
      _scheduleRecovery();
      return;
    }
    final failure = event.failure;
    if (failure == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          ref.read(sessionLifecycleProvider).activeLease?.generation !=
              event.generation) {
        return;
      }
      final navigator = widget.navigatorKey.currentState;
      final overlay = navigator?.overlay;
      if (overlay == null) return;
      final message = switch (failure) {
        BackgroundControlFailure.activation => '开启悬浮控制失败',
        BackgroundControlFailure.permissionSettings => '无法打开悬浮窗权限设置',
        BackgroundControlFailure.synchronization => '同步失败，请重新开启悬浮控制',
        BackgroundControlFailure.permissionRevoked => '悬浮窗权限已关闭',
        BackgroundControlFailure.windowUnavailable => '悬浮窗已失效，请重新开启',
      };
      TopBannerToast.showOnOverlay(
        overlay,
        message: message,
        topPadding: MediaQuery.maybeOf(navigator!.context)?.padding.top ?? 0,
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _scheduleRecovery({bool automatic = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          ref.read(backgroundControlCoordinatorProvider).phase !=
              BackgroundControlPhase.cleanupFailed) {
        return;
      }
      final existing = _recoveryRoute;
      if (existing != null) {
        if (!existing.isCurrent) {
          _recoveryPending = true;
          _pendingRecoveryIsAutomatic = automatic;
        }
        return;
      }
      final navigator = widget.navigatorKey.currentState;
      if (navigator == null || !navigator.mounted) return;
      if (automatic && !_owner.takeCleanupPrompt()) return;
      late final DialogRoute<void> route;
      route = DialogRoute<void>(
        context: navigator.context,
        builder:
            (dialogContext) => AlertDialog(
              title: const Text('悬浮窗清理失败'),
              content: const Text('可以重试清理，或完全退出应用后重新打开。暂不处理不会影响其他功能。'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('暂不处理'),
                ),
                TextButton(
                  onPressed: () {
                    Navigator.pop(dialogContext);
                    _showRestartInstructions();
                  },
                  child: const Text('重启说明'),
                ),
                TextButton(
                  onPressed: () {
                    Navigator.pop(dialogContext);
                    unawaited(_owner.retryCleanup());
                  },
                  child: const Text('重试清理'),
                ),
              ],
            ),
      );
      _recoveryRoute = route;
      unawaited(
        navigator.push(route).whenComplete(() {
          if (identical(_recoveryRoute, route)) _recoveryRoute = null;
          if (_recoveryPending) {
            _recoveryPending = false;
            final automatic = _pendingRecoveryIsAutomatic;
            _pendingRecoveryIsAutomatic = false;
            if (mounted) _scheduleRecovery(automatic: automatic);
          }
        }),
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _showRestartInstructions() {
    final navigator = widget.navigatorKey.currentState;
    if (navigator == null || !navigator.mounted) return;
    unawaited(
      showDialog<void>(
        context: navigator.context,
        builder:
            (dialogContext) => AlertDialog(
              title: const Text('重启应用'),
              content: const Text('请完全退出当前应用进程，再重新打开应用。'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('知道了'),
                ),
              ],
            ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
