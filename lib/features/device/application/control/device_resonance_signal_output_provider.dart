import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bluetooth/ble_signal_arbitrator.dart';
import 'device_resonance_signal_output.dart';

/// Output adapter for the compatibility control path.
///
/// Production multi-device domains create their own adapter in
/// [DeviceControlDomain]. This path remains until every producer is registered
/// through Device rather than the historical global control setup.
final deviceResonanceSignalOutputProvider =
    Provider<DeviceResonanceSignalOutputAdapter>((ref) {
      return DeviceResonanceSignalOutputAdapter(
        ref.watch(bleSignalArbitratorProvider),
      );
    });
