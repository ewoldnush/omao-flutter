import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/application/services/controller_sync_presentation_gate.dart';

void main() {
  test('controller.config.presentation-gate.blocks-unsafe-presentation', () {
    final gate = ControllerSyncPresentationGate();

    expect(_canPresent(gate), isTrue);
    expect(_canPresent(gate, isDeviceSheetOpen: true), isFalse);
    expect(_canPresent(gate, isBluetoothSearching: true), isFalse);
    expect(_canPresent(gate, isAwaitingDeviceSelection: true), isFalse);
    expect(_canPresent(gate, isEditing: true), isFalse);
    expect(_canPresent(gate, isProcessing: true), isFalse);
    expect(_canPresent(gate, isCurrentRoute: false), isFalse);
  });

  test(
    'controller.config.presentation-gate.blocks-background-and-recovers',
    () {
      final gate = ControllerSyncPresentationGate();

      gate.updateAppLifecycle(AppLifecycleState.inactive);
      expect(_canPresent(gate), isFalse);
      gate.updateAppLifecycle(AppLifecycleState.paused);
      expect(_canPresent(gate), isFalse);
      gate.updateAppLifecycle(AppLifecycleState.resumed);
      expect(_canPresent(gate), isTrue);
    },
  );
}

bool _canPresent(
  ControllerSyncPresentationGate gate, {
  bool isMounted = true,
  bool isCurrentRoute = true,
  bool isEditing = false,
  bool isProcessing = false,
  bool isDeviceSheetOpen = false,
  bool isBluetoothSearching = false,
  bool isAwaitingDeviceSelection = false,
}) => gate.canPresent(
  isMounted: isMounted,
  isCurrentRoute: isCurrentRoute,
  isEditing: isEditing,
  isProcessing: isProcessing,
  isDeviceSheetOpen: isDeviceSheetOpen,
  isBluetoothSearching: isBluetoothSearching,
  isAwaitingDeviceSelection: isAwaitingDeviceSelection,
);
