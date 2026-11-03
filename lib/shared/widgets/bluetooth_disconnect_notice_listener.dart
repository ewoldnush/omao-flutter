import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/bluetooth/ble_connection_manager.dart'
    show BleConnectionState, bleConnectionRegistryProvider;
import '../../core/bluetooth/ble_connection_registry.dart';
import '../../core/platform/unity_surface_visibility.dart';
import '../../core/router/app_router.dart';
import 'top_banner_toast.dart';

final bleManagedConnectionsStreamProvider =
    Provider<Stream<List<BleManagedConnection>>>((ref) {
      return ref.watch(bleConnectionRegistryProvider).watchConnections();
    });

/// Shows one app-wide disconnect notice while a Flutter surface is visible.
///
/// This listens to Registry Entry snapshots rather than a singleton manager,
/// so every Flutter page has the same feedback. Unity owns feedback while its
/// native activity is foregrounded.
class BluetoothDisconnectNoticeListener extends ConsumerStatefulWidget {
  const BluetoothDisconnectNoticeListener({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<BluetoothDisconnectNoticeListener> createState() =>
      _BluetoothDisconnectNoticeListenerState();
}

class _BluetoothDisconnectNoticeListenerState
    extends ConsumerState<BluetoothDisconnectNoticeListener> {
  StreamSubscription<List<BleManagedConnection>>? _connectionSubscription;
  var _previousStates = <String, BleConnectionState>{};

  @override
  void initState() {
    super.initState();
    _connectionSubscription = ref
        .read(bleManagedConnectionsStreamProvider)
        .listen(_onConnections);
  }

  void _onConnections(List<BleManagedConnection> connections) {
    final nextStates = <String, BleConnectionState>{
      for (final connection in connections)
        connection.logicalDeviceId: connection.state,
    };
    final didDisconnect = _previousStates.entries.any(
      (entry) =>
          entry.value == BleConnectionState.ready &&
          nextStates[entry.key] != BleConnectionState.ready,
    );
    _previousStates = nextStates;
    if (!didDisconnect) return;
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
