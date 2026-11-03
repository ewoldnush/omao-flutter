import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/router/route_names.dart';
import '../../../../core/storage/app_storage.dart';
import '../../../resonance/application/providers/signal_providers.dart';
import '../../../resonance/domain/models/player_state.dart';
import '../../application/providers/background_device_control_providers.dart';
import '../../application/providers/controller_providers.dart';
import '../../controller_assets.dart';
import '../../domain/models/controller_preset_candidates.dart';
import '../../domain/models/device_connection_status.dart';
import '../../domain/models/waveform.dart';
import 'controller_background_control_card.dart';
import 'controller_device_status_card.dart';
import 'controller_motor_waveform_card.dart';

typedef ControllerOneWaveformSelected =
    void Function(
      WaveformChannel channel,
      int pageIndex,
      int itemIndex,
      List<ResolvedFavoriteSlotPreset> presets,
    );

/// OMAO-ONE-specific Controller content placed below [ControllerPageShell].
///
/// This widget owns ONE's two motor-card layout and product-specific routing.
/// Its parent remains responsible for page lifecycle and side effects such as
/// device scanning, toasts and background-control permission handling.
class ControllerOneProductContent extends ConsumerWidget {
  const ControllerOneProductContent({
    required this.candidates,
    required this.uiState,
    required this.isConnected,
    required this.deviceName,
    required this.batteryLevel,
    required this.connectionStatus,
    required this.onConnectionTap,
    required this.showTopGradient,
    required this.onContentScroll,
    required this.onWaveformSelected,
    required this.onSwingIntensityChanged,
    required this.onVibrationIntensityChanged,
    required this.onConnectRequired,
    required this.onStoryControlLocked,
    required this.onBackgroundControlSwitchTap,
    super.key,
  });

  final ControllerPresetCandidates candidates;
  final ControllerUiState uiState;
  final bool isConnected;
  final String deviceName;
  final int batteryLevel;
  final DeviceConnectionStatus connectionStatus;
  final VoidCallback onConnectionTap;
  final bool showTopGradient;
  final ValueChanged<double> onContentScroll;
  final ControllerOneWaveformSelected onWaveformSelected;
  final ValueChanged<int> onSwingIntensityChanged;
  final ValueChanged<int> onVibrationIntensityChanged;
  final VoidCallback onConnectRequired;
  final VoidCallback onStoryControlLocked;
  final Future<void> Function(bool isConnected, bool isSwitchOn)
  onBackgroundControlSwitchTap;

  static const _strengthValues = [0, 33, 66, 100];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isStoryControl =
        ref.watch(signalModeNotifierProvider) == SignalMode.story;
    final strengthEnabled = isConnected && !isStoryControl;
    final strengthDisabledHint = isStoryControl ? '剧情进行中，暂不可调整设备控制' : '请先连接设备';
    final swingPresets = candidates.resolvedForChannel(WaveformChannel.swing);
    final vibrationPresets = candidates.resolvedForChannel(
      WaveformChannel.vibration,
    );
    final swingSelection = _resolveSelection(
      selectedWaveform: uiState.selectedSwingWaveform,
      presets: swingPresets,
    );
    final vibrationSelection = _resolveSelection(
      selectedWaveform: uiState.selectedVibrationWaveform,
      presets: vibrationPresets,
    );

    return Stack(
      children: [
        Positioned.fill(
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification.metrics.axis == Axis.vertical) {
                onContentScroll(notification.metrics.pixels);
              }
              return false;
            },
            child: Semantics(
              container: true,
              identifier: 'controller.content.one.scroll',
              child: SingleChildScrollView(
                key: const PageStorageKey('controller.product.one.scroll'),
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                child: Column(
                  children: [
                    ControllerDeviceStatusCard(
                      deviceName: deviceName,
                      batteryLevel: batteryLevel,
                      connectionStatus: connectionStatus,
                      onConnectionTap: onConnectionTap,
                      onEditTap: () {},
                    ),
                    const SizedBox(height: 12),
                    ControllerMotorWaveformCard(
                      cardId: 'one-swing',
                      title: '摇摆设置',
                      semanticLabel: 'OMAO-ONE 摇摆控制',
                      headerIconAsset: ControllerAssets.swingTag,
                      waveformIconAsset: ControllerAssets.swingItemTag,
                      waveformSelectedAnimationAsset:
                          ControllerAssets.swingItemAnimation,
                      waveformPages: _buildWaveformPages(swingPresets),
                      selectedPageIndex: swingSelection.pageIndex,
                      selectedItemIndex: swingSelection.itemIndex,
                      strengthIndex: _strengthIndexFromValue(
                        uiState.swingIntensity,
                      ),
                      onWaveformSelected:
                          (pageIndex, itemIndex) => onWaveformSelected(
                            WaveformChannel.swing,
                            pageIndex,
                            itemIndex,
                            swingPresets,
                          ),
                      onStrengthChanged:
                          (index) =>
                              onSwingIntensityChanged(_strengthValues[index]),
                      isStrengthEnabled: strengthEnabled,
                      onStrengthDisabledInteraction:
                          isStoryControl
                              ? onStoryControlLocked
                              : onConnectRequired,
                      strengthSemanticHint: strengthDisabledHint,
                      strengthSemanticLabel: '摇摆强度',
                      strengthSemanticsIdentifier:
                          'controller.motor-card.one-swing.strength',
                      onSettingsTap:
                          () => context.pushNamed(
                            RouteNames.editWaveformsMain,
                            extra: WaveformChannel.swing,
                          ),
                    ),
                    const SizedBox(height: 12),
                    ControllerMotorWaveformCard(
                      cardId: 'one-vibration',
                      title: '震动设置',
                      semanticLabel: 'OMAO-ONE 震动控制',
                      headerIconAsset: ControllerAssets.vibratingTag,
                      waveformIconAsset: ControllerAssets.vibratingItemTag,
                      waveformSelectedAnimationAsset:
                          ControllerAssets.vibratingItemAnimation,
                      waveformPages: _buildWaveformPages(vibrationPresets),
                      selectedPageIndex: vibrationSelection.pageIndex,
                      selectedItemIndex: vibrationSelection.itemIndex,
                      strengthIndex: _strengthIndexFromValue(
                        uiState.vibrationIntensity,
                      ),
                      onWaveformSelected:
                          (pageIndex, itemIndex) => onWaveformSelected(
                            WaveformChannel.vibration,
                            pageIndex,
                            itemIndex,
                            vibrationPresets,
                          ),
                      onStrengthChanged:
                          (index) => onVibrationIntensityChanged(
                            _strengthValues[index],
                          ),
                      isStrengthEnabled: strengthEnabled,
                      onStrengthDisabledInteraction:
                          isStoryControl
                              ? onStoryControlLocked
                              : onConnectRequired,
                      strengthSemanticHint: strengthDisabledHint,
                      strengthSemanticLabel: '震动强度',
                      strengthSemanticsIdentifier:
                          'controller.motor-card.one-vibration.strength',
                      onSettingsTap:
                          () => context.pushNamed(
                            RouteNames.editWaveformsMain,
                            extra: WaveformChannel.vibration,
                          ),
                    ),
                    const SizedBox(height: 12),
                    if (Platform.isAndroid)
                      ControllerBackgroundControlCard(
                        isSwitchOn:
                            ref
                                .watch(backgroundDeviceControlProvider)
                                .isSwitchOn,
                        onHelpTap:
                            () => context.pushNamed(RouteNames.overlayHelp),
                        onSwitchTap:
                            () => onBackgroundControlSwitchTap(
                              isConnected,
                              ref
                                  .read(backgroundDeviceControlProvider)
                                  .isSwitchOn,
                            ),
                      ),
                    if (Platform.isAndroid) const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (!AppStorage.isDarkOpen)
          Positioned(
            top: -20,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 180),
                opacity: showTopGradient ? 1 : 0,
                child: Image.asset(
                  ControllerAssets.gradientSliding,
                  height: 60,
                  fit: BoxFit.fill,
                ),
              ),
            ),
          ),
      ],
    );
  }

  static List<List<ControllerWaveformItemData>> _buildWaveformPages(
    List<ResolvedFavoriteSlotPreset> presets,
  ) => List.generate(3, (pageIndex) {
    final slotByIndex = {
      for (final preset in presets)
        if (preset.slot.page == pageIndex) preset.slot.index: preset,
    };
    return List.generate(4, (itemIndex) {
      final preset = slotByIndex[itemIndex];
      return preset == null
          ? const ControllerWaveformItemData(name: '', isEmpty: true)
          : ControllerWaveformItemData(
            name: preset.waveform.name.trim(),
            isEmpty: false,
          );
    });
  });

  static _ControllerOneSelection _resolveSelection({
    required Waveform? selectedWaveform,
    required List<ResolvedFavoriteSlotPreset> presets,
  }) {
    if (selectedWaveform != null) {
      for (final preset in presets) {
        if (preset.waveform.id == selectedWaveform.id) {
          return _ControllerOneSelection(
            pageIndex: preset.slot.page,
            itemIndex: preset.slot.index,
          );
        }
      }
    }
    return const _ControllerOneSelection(pageIndex: 0, itemIndex: 0);
  }

  static int _strengthIndexFromValue(int value) {
    if (value <= 0) return 0;
    if (value <= 33) return 1;
    if (value <= 66) return 2;
    return 3;
  }
}

class _ControllerOneSelection {
  const _ControllerOneSelection({
    required this.pageIndex,
    required this.itemIndex,
  });

  final int pageIndex;
  final int itemIndex;
}
