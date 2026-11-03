import 'package:flutter/widgets.dart';

/// Decides whether ControllerProductPage may present the remote-config dialog.
///
/// Pending data is deliberately kept outside this gate. A blocked presentation
/// must be retried after the blocking condition clears, never discarded.
class ControllerSyncPresentationGate {
  bool _isForeground = true;

  bool get isForeground => _isForeground;

  void updateAppLifecycle(AppLifecycleState state) {
    _isForeground = state == AppLifecycleState.resumed;
  }

  bool canPresent({
    required bool isMounted,
    required bool isCurrentRoute,
    required bool isEditing,
    required bool isProcessing,
    required bool isDeviceSheetOpen,
    required bool isBluetoothSearching,
    required bool isAwaitingDeviceSelection,
  }) {
    return _isForeground &&
        isMounted &&
        isCurrentRoute &&
        !isEditing &&
        !isProcessing &&
        !isDeviceSheetOpen &&
        !isBluetoothSearching &&
        !isAwaitingDeviceSelection;
  }
}
