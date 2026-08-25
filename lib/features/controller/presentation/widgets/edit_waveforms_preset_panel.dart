import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/theme/appearance/appearance_scope.dart';
import '../../controller_assets.dart';
import '../../../../core/theme/app_colors.dart';
import '../../domain/models/waveform.dart';

class EditWaveformsPresetPanel extends StatelessWidget {
  const EditWaveformsPresetPanel({
    required this.officialPresets,
    required this.customPresets,
    required this.configuredWaveformIds,
    required this.onOfficialPresetTap,
    required this.onCustomPresetAddTap,
    required this.onCustomPresetTap,
    required this.onCreateTap,
    super.key,
  });

  final List<Waveform> officialPresets;
  final List<Waveform> customPresets;
  final Set<int> configuredWaveformIds;
  final ValueChanged<Waveform> onOfficialPresetTap;
  final ValueChanged<Waveform> onCustomPresetAddTap;
  final ValueChanged<Waveform> onCustomPresetTap;
  final VoidCallback onCreateTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.controllerAppearanceTokens;

    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 16, 32, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Center(
            child: Text(
              '官方预设',
              style: TextStyle(
                color: Color(0xFF797979),
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(height: 18),
          LayoutBuilder(
            builder: (context, constraints) {
              const spacing = 8.0;
              final chipWidth =
                  math
                      .max(
                        0,
                        ((constraints.maxWidth - spacing * 2) / 3).floor(),
                      )
                      .toDouble();

              return Wrap(
                spacing: spacing,
                runSpacing: 12,
                runAlignment: WrapAlignment.center,
                alignment: WrapAlignment.center,
                children:
                    officialPresets
                        .map(
                          (waveform) => _PresetChip(
                            width: chipWidth,
                            label: waveform.name,
                            selected: configuredWaveformIds.contains(
                              waveform.id,
                            ),
                            enabled:
                                waveform.name.trim().isNotEmpty &&
                                !configuredWaveformIds.contains(waveform.id),
                            leadingIconAsset: null,
                            trailingBadge:
                                waveform.name.trim().isEmpty
                                    ? _PresetBadge.none
                                    : configuredWaveformIds.contains(
                                      waveform.id,
                                    )
                                    ? _PresetBadge.none
                                    : _PresetBadge.add,
                            backgroundColor: tokens.waveformPresetChipBackground,
                            borderColor: const Color(0xFF8C7ABF),
                            textColor: const Color(0xFF8C7ABF),
                            onBadgeTap:
                                trailingBadgeIsAdd(
                                      waveform,
                                      configuredWaveformIds,
                                    )
                                    ? () => onOfficialPresetTap(waveform)
                                    : null,
                            onLeftTap: null,
                            onTap: null,
                            addSemanticsIdentifier:
                                'controller.waveform.preset.add.${waveform.id}',
                          ),
                        )
                        .toList(),
              );
            },
          ),
          const SizedBox(height: 22),
          Divider(
            height: 1,
            thickness: 0.5,
            color: tokens.waveformEditDividerColor,
          ),
          const SizedBox(height: 18),
          const Center(
            child: Text(
              '自定义预设',
              style: TextStyle(
                color: Color(0xFF797979),
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),

          const SizedBox(height: 18),
          LayoutBuilder(
            builder: (context, constraints) {
              const spacing = 8.0;
              final chipWidth =
                  math
                      .max(
                        0,
                        ((constraints.maxWidth - spacing * 2) / 3).floor(),
                      )
                      .toDouble();

              return Wrap(
                spacing: spacing,
                runSpacing: 12,
                runAlignment: WrapAlignment.center,
                children: [
                  ...customPresets.map(
                    (waveform) => _PresetChip(
                      width: chipWidth,
                      label: waveform.name,
                      selected: configuredWaveformIds.contains(waveform.id),
                      enabled:
                          waveform.name.trim().isNotEmpty &&
                          !configuredWaveformIds.contains(waveform.id),
                      leadingIconAsset:
                          waveform.name.trim().isNotEmpty &&
                                  !configuredWaveformIds.contains(waveform.id)
                              ? ControllerAssets.waveformEdit
                              : ControllerAssets.waveformEditGary,
                      trailingBadge:
                          waveform.name.trim().isEmpty
                              ? _PresetBadge.none
                              : configuredWaveformIds.contains(waveform.id)
                              ? _PresetBadge.none
                              : _PresetBadge.add,
                      backgroundColor: tokens.waveformPresetChipBackground,
                      borderColor: const Color(0xFF8C7ABF),
                      textColor: const Color(0xFF8A73C2),
                      onTap: null,
                      onLeftTap: () => onCustomPresetTap(waveform),
                      onBadgeTap:
                          trailingBadgeIsAdd(waveform, configuredWaveformIds)
                              ? () => onCustomPresetAddTap(waveform)
                              : null,
                      editSemanticsIdentifier:
                          'controller.waveform.preset.edit.${waveform.id}',
                      addSemanticsIdentifier:
                          'controller.waveform.preset.add.${waveform.id}',
                    ),
                  ),
                  _PresetActionButton(
                    width: chipWidth,
                    backgroundColor: tokens.waveformPresetChipBackground,
                    onTap: onCreateTap,
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({
    required this.width,
    required this.label,
    required this.enabled,
    required this.selected,
    required this.leadingIconAsset,
    required this.trailingBadge,
    required this.backgroundColor,
    required this.borderColor,
    required this.textColor,
    required this.onTap,
    required this.onBadgeTap,
    required this.onLeftTap,
    this.editSemanticsIdentifier,
    this.addSemanticsIdentifier,
  });

  final double width;
  final String label;
  final bool enabled;
  final bool selected;
  final String? leadingIconAsset;
  final _PresetBadge trailingBadge;
  final Color backgroundColor;
  final Color borderColor;
  final Color textColor;
  final VoidCallback? onTap;
  final VoidCallback? onBadgeTap;
  final VoidCallback? onLeftTap;
  final String? editSemanticsIdentifier;
  final String? addSemanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    final canTap = enabled;
    final effectiveBorderColor = canTap ? borderColor : const Color(0xFFD1D1D6);
    final effectiveTextColor =
        canTap ? textColor : AppColors.textHint.withValues(alpha: 0.55);
    final chipLabel =
        selected ? '预设$label，已添加' : '预设$label';

    return Semantics(
      label: chipLabel,
      selected: selected,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: canTap ? onTap : null,
          borderRadius: BorderRadius.circular(999),
          child: Container(
            width: width,
            height: 42,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: backgroundColor,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: effectiveBorderColor),
            ),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (leadingIconAsset != null) ...[
                        Semantics(
                          button: true,
                          label: '编辑预设$label',
                          identifier: editSemanticsIdentifier,
                          enabled: onLeftTap != null,
                          onTap: onLeftTap,
                          child: ExcludeSemantics(
                            child: GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onTap: onLeftTap,
                              child: SizedBox(
                                width: 25,
                                height: 40,
                                child: Center(
                                  child: Image.asset(
                                    leadingIconAsset!,
                                    width: 15,
                                    height: 15,
                                    color: effectiveTextColor,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 0),
                      ],
                      Flexible(
                        child: ExcludeSemantics(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: effectiveTextColor,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (trailingBadge != _PresetBadge.none)
                  Positioned(
                    right: -12,
                    top: -14,
                    child: Semantics(
                      button: true,
                      label: '添加预设$label',
                      identifier: addSemanticsIdentifier,
                      enabled: onBadgeTap != null,
                      onTap: onBadgeTap,
                      child: ExcludeSemantics(
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTap: onBadgeTap,
                          child: SizedBox(
                            width: 40,
                            height: 40,
                            child: Center(
                              child: Image.asset(
                                trailingBadge == _PresetBadge.add
                                    ? ControllerAssets.waveformAdd
                                    : ControllerAssets.waveformEditGary,
                                width: 18,
                                height: 18,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

bool trailingBadgeIsAdd(Waveform waveform, Set<int> configuredWaveformIds) {
  final nameIsEmpty = waveform.name.trim().isEmpty;
  if (nameIsEmpty) {
    return false;
  }
  return !configuredWaveformIds.contains(waveform.id);
}

enum _PresetBadge { none, add, edit, remove }

class _PresetActionButton extends StatelessWidget {
  const _PresetActionButton({
    required this.width,
    required this.backgroundColor,
    required this.onTap,
  });

  final double width;
  final Color backgroundColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '新建波形',
      identifier: 'controller.waveform.preset.create',
      onTap: onTap,
      child: ExcludeSemantics(
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(999),
            child: Container(
              width: width,
              height: 42,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: backgroundColor,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: const Color(0xFF8C7ABF), width: 1.2),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.add, size: 18, color: Color(0xFF8C7ABF)),
                  SizedBox(width: 6),
                  Text(
                    '新建波形',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Color(0xFF8C7ABF), fontSize: 14),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
