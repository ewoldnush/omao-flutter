import 'package:flutter/material.dart';

import '../../application/models/mio_controller_preset.dart';
import '../../controller_assets.dart';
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
    this.onSettingsTap,
    this.isEnabled = true,
    this.visualState = ControllerMotorWaveformCardVisualState.ready,
    this.unavailableMessage,
    super.key,
  });

  final MioControllerPresetCandidates candidates;
  final String? selectedPresetId;
  final int? strengthIndex;
  final ValueChanged<String>? onPresetSelected;
  final ValueChanged<int>? onStrengthChanged;
  final VoidCallback? onSettingsTap;
  final bool isEnabled;
  final ControllerMotorWaveformCardVisualState visualState;
  final String? unavailableMessage;

  @override
  Widget build(BuildContext context) {
    final selectedIndex = candidates.presets.indexWhere(
      (preset) =>
          MioControllerPresetCandidates.idFor(preset) == selectedPresetId,
    );
    final items = [
      for (final preset in candidates.presets)
        ControllerWaveformItemData(name: preset.waveform.name.trim()),
    ];

    return ControllerMotorWaveformCard(
      cardId: 'mio-vibration',
      title: 'MIO 吮吸设置',
      description: 'OMAO-MIO 单通道吮吸控制',
      semanticLabel: 'OMAO-MIO 单通道吮吸控制',
      headerIconAsset: ControllerAssets.vibratingTag,
      waveformIconAsset: ControllerAssets.vibratingItemTag,
      visualState: visualState,
      unavailableMessage: unavailableMessage,
      waveformPages: [items],
      selectedItemIndex: selectedIndex < 0 ? 0 : selectedIndex,
      strengthIndex: strengthIndex,
      onWaveformSelected:
          isEnabled && onPresetSelected != null
              ? (_, itemIndex) {
                if (itemIndex >= candidates.presets.length) return;
                onPresetSelected!(
                  MioControllerPresetCandidates.idFor(
                    candidates.presets[itemIndex],
                  ),
                );
              }
              : null,
      onStrengthChanged: isEnabled ? onStrengthChanged : null,
      onSettingsTap: isEnabled ? onSettingsTap : null,
      showSettings: true,
      isSettingsEnabled: isEnabled,
      isStrengthEnabled: isEnabled,
    );
  }
}
