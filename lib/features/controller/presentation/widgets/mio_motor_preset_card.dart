import 'package:flutter/material.dart';

import '../../application/models/mio_controller_preset.dart';
import '../../controller_assets.dart';
import '../../domain/models/controller_preset_candidates.dart';
import 'controller_motor_waveform_card.dart';

/// MIO's single-motor preset card.
///
/// The visual shell is shared with the existing controller card, but its
/// public model and callbacks are MIO-specific. It does not expose a
/// [WaveformChannel] or ONE's dual-channel selection API.
class MioMotorPresetCard extends StatelessWidget {
  const MioMotorPresetCard({
    required this.candidates,
    this.selectedPresetId,
    this.strengthIndex,
    this.onPresetSelected,
    this.onStrengthChanged,
    this.onStrengthDisabledInteraction,
    this.strengthSemanticHint,
    this.onSettingsTap,
    this.isPresetSelectionEnabled = true,
    this.isSettingsEnabled = true,
    this.isStrengthEnabled = true,
    this.visualState = ControllerMotorWaveformCardVisualState.ready,
    this.unavailableMessage,
    super.key,
  });

  final MioControllerPresetCandidates candidates;
  final String? selectedPresetId;
  final int? strengthIndex;
  final ValueChanged<String>? onPresetSelected;
  final ValueChanged<int>? onStrengthChanged;
  final VoidCallback? onStrengthDisabledInteraction;
  final String? strengthSemanticHint;
  final VoidCallback? onSettingsTap;

  /// Browsing and selecting a committed local preset does not send BLE output.
  final bool isPresetSelectionEnabled;

  /// MIO configuration is local to its scope and remains editable offline.
  final bool isSettingsEnabled;

  /// Only motor strength can acquire a Device output grant.
  final bool isStrengthEnabled;
  final ControllerMotorWaveformCardVisualState visualState;
  final String? unavailableMessage;

  @override
  Widget build(BuildContext context) {
    final selection = _resolveSelection(selectedPresetId, candidates.presets);

    return ControllerMotorWaveformCard(
      cardId: 'mio-vibration',
      title: '吮吸设置',
      semanticLabel: 'OMAO-MIO 单通道吮吸控制',
      headerIconAsset: ControllerAssets.vibratingTag,
      waveformIconAsset: ControllerAssets.vibratingItemTag,
      visualState: visualState,
      unavailableMessage: unavailableMessage,
      waveformPages: _buildWaveformPages(candidates.presets),
      selectedPageIndex: selection.$1,
      selectedItemIndex: selection.$2,
      strengthIndex: strengthIndex,
      onWaveformSelected:
          isPresetSelectionEnabled && onPresetSelected != null
              ? (pageIndex, itemIndex) {
                final preset =
                    candidates.presets
                        .where(
                          (candidate) =>
                              candidate.slot.page == pageIndex &&
                              candidate.slot.index == itemIndex,
                        )
                        .firstOrNull;
                if (preset != null) {
                  onPresetSelected!(
                    MioControllerPresetCandidates.idFor(preset),
                  );
                }
              }
              : null,
      onStrengthChanged: isStrengthEnabled ? onStrengthChanged : null,
      onSettingsTap: isSettingsEnabled ? onSettingsTap : null,
      showSettings: true,
      isSettingsEnabled: isSettingsEnabled,
      isStrengthEnabled: isStrengthEnabled,
      onStrengthDisabledInteraction: onStrengthDisabledInteraction,
      strengthSemanticHint: strengthSemanticHint,
      strengthSemanticLabel: '吮吸强度',
      strengthSemanticsIdentifier:
          'controller.motor-card.mio-vibration.strength',
    );
  }

  /// MIO shares ONE's three-page, four-slots-per-page presentation contract.
  static List<List<ControllerWaveformItemData>> _buildWaveformPages(
    List<ResolvedFavoriteSlotPreset> presets,
  ) => List.generate(3, (pageIndex) {
    final slots = {
      for (final preset in presets)
        if (preset.slot.page == pageIndex) preset.slot.index: preset,
    };
    return List.generate(4, (itemIndex) {
      final preset = slots[itemIndex];
      return preset == null
          ? const ControllerWaveformItemData(name: '', isEmpty: true)
          : ControllerWaveformItemData(name: preset.waveform.name.trim());
    });
  });

  static (int, int) _resolveSelection(
    String? selectedPresetId,
    List<ResolvedFavoriteSlotPreset> presets,
  ) {
    for (final preset in presets) {
      if (MioControllerPresetCandidates.idFor(preset) == selectedPresetId) {
        return (preset.slot.page, preset.slot.index);
      }
    }
    return (0, 0);
  }
}
