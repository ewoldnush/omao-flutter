import 'package:flutter/material.dart';

import '../../controller_assets.dart';
import '../../domain/models/controller_preset_candidates.dart';
import '../../domain/models/waveform.dart';
import 'controller_motor_waveform_card.dart';

/// ONE product adapter for one of its two motor channels.
///
/// This class owns the ONE-specific slot model, labels, assets and callback
/// mapping. The shared card remains a product-neutral visual component.
class OneMotorPresetCard extends StatelessWidget {
  const OneMotorPresetCard({
    required this.channel,
    required this.presets,
    required this.selectedWaveform,
    required this.strengthIndex,
    this.onWaveformSelected,
    this.onStrengthChanged,
    this.isStrengthEnabled = true,
    this.onStrengthDisabledInteraction,
    this.strengthSemanticHint,
    this.strengthSemanticLabel,
    this.strengthSemanticsIdentifier,
    this.onSettingsTap,
    super.key,
  });

  final WaveformChannel channel;
  final List<ResolvedFavoriteSlotPreset> presets;
  final Waveform? selectedWaveform;
  final int strengthIndex;
  final ValueChanged<Waveform>? onWaveformSelected;
  final ValueChanged<int>? onStrengthChanged;
  final bool isStrengthEnabled;
  final VoidCallback? onStrengthDisabledInteraction;
  final String? strengthSemanticHint;
  final String? strengthSemanticLabel;
  final String? strengthSemanticsIdentifier;
  final VoidCallback? onSettingsTap;

  bool get _isSwing => channel == WaveformChannel.swing;

  @override
  Widget build(BuildContext context) {
    final selection = _resolveSelection(selectedWaveform, presets);
    final cardId = _isSwing ? 'one-swing' : 'one-vibration';
    final title = _isSwing ? '摇摆设置' : '震动设置';
    final semanticLabel = _isSwing ? 'OMAO-ONE 摇摆控制' : 'OMAO-ONE 震动控制';
    final strengthLabel = _isSwing ? '摇摆强度' : '震动强度';

    return ControllerMotorWaveformCard(
      cardId: cardId,
      title: title,
      semanticLabel: semanticLabel,
      headerIconAsset:
          _isSwing ? ControllerAssets.swingTag : ControllerAssets.vibratingTag,
      waveformIconAsset:
          _isSwing
              ? ControllerAssets.swingItemTag
              : ControllerAssets.vibratingItemTag,
      waveformSelectedAnimationAsset:
          _isSwing
              ? ControllerAssets.swingItemAnimation
              : ControllerAssets.vibratingItemAnimation,
      waveformPages: _buildWaveformPages(presets),
      selectedPageIndex: selection.$1,
      selectedItemIndex: selection.$2,
      strengthIndex: strengthIndex,
      onWaveformSelected:
          onWaveformSelected == null
              ? null
              : (page, item) {
                final preset =
                    presets
                        .where(
                          (candidate) =>
                              candidate.slot.page == page &&
                              candidate.slot.index == item,
                        )
                        .firstOrNull;
                if (preset != null) onWaveformSelected!(preset.waveform);
              },
      onStrengthChanged: onStrengthChanged,
      isStrengthEnabled: isStrengthEnabled,
      onStrengthDisabledInteraction: onStrengthDisabledInteraction,
      strengthSemanticHint: strengthSemanticHint,
      strengthSemanticLabel: strengthSemanticLabel ?? strengthLabel,
      strengthSemanticsIdentifier:
          strengthSemanticsIdentifier ??
          'controller.motor-card.$cardId.strength',
      onSettingsTap: onSettingsTap,
    );
  }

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
    Waveform? selectedWaveform,
    List<ResolvedFavoriteSlotPreset> presets,
  ) {
    for (final preset in presets) {
      if (preset.waveform.id == selectedWaveform?.id) {
        return (preset.slot.page, preset.slot.index);
      }
    }
    return (0, 0);
  }
}
