import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/platform/background_device_control_bridge.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../../core/session/session_shutdown_coordinator.dart';
import '../../../device/application/control/device_control_providers.dart';
import 'background_control_coordinator_provider.dart';

final backgroundDeviceControlBridgeProvider =
    Provider<BackgroundDeviceControlBridge>((ref) {
      final bridge = BackgroundDeviceControlBridge();
      ref.onDispose(bridge.dispose);
      return bridge;
    });

final bleOutputSessionParticipantProvider = Provider<SessionParticipant>((ref) {
  return BleOutputSessionParticipant(
    stopBackgroundControl: () async {
      if (ref.exists(backgroundControlCoordinatorProvider)) {
        await ref
            .read(backgroundControlCoordinatorProvider.notifier)
            .terminateSessionControl();
      }
    },
    stopCoreBle:
        ref.read(deviceOutputSessionParticipantProvider).terminateSession,
  );
});

/// A failed window cleanup must never prevent the Device safety stop.
class BleOutputSessionParticipant implements SessionParticipant {
  BleOutputSessionParticipant({
    required Future<void> Function() stopBackgroundControl,
    required Future<void> Function(SessionTermination termination) stopCoreBle,
    void Function(String step, Object error, StackTrace stackTrace)?
    onStepError,
  }) : _stopBackgroundControl = stopBackgroundControl,
       _stopCoreBle = stopCoreBle,
       _onStepError = onStepError;

  final Future<void> Function() _stopBackgroundControl;
  final Future<void> Function(SessionTermination) _stopCoreBle;
  final void Function(String, Object, StackTrace)? _onStepError;

  @override
  String get sessionParticipantName => 'ble-output';

  @override
  Future<void> terminateSession(SessionTermination termination) async {
    await _runStep('stopBackgroundControl', _stopBackgroundControl);
    await _runStep('stopCoreBle', () => _stopCoreBle(termination));
  }

  Future<void> _runStep(String step, Future<void> Function() operation) async {
    try {
      await operation();
    } catch (error, stackTrace) {
      AppLogger().error(
        '[SessionShutdown] BLE output step $step failed',
        error: error,
        stackTrace: stackTrace,
      );
      _onStepError?.call(step, error, stackTrace);
    }
  }
}
