import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/omao_product_id.dart';
import '../../domain/models/device_connection_state.dart';
import '../facts/device_profile_fact_catalog.dart';
import 'device_connection_policy.dart';
import 'device_runtime_catalog.dart';

/// Shared monotonic time source for runtime terminal retention and queries.
class DeviceRuntimeClock {
  DeviceRuntimeClock() : _stopwatch = Stopwatch()..start();

  final Stopwatch _stopwatch;

  Duration get now => _stopwatch.elapsed;
}

final deviceRuntimeClockProvider = Provider<DeviceRuntimeClock>(
  (ref) => DeviceRuntimeClock(),
);

/// Business reason retained for a recently terminated exact session.
enum DeviceConnectionUnavailableReason {
  userDisconnected,
  recoveryExhausted,
  adapterUnavailable,
  transportFailed,
  linkLost,
  unknown,
}

class DeviceTerminalEntry {
  const DeviceTerminalEntry({
    required this.connectionSessionId,
    required this.reason,
    required this.terminatedAt,
  });

  final int connectionSessionId;
  final DeviceConnectionUnavailableReason reason;
  final Duration terminatedAt;
}

/// Immutable facts frozen for one admitted exact session.
///
/// [snapshot] is the only portion exposed through runtime queries. Profile
/// telemetry support and the admission intent remain Catalog-internal so a
/// repeated confirmed event cannot accidentally reinterpret an existing
/// session.
class DeviceRuntimeEntry {
  const DeviceRuntimeEntry({
    required this.snapshot,
    required this.telemetrySupport,
    required this.admissionProductIntent,
    this.profileFacts,
  });

  final DeviceRuntimeSnapshot snapshot;

  /// Complete Profile facts frozen at admission. New parsing components must
  /// consume this value rather than re-resolving a later catalog revision.
  final DeviceProfileFacts? profileFacts;
  final DeviceProfileTelemetrySupport? telemetrySupport;
  final OmaoProductId? admissionProductIntent;
}

/// Immutable, Device-owned directory of accepted runtime connections.
class DeviceRuntimeState {
  /// Compatibility constructor for tests and legacy read-model setup.
  ///
  /// Production runtime writes use [DeviceRuntimeState.entries] so snapshot,
  /// telemetry support and admission intent can never be updated separately.
  DeviceRuntimeState({
    required Map<String, DeviceRuntimeSnapshot> devicesByLogicalDeviceId,
    Map<String, DeviceProfileTelemetrySupport>
        telemetrySupportByLogicalDeviceId =
        const {},
    Map<String, OmaoProductId?> admissionProductIntentByLogicalDeviceId =
        const {},
    Map<String, DeviceTerminalEntry> lastUnavailableByLogicalDeviceId =
        const {},
    this.currentLogicalDeviceId,
  }) : entriesByLogicalDeviceId = Map<String, DeviceRuntimeEntry>.unmodifiable(
         devicesByLogicalDeviceId.map(
           (logicalDeviceId, snapshot) => MapEntry(
             logicalDeviceId,
             DeviceRuntimeEntry(
               snapshot: snapshot,
               telemetrySupport:
                   telemetrySupportByLogicalDeviceId[logicalDeviceId],
               admissionProductIntent:
                   admissionProductIntentByLogicalDeviceId[logicalDeviceId],
             ),
           ),
         ),
       ),
       lastUnavailableByLogicalDeviceId =
           Map<String, DeviceTerminalEntry>.unmodifiable(
             lastUnavailableByLogicalDeviceId,
           );

  DeviceRuntimeState.entries({
    required Map<String, DeviceRuntimeEntry> entriesByLogicalDeviceId,
    Map<String, DeviceTerminalEntry> lastUnavailableByLogicalDeviceId =
        const {},
    this.currentLogicalDeviceId,
  }) : entriesByLogicalDeviceId = Map<String, DeviceRuntimeEntry>.unmodifiable(
         entriesByLogicalDeviceId,
       ),
       lastUnavailableByLogicalDeviceId =
           Map<String, DeviceTerminalEntry>.unmodifiable(
             lastUnavailableByLogicalDeviceId,
           );

  factory DeviceRuntimeState.empty() =>
      DeviceRuntimeState(devicesByLogicalDeviceId: const {});

  final Map<String, DeviceTerminalEntry> lastUnavailableByLogicalDeviceId;
  final Map<String, DeviceRuntimeEntry> entriesByLogicalDeviceId;
  final String? currentLogicalDeviceId;

  Map<String, DeviceRuntimeSnapshot> get devicesByLogicalDeviceId =>
      Map<String, DeviceRuntimeSnapshot>.unmodifiable(
        entriesByLogicalDeviceId.map(
          (logicalDeviceId, entry) => MapEntry(logicalDeviceId, entry.snapshot),
        ),
      );

  Map<String, DeviceProfileTelemetrySupport>
  get telemetrySupportByLogicalDeviceId =>
      Map<String, DeviceProfileTelemetrySupport>.unmodifiable({
        for (final entry in entriesByLogicalDeviceId.entries)
          if (entry.value.telemetrySupport case final support?)
            entry.key: support,
      });

  Map<String, OmaoProductId?> get admissionProductIntentByLogicalDeviceId =>
      Map<String, OmaoProductId?>.unmodifiable({
        for (final entry in entriesByLogicalDeviceId.entries)
          entry.key: entry.value.admissionProductIntent,
      });

  DeviceProfileTelemetrySupport? telemetrySupportOf(String logicalDeviceId) =>
      entriesByLogicalDeviceId[logicalDeviceId]?.telemetrySupport;

  OmaoProductId? admissionProductIntentOf(String logicalDeviceId) =>
      entriesByLogicalDeviceId[logicalDeviceId]?.admissionProductIntent;

  /// Read-only committed occupancy derived from this immutable snapshot.
  DeviceRuntimeSummary summary() {
    final active = <OmaoProductId, Set<String>>{};
    for (final entry in entriesByLogicalDeviceId.values) {
      final device = entry.snapshot;
      if (device.connectionState == DeviceConnectionState.offline) continue;
      final product = entry.profileFacts?.product ?? device.product;
      if (product == null) continue;
      (active[product] ??= <String>{}).add(device.logicalDeviceId);
    }
    return DeviceRuntimeSummary(
      activeLogicalDeviceIdsByProduct: Map.unmodifiable(
        active.map(
          (product, ids) => MapEntry(product, Set<String>.unmodifiable(ids)),
        ),
      ),
    );
  }
}

/// The sole writable holder of Device-confirmed runtime facts.
class DeviceRuntimeStore extends Notifier<DeviceRuntimeState> {
  @override
  DeviceRuntimeState build() => DeviceRuntimeState.empty();

  /// Used only by the Coordinator/Reducer pipeline.
  void replace(DeviceRuntimeState next) => state = next;

  DeviceRuntimeSummary summary() => state.summary();
}

final deviceRuntimeStoreProvider =
    NotifierProvider<DeviceRuntimeStore, DeviceRuntimeState>(
      DeviceRuntimeStore.new,
    );
