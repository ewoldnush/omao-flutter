import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/omao_product_id.dart';
import '../../../device/application/connection/device_connection_store.dart';
import '../models/controller_catalog_initialization_result.dart';
import '../models/mio_controller_preset.dart';
import '../../domain/models/controller_preset_candidates.dart';
import '../../domain/models/waveform.dart';
import 'controller_providers.dart';

/// Independent MIO candidate state for Controller surfaces and tests.
///
/// This provider is deliberately not wired into the ONE catalog or BLE output
/// chain yet. It gives the future MIO configuration/capability adapter a
/// stable replacement boundary.
final mioControllerPresetCandidatesProvider = NotifierProvider<
  MioControllerPresetCandidatesNotifier,
  MioControllerPresetCandidates
>(MioControllerPresetCandidatesNotifier.new);

class MioControllerPresetCandidatesNotifier
    extends Notifier<MioControllerPresetCandidates> {
  @override
  MioControllerPresetCandidates build() => mioControllerPresetCandidates;

  /// Refreshes the product projection after MIO catalog initialization has
  /// completed successfully.
  Future<void> refreshFromOfficialCatalog() async {
    final initialization =
        ref.read(mioControllerCatalogInitializationProvider).valueOrNull;
    if (initialization is! ControllerCatalogInitializationSucceeded) return;
    final repository = ref.read(mioControllerRepositoryProvider);
    final waveforms = await repository.getWaveformsByChannel(
      WaveformChannel.vibration,
    );
    final slots = await repository.getFavoriteSlotsByChannel(
      WaveformChannel.vibration,
    );
    final waveformsById = {
      for (final waveform in waveforms) waveform.id: waveform,
    };
    final presets = [
      for (final slot in slots)
        if (waveformsById[slot.waveformId] case final waveform?)
          ResolvedFavoriteSlotPreset(slot: slot, waveform: waveform),
    ];
    final target = ref.read(deviceConnectionStoreProvider).selectedDevice;
    replaceCandidates(
      revision: initialization.authorityRevision,
      presets: presets,
      logicalDeviceId:
          target?.product == OmaoProductId.omaoMio
              ? target!.logicalDeviceId
              : null,
      connectionSessionId:
          target?.product == OmaoProductId.omaoMio
              ? target!.connectionSessionId
              : null,
    );
  }

  /// Replaces the snapshot when [revision] is newer than the current one.
  ///
  /// Empty candidate sets are valid (for example while device capability is
  /// unavailable). Duplicate IDs and blank IDs are rejected atomically.
  bool replaceCandidates({
    required int revision,
    required Iterable<ResolvedFavoriteSlotPreset> presets,
    String? logicalDeviceId,
    int? connectionSessionId,
  }) {
    if (!_acceptTargetSession(logicalDeviceId, connectionSessionId)) {
      return false;
    }
    if (revision <= state.revision) return false;

    final next = List<ResolvedFavoriteSlotPreset>.unmodifiable(presets);
    final ids = <String>{};
    for (final preset in next) {
      final id = MioControllerPresetCandidates.idFor(preset);
      if (id.trim().isEmpty ||
          preset.waveform.name.trim().isEmpty ||
          !ids.add(id)) {
        return false;
      }
    }

    state = MioControllerPresetCandidates(revision: revision, presets: next);
    return true;
  }

  /// Restores the safe local snapshot with a newer revision.
  bool resetToSafeDefaults({
    required int revision,
    String? logicalDeviceId,
    int? connectionSessionId,
  }) => replaceCandidates(
    revision: revision,
    presets: mioControllerPresetCandidates.presets,
    logicalDeviceId: logicalDeviceId,
    connectionSessionId: connectionSessionId,
  );

  bool _acceptTargetSession(String? logicalDeviceId, int? connectionSessionId) {
    if ((logicalDeviceId == null) != (connectionSessionId == null)) {
      return false;
    }
    final target = ref.read(deviceConnectionStoreProvider).selectedDevice;
    if (logicalDeviceId == null) {
      return target?.product != OmaoProductId.omaoMio;
    }
    return target?.logicalDeviceId == logicalDeviceId &&
        target?.connectionSessionId == connectionSessionId;
  }
}
