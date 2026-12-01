import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/configuration_scope.dart';
import '../../../../core/logging/app_logger.dart';
import '../models/mio_controller_preset.dart';
import '../../domain/models/controller_preset_candidates.dart';
import 'controller_providers.dart';

/// Read-only MIO preset projection from the committed MIO configuration.
///
/// It never publishes migration-only seed presets. Reads are blocked until
/// MIO's scope-bound initialization commits official waveforms and slots.
final mioControllerPresetCandidatesProvider =
    FutureProvider<MioControllerPresetCandidates>((ref) async {
      try {
        final waveforms = await ref.watch(
          waveformsForScopeProvider(ConfigurationScope.omaoMio).future,
        );
        final slots = await ref.watch(
          favoriteSlotsForScopeProvider(ConfigurationScope.omaoMio).future,
        );
        final waveformsById = {
          for (final waveform in waveforms) waveform.id: waveform,
        };
        return MioControllerPresetCandidates(
          presets: [
            for (final slot in slots)
              if (waveformsById[slot.waveformId] case final waveform?)
                ResolvedFavoriteSlotPreset(slot: slot, waveform: waveform),
          ],
        );
      } catch (error, stackTrace) {
        AppLogger().error(
          '[MioControllerCatalog] preset candidates unavailable',
          error: error,
          stackTrace: stackTrace,
        );
        rethrow;
      }
    });
