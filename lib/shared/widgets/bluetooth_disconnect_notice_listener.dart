import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/bluetooth/ble_connection_manager.dart';
import '../../core/platform/unity_surface_visibility.dart';
import '../../core/router/app_router.dart';
import 'top_banner_toast.dart';

/// Shows one app-wide disconnect notice while a Flutter surface is visible.
///
/// This listens to the BLE manager rather than a page-specific controller
/// flow, so every Flutter page has the same feedback. Unity owns feedback
/// while its native activity is foregrounded.
class BluetoothDisconnectNoticeListener extends ConsumerStatefulWidget {
  const BluetoothDisconnectNoticeListener({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<BluetoothDisconnectNoticeListener> createState() =>
      _BluetoothDisconnectNoticeListenerState();
}

class _BluetoothDisconnectNoticeListenerState
    extends ConsumerState<BluetoothDisconnectNoticeListener> {
  StreamSubscription<BleConnectionState>? _connectionSubscription;
  late BleConnectionState _previousState;

  @override
  void initState() {
    super.initState();
    final manager = ref.read(bleConnectionManagerProvider);
    _previousState = manager.connectionState;
    _connectionSubscription = manager.connectionStateStream.listen(
      _onConnectionState,
    );
  }

  void _onConnectionState(BleConnectionState nextState) {
    final wasReady = _previousState == BleConnectionState.ready;
    _previousState = nextState;
    if (!wasReady || nextState != BleConnectionState.disconnected) return;
    if (ref.read(unitySurfaceVisibleProvider)) return;

    final navigator = rootNavigatorKey.currentState;
    final overlay = navigator?.overlay;
    if (overlay == null || !overlay.mounted) return;
    final topPadding = MediaQuery.maybeOf(navigator!.context)?.padding.top ?? 0;
    TopBannerToast.showOnOverlay(
      overlay,
      message: '蓝牙已断开',
      isError: false,
      topPadding: topPadding,
    );
  }

  @override
  void dispose() {
    unawaited(_connectionSubscription?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
