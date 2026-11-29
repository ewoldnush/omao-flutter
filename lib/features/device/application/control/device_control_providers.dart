import 'package:riverpod/riverpod.dart';

import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/bluetooth/ble_session_participant.dart';
import '../../../../core/bluetooth/ble_signal_arbitrator.dart';
import '../../../../core/session/session_shutdown_coordinator.dart';

final deviceCoreBleSessionParticipantProvider = Provider<SessionParticipant>(
  (ref) => BleSessionParticipant(
    signalArbitrator: ref.read(bleSignalArbitratorProvider),
    stopDiscovery:
        () => ref.read(bleConnectionRegistryProvider).stopDiscovery(),
    disconnectAll:
        (reason) => ref
            .read(bleConnectionRegistryProvider)
            .requestDisconnectAll(reason),
  ),
);
