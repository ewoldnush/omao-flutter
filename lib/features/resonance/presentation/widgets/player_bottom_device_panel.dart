import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/devices/models/omao_product_id.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/router/route_names.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/appearance/app_appearance_mode.dart';
import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../../../core/theme/appearance/player_appearance_tokens.dart';
import '../../../../shared/widgets/scaling_slider.dart';
import '../../../controller/application/providers/controller_providers.dart';
import '../../../device/application/control/device_target_provider.dart';
import '../../application/models/resonance_motor.dart';
import '../../application/models/resonance_motor_preset.dart';
import '../../application/providers/resonance_motor_providers.dart';
import '../../application/providers/resonance_runtime_projection.dart';
import '../../application/providers/signal_providers.dart';

/// 播放器底部设备控制面板：连接设备按钮、同步共鸣 / 使用预设展开区及预设选择弹框。
class PlayerBottomDevicePanel extends ConsumerStatefulWidget {
  const PlayerBottomDevicePanel({
    super.key,
    required this.playerTokens,
    required this.appearanceMode,
    required this.hasEntry,
    required this.isDeviceConnected,
    this.deviceName,
  });

  final PlayerAppearanceTokens playerTokens;
  final AppAppearanceMode appearanceMode;
  final bool hasEntry;
  final bool isDeviceConnected;
  final String? deviceName;

  /// 主内容区底部留白（折叠面板高度 + 额外间距）。
  static double contentBottomPadding(double bottomInset) =>
      collapsedPanelHeight(bottomInset) + 70;

  static double collapsedPanelHeight(double bottomInset) => 78 + bottomInset;

  static double previewPanelHeight(double bottomInset) => 90 + bottomInset;

  static double expandedPanelHeight(BuildContext context, double bottomInset) =>
      math.min(MediaQuery.sizeOf(context).height * 0.52, 445).toDouble() +
      bottomInset;

  @override
  ConsumerState<PlayerBottomDevicePanel> createState() =>
      _PlayerBottomDevicePanelState();
}

class _PlayerBottomDevicePanelState
    extends ConsumerState<PlayerBottomDevicePanel> {
  static const _strengthValues = [0, 33, 66, 100];

  double? _devicePanelHeight;
  bool _isDraggingDevicePanel = false;
  bool _isSwitchingToResonance = false;

  static int _strengthIndexFromValue(int value) {
    if (value <= 0) return 0;
    if (value <= 33) return 1;
    if (value <= 66) return 2;
    return 3;
  }

  @override
  Widget build(BuildContext context) {
    // Keeps the feature-owned per-runtime output coordinator synchronized for
    // as long as the player control surface is mounted.
    ref.watch(resonanceOutputLifecycleProvider);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final collapsedHeight = PlayerBottomDevicePanel.collapsedPanelHeight(
      bottomInset,
    );
    final previewHeight = PlayerBottomDevicePanel.previewPanelHeight(
      bottomInset,
    );
    final expandedHeight = PlayerBottomDevicePanel.expandedPanelHeight(
      context,
      bottomInset,
    );
    final panelHeight = _resolvedDevicePanelHeight(
      collapsedPanelHeight: collapsedHeight,
      previewPanelHeight: previewHeight,
      expandedPanelHeight: expandedHeight,
    );
    final panelProgress = _devicePanelProgress(
      panelHeight: panelHeight,
      collapsedHeight: collapsedHeight,
      expandedHeight: expandedHeight,
    );
    final showPanelScrim = panelProgress > 0.18;
    final controlMode = ref.watch(resonanceControlModeProvider);

    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            ignoring: !showPanelScrim,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 220),
              opacity: showPanelScrim ? panelProgress * 0.52 : 0,
              child: GestureDetector(
                onTap: _closeControlPanel,
                child: Container(color: Colors.black),
              ),
            ),
          ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: _buildDevicePanel(
            controlMode: controlMode,
            panelHeight: panelHeight,
            collapsedHeight: collapsedHeight,
            previewHeight: previewHeight,
            expandedHeight: expandedHeight,
          ),
        ),
      ],
    );
  }

  Widget _buildDevicePanel({
    required ResonanceControlMode controlMode,
    required double panelHeight,
    required double collapsedHeight,
    required double previewHeight,
    required double expandedHeight,
  }) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final showExpanded = panelHeight > previewHeight + 36;
    final actionEnabled = widget.hasEntry;
    final deviceName = widget.deviceName?.trim();
    final actionLabel =
        widget.isDeviceConnected
            ? deviceName == null || deviceName.isEmpty
                ? '打开控制'
                : '打开控制 · $deviceName'
            : actionEnabled
            ? '连接设备'
            : '暂无设备';
    final playerTokens = widget.playerTokens;

    return AnimatedContainer(
      duration:
          _isDraggingDevicePanel
              ? Duration.zero
              : const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      height: !showExpanded ? panelHeight + 24 : panelHeight,
      width: double.infinity,
      clipBehavior: Clip.hardEdge,
      decoration: BoxDecoration(
        color: playerTokens.secondarySheetBackground,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
      ),
      child: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final metrics = _DevicePanelMetrics.fromWidth(constraints.maxWidth);

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (showExpanded) {
                      _closeControlPanel();
                    } else {
                      _openControlPanel();
                    }
                  },
                  onVerticalDragUpdate:
                      (details) => _handleDevicePanelDragUpdate(
                        details,
                        bottomInset: bottomInset,
                      ),
                  onVerticalDragEnd:
                      (details) => _handleDevicePanelDragEnd(
                        details,
                        bottomInset: bottomInset,
                      ),
                  child: Semantics(
                    button: true,
                    label: showExpanded ? '收起设备控制' : '展开设备控制',
                    identifier: 'resonance.player.device-panel.toggle',
                    child: ExcludeSemantics(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          metrics.outerHorizontalPadding,
                          12,
                          metrics.outerHorizontalPadding,
                          0,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 40,
                              height: 6,
                              decoration: BoxDecoration(
                                color: playerTokens.sheetTopPrimaryText,
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ),
                            if (showExpanded)
                              Padding(
                                padding: EdgeInsets.only(
                                  top: metrics.headerTopGap,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '收起控制',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: metrics.headerTitleFontSize,
                                          fontWeight: FontWeight.w500,
                                          color: playerTokens.sheetPrimaryText,
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      onPressed: _closeControlPanel,
                                      iconSize: metrics.headerTrailingIconSize,
                                      constraints: BoxConstraints(
                                        minWidth: metrics.headerIconButtonSize,
                                        minHeight: metrics.headerIconButtonSize,
                                      ),
                                      padding: EdgeInsets.zero,
                                      icon: const Icon(
                                        Icons.expand_more_rounded,
                                        color: Color(0xFF8A8A8A),
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            else
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: 12,
                                  bottom: 12,
                                ),
                                child: _buildDevicePanelButton(
                                  label: actionLabel,
                                  enabled: actionEnabled,
                                  metrics: metrics,
                                  onTap:
                                      actionEnabled
                                          ? () {
                                            if (widget.isDeviceConnected) {
                                              _openControlPanel();
                                              return;
                                            }
                                            context.pushNamed(
                                              RouteNames.controller,
                                            );
                                          }
                                          : null,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (showExpanded)
                  Flexible(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        metrics.outerHorizontalPadding,
                        8,
                        metrics.outerHorizontalPadding,
                        12,
                      ),
                      child: _buildControlPanelContent(
                        playerTokens,
                        controlMode,
                        metrics,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildDevicePanelButton({
    required String label,
    required bool enabled,
    required _DevicePanelMetrics metrics,
    required VoidCallback? onTap,
  }) {
    final playerTokens = widget.playerTokens;
    final contentColor =
        enabled ? const Color(0xFF6A53A7) : const Color(0xFF9E9E9E);
    final buttonShadow = [
      BoxShadow(
        color: const Color(0xFFB8AEDA).withValues(alpha: enabled ? 0.18 : 0.05),
        blurRadius: 18,
        offset: const Offset(0, 10),
      ),
    ];
    final enabledDecoration =
        widget.appearanceMode.isDark
            ? BoxDecoration(
              borderRadius: BorderRadius.circular(35),
              color: playerTokens.deviceConnectButtonBackground,
              boxShadow: buttonShadow,
            )
            : BoxDecoration(
              borderRadius: BorderRadius.circular(35),
              gradient: const LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [
                  Color(0xFFEBE4FF),
                  Color(0xFFFAF9FF),
                  Color(0xFFFFFFFF),
                ],
                stops: [0.0, 0.53, 0.98],
              ),
              boxShadow: buttonShadow,
            );

    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      identifier: 'resonance.player.device-panel.action',
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: Container(
            height: metrics.actionButtonHeight,
            padding: EdgeInsets.symmetric(
              horizontal: metrics.buttonHorizontalPadding,
            ),
            decoration:
                enabled
                    ? enabledDecoration
                    : BoxDecoration(
                      borderRadius: BorderRadius.circular(35),
                      gradient: const LinearGradient(
                        colors: [Color(0xFFE3E3E3), Color(0xFFD8D8D8)],
                      ),
                      boxShadow: buttonShadow,
                    ),
            child: Row(
              children: [
                SizedBox(
                  width: metrics.buttonSideSlotWidth,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: AppIcons.asset(
                      AppIcons.linkBroken,
                      width: metrics.actionButtonIconSize,
                      height: metrics.actionButtonIconSize,
                    ),
                  ),
                ),
                SizedBox(width: metrics.buttonCenterGap),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: metrics.actionButtonFontSize,
                      fontWeight: FontWeight.w500,
                      color: contentColor,
                    ),
                  ),
                ),
                SizedBox(width: metrics.buttonCenterGap),
                SizedBox(
                  width: metrics.buttonSideSlotWidth,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: AppIcons.asset(
                      AppIcons.tripleArrowRight,
                      width: metrics.actionButtonIconSize,
                      height: metrics.actionButtonIconSize,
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

  Widget _buildControlPanelContent(
    PlayerAppearanceTokens playerTokens,
    ResonanceControlMode controlMode,
    _DevicePanelMetrics metrics,
  ) {
    final isResonanceMode = controlMode == ResonanceControlMode.resonance;
    final isPresetMode = controlMode == ResonanceControlMode.preset;
    final isStoryControl = controlMode == ResonanceControlMode.story;
    final controls = ref.watch(activeResonanceMotorControlsProvider);
    final grantedProducts =
        ref.watch(resonanceGrantedProductsProvider).valueOrNull ??
        const <OmaoProductId>{};

    if (isStoryControl) {
      return Semantics(
        container: true,
        liveRegion: true,
        label: '剧情进行中，设备控制已锁定',
        identifier: 'resonance.player.controls.story-locked',
        child: ExcludeSemantics(
          child: Container(
            width: double.infinity,
            padding: EdgeInsets.all(metrics.cardHorizontalPadding),
            decoration: BoxDecoration(
              color: playerTokens.devicePanelCardBackground,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              children: [
                const Icon(Icons.lock_outline, color: Color(0xFF8A8A8A)),
                SizedBox(width: metrics.presetHeaderGap),
                Expanded(
                  child: Text(
                    '剧情进行中，暂不可调整设备控制',
                    style: TextStyle(
                      fontSize: metrics.modeCardFontSize,
                      color: const Color(0xFF8A8A8A),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      physics: const ClampingScrollPhysics(),
      child: Column(
        children: [
          if (isResonanceMode)
            Container(
              decoration: BoxDecoration(
                color: playerTokens.devicePanelCardBackground,
                borderRadius: BorderRadius.circular(18),
              ),
              padding: EdgeInsets.fromLTRB(
                metrics.cardHorizontalPadding,
                metrics.cardTopPadding,
                metrics.cardHorizontalPadding,
                metrics.cardBottomPadding,
              ),
              child: Column(
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '同步共鸣',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: metrics.cardTitleFontSize,
                        fontWeight: FontWeight.w500,
                        color: playerTokens.sheetPrimaryText,
                      ),
                    ),
                  ),
                  SizedBox(height: metrics.cardHeaderGap),
                  ..._buildMotorControlSections(
                    controls,
                    (control) => _buildResonanceMotorSection(
                      control: control,
                      metrics: metrics,
                      playerTokens: playerTokens,
                      // A zero-strength synchronous panel has deliberately
                      // released its grants. Keep the slider usable so this
                      // first explicit user adjustment can request them.
                      enabled:
                          control.intensity == 0 ||
                          grantedProducts.contains(control.motor.product),
                    ),
                    metrics,
                  ),
                ],
              ),
            )
          else
            _isSwitchingToResonance
                ? _buildTransitionCard(
                  label: '正在切换同步共鸣…',
                  metrics: metrics,
                  playerTokens: playerTokens,
                )
                : _buildModeCard(
                  label: '同步共鸣',
                  semanticsIdentifier: 'resonance.player.mode.resonance',
                  metrics: metrics,
                  onTap: _switchToSynchronousResonance,
                  playerTokens: playerTokens,
                ),
          const SizedBox(height: 8),
          if (isPresetMode)
            IgnorePointer(
              ignoring: _isSwitchingToResonance,
              child: Opacity(
                opacity: _isSwitchingToResonance ? 0.45 : 1,
                child: Container(
                  decoration: BoxDecoration(
                    color: playerTokens.devicePanelCardBackground,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  padding: EdgeInsets.fromLTRB(
                    metrics.cardHorizontalPadding,
                    metrics.cardTopPadding,
                    metrics.cardHorizontalPadding,
                    metrics.cardBottomPadding,
                  ),
                  child: Column(
                    children: [
                      ..._buildMotorControlSections(
                        controls,
                        (control) => _buildPresetMotorSection(
                          control: control,
                          metrics: metrics,
                          playerTokens: playerTokens,
                        ),
                        metrics,
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            _buildModeCard(
              label: '使用预设',
              semanticsIdentifier: 'resonance.player.mode.preset',
              metrics: metrics,
              onTap: _activateOrPickPreset,
              playerTokens: playerTokens,
            ),
        ],
      ),
    );
  }

  List<Widget> _withSectionGaps(Iterable<Widget> sections, double gap) {
    final result = <Widget>[];
    for (final section in sections) {
      if (result.isNotEmpty) result.add(SizedBox(height: gap));
      result.add(section);
    }
    return result;
  }

  List<Widget> _buildMotorControlSections(
    AsyncValue<List<ResonanceMotorControlState>> controls,
    Widget Function(ResonanceMotorControlState control) buildSection,
    _DevicePanelMetrics metrics,
  ) => controls.when(
    data:
        (value) =>
            _withSectionGaps(value.map(buildSection), metrics.sectionGap),
    loading:
        () => const [
          Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(child: CircularProgressIndicator()),
          ),
        ],
    error:
        (_, __) => const [
          Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(child: Text('预设加载失败，请稍后重试')),
          ),
        ],
  );

  Widget _buildResonanceMotorSection({
    required ResonanceMotorControlState control,
    required _DevicePanelMetrics metrics,
    required PlayerAppearanceTokens playerTokens,
    required bool enabled,
  }) => switch (control.motor.id) {
    ResonanceMotorId.oneSwing => _buildPresetSection(
      title: control.motor.title,
      strengthSemanticsIdentifier:
          'resonance.player.resonance.${control.motor.semanticsKey}.strength',
      svgPath: AppIcons.swing,
      metrics: metrics,
      playerTokens: playerTokens,
      value: _strengthIndexFromValue(control.intensity).toDouble(),
      enabled: enabled,
      onChanged: (value) {
        final intensity = _strengthValues[value.round()];
        ref
            .read(resonanceIntensityNotifierProvider.notifier)
            .setSwingIntensity(intensity);
      },
    ),
    ResonanceMotorId.oneVibration => _buildPresetSection(
      title: control.motor.title,
      strengthSemanticsIdentifier:
          'resonance.player.resonance.${control.motor.semanticsKey}.strength',
      svgPath: AppIcons.vibration,
      metrics: metrics,
      playerTokens: playerTokens,
      value: _strengthIndexFromValue(control.intensity).toDouble(),
      enabled: enabled,
      onChanged: (value) {
        final intensity = _strengthValues[value.round()];
        ref
            .read(resonanceIntensityNotifierProvider.notifier)
            .setVibrationIntensity(intensity);
      },
    ),
    ResonanceMotorId.mioSuction => _buildPresetSection(
      title: control.motor.title,
      strengthSemanticsIdentifier:
          'resonance.player.resonance.${control.motor.semanticsKey}.strength',
      svgPath: AppIcons.vibration,
      metrics: metrics,
      playerTokens: playerTokens,
      value: _strengthIndexFromValue(control.intensity).toDouble(),
      enabled: enabled,
      onChanged: (value) {
        ref
            .read(resonanceIntensityNotifierProvider.notifier)
            .setMioSuctionIntensity(_strengthValues[value.round()]);
      },
    ),
  };

  Widget _buildPresetMotorSection({
    required ResonanceMotorControlState control,
    required _DevicePanelMetrics metrics,
    required PlayerAppearanceTokens playerTokens,
  }) => switch (control.motor.id) {
    ResonanceMotorId.oneSwing => _buildPresetSectionWithName(
      presetName: control.selectedPreset?.name ?? '请选择预设',
      selectedWaveformSemanticsIdentifier:
          'resonance.player.preset.${control.motor.semanticsKey}.selected-waveform',
      switchSemanticsIdentifier:
          'resonance.player.preset.${control.motor.semanticsKey}.switch',
      title: control.motor.title,
      strengthSemanticsIdentifier:
          'resonance.player.preset.${control.motor.semanticsKey}.strength',
      svgPath: AppIcons.swing,
      metrics: metrics,
      playerTokens: playerTokens,
      value: _strengthIndexFromValue(control.intensity).toDouble(),
      onChanged: (value) {
        final intensity = _strengthValues[value.round()];
        _setPresetIntensity(control.motor.id, intensity);
      },
      onSettingsTap: () => _showPresetSelection(control.motor),
    ),
    ResonanceMotorId.oneVibration => _buildPresetSectionWithName(
      presetName: control.selectedPreset?.name ?? '请选择预设',
      selectedWaveformSemanticsIdentifier:
          'resonance.player.preset.${control.motor.semanticsKey}.selected-waveform',
      switchSemanticsIdentifier:
          'resonance.player.preset.${control.motor.semanticsKey}.switch',
      title: control.motor.title,
      strengthSemanticsIdentifier:
          'resonance.player.preset.${control.motor.semanticsKey}.strength',
      svgPath: AppIcons.vibration,
      metrics: metrics,
      playerTokens: playerTokens,
      value: _strengthIndexFromValue(control.intensity).toDouble(),
      onChanged: (value) {
        final intensity = _strengthValues[value.round()];
        _setPresetIntensity(control.motor.id, intensity);
      },
      onSettingsTap: () => _showPresetSelection(control.motor),
    ),
    ResonanceMotorId.mioSuction => _buildPresetSectionWithName(
      presetName: control.selectedPreset?.name ?? '请选择预设',
      selectedWaveformSemanticsIdentifier:
          'resonance.player.preset.${control.motor.semanticsKey}.selected-waveform',
      switchSemanticsIdentifier:
          'resonance.player.preset.${control.motor.semanticsKey}.switch',
      title: control.motor.title,
      strengthSemanticsIdentifier:
          'resonance.player.preset.${control.motor.semanticsKey}.strength',
      svgPath: AppIcons.vibration,
      metrics: metrics,
      playerTokens: playerTokens,
      value: _strengthIndexFromValue(control.intensity).toDouble(),
      onChanged: (value) {
        _setPresetIntensity(control.motor.id, _strengthValues[value.round()]);
      },
      onSettingsTap: () => _showPresetSelection(control.motor),
    ),
  };

  Widget _buildModeCard({
    required String label,
    required String semanticsIdentifier,
    required _DevicePanelMetrics metrics,
    required VoidCallback onTap,
    required PlayerAppearanceTokens playerTokens,
  }) {
    return Semantics(
      button: true,
      label: label,
      identifier: semanticsIdentifier,
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            height: metrics.modeCardHeight,
            padding: EdgeInsets.symmetric(
              horizontal: metrics.cardHorizontalPadding,
            ),
            decoration: BoxDecoration(
              color: playerTokens.devicePanelCardBackground,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: metrics.modeCardFontSize,
                  color: playerTokens.sheetPrimaryText,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTransitionCard({
    required String label,
    required _DevicePanelMetrics metrics,
    required PlayerAppearanceTokens playerTokens,
  }) => Semantics(
    liveRegion: true,
    label: label,
    child: Container(
      height: metrics.modeCardHeight,
      padding: EdgeInsets.symmetric(horizontal: metrics.cardHorizontalPadding),
      decoration: BoxDecoration(
        color: playerTokens.devicePanelCardBackground,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 12),
          Text(
            label,
            style: TextStyle(
              fontSize: metrics.modeCardFontSize,
              color: playerTokens.sheetPrimaryText,
            ),
          ),
        ],
      ),
    ),
  );

  Future<void> _switchToSynchronousResonance() async {
    if (_isSwitchingToResonance) return;
    setState(() => _isSwitchingToResonance = true);
    try {
      AppLogger().info(
        '[Output-Handoff] synchronous resonance hand-off started',
      );
      await Future.wait([
        ref
            .read(oneControllerStateNotifierProvider.notifier)
            .handOffToSynchronousResonance(),
        ref
            .read(mioControllerStateNotifierProvider.notifier)
            .handOffToSynchronousResonance(),
      ]);
      if (!mounted) return;
      final ready = await _waitForOutputTargetsToBecomeAvailable();
      if (!mounted) return;
      if (!ready) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('设备正在停止预设，请稍后重试')));
        return;
      }
      AppLogger().info(
        '[Output-Handoff] synchronous resonance hand-off completed; '
        'opening zero-strength resonance panel',
      );
      ref.read(resonanceControlModeProvider.notifier).state =
          ResonanceControlMode.resonance;
    } finally {
      if (mounted) setState(() => _isSwitchingToResonance = false);
    }
  }

  Future<bool> _waitForOutputTargetsToBecomeAvailable() async {
    const timeout = Duration(seconds: 3);
    const retryInterval = Duration(milliseconds: 25);
    final deadline = DateTime.now().add(timeout);
    while (mounted && DateTime.now().isBefore(deadline)) {
      final pending = ref
          .read(resonanceReadyProductRuntimesProvider)
          .expand((group) => group.runtimes)
          .where(
            (runtime) =>
                ref.read(deviceTargetProvider(runtime.logicalDeviceId))
                    is! DeviceTargetAvailable,
          )
          .map((runtime) => runtime.logicalDeviceId)
          .toList(growable: false);
      if (pending.isEmpty) return true;
      await Future<void>.delayed(retryInterval);
    }
    AppLogger().warning(
      '[Output-Handoff] timed out waiting for output targets to become ready',
    );
    return false;
  }

  Widget _buildPresetSectionWithName({
    required String presetName,
    required String selectedWaveformSemanticsIdentifier,
    required String switchSemanticsIdentifier,
    required String title,
    required String strengthSemanticsIdentifier,
    required String svgPath,
    required _DevicePanelMetrics metrics,
    required PlayerAppearanceTokens playerTokens,
    required double value,
    required ValueChanged<double> onChanged,
    required VoidCallback onSettingsTap,
  }) {
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                identifier: selectedWaveformSemanticsIdentifier,
                label: presetName,
                child: ExcludeSemantics(
                  child: Text(
                    presetName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: metrics.presetNameFontSize,
                      fontWeight: FontWeight.w500,
                      color: playerTokens.sheetPrimaryText,
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(width: metrics.presetHeaderGap),
            Semantics(
              button: true,
              label: '切换预设',
              identifier: switchSemanticsIdentifier,
              child: ExcludeSemantics(
                child: GestureDetector(
                  onTap: onSettingsTap,
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: EdgeInsets.all(metrics.presetSwitchPadding),
                    child: AppIcons.asset(
                      AppIcons.switchPreset,
                      width: metrics.presetSwitchIconSize,
                      height: metrics.presetSwitchIconSize,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        SizedBox(height: metrics.presetHeaderBottomGap),
        _buildPresetSection(
          title: title,
          strengthSemanticsIdentifier: strengthSemanticsIdentifier,
          svgPath: svgPath,
          metrics: metrics,
          playerTokens: playerTokens,
          value: value,
          enabled: true,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _buildPresetSection({
    required String title,
    required String strengthSemanticsIdentifier,
    required String svgPath,
    required _DevicePanelMetrics metrics,
    required PlayerAppearanceTokens playerTokens,
    required double value,
    required bool enabled,
    required ValueChanged<double> onChanged,
  }) {
    return IgnorePointer(
      ignoring: !enabled,
      child: Opacity(
        opacity: enabled ? 1 : 0.38,
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: metrics.sectionIconContainerSize,
                  height: metrics.sectionIconContainerSize,
                  decoration: const BoxDecoration(
                    color: Color(0xFF6A53A7),
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: AppIcons.icon(
                      svgPath,
                      size: metrics.sectionIconSize,
                      color: Colors.white,
                    ),
                  ),
                ),
                SizedBox(width: metrics.sectionTitleGap),
                Text(
                  title,
                  style: TextStyle(
                    fontSize: metrics.sectionTitleFontSize,
                    color: const Color(0xFF797979),
                  ),
                ),
              ],
            ),
            SizedBox(height: metrics.sectionControlsGap),
            _buildStrengthControl(
              semanticsIdentifier: strengthSemanticsIdentifier,
              playerTokens: playerTokens,
              value: value,
              metrics: metrics,
              onChanged: enabled ? onChanged : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStrengthControl({
    required String semanticsIdentifier,
    required PlayerAppearanceTokens playerTokens,
    required double value,
    required _DevicePanelMetrics metrics,
    required ValueChanged<double>? onChanged,
  }) {
    return Column(
      children: [
        SliderTheme(
          data: SliderThemeData(
            trackHeight: metrics.sliderTrackHeight,
            activeTrackColor: playerTokens.sliderActiveTrackColor,
            inactiveTrackColor: playerTokens.sliderInactiveTrackColor,
            thumbColor: Colors.white,
            overlayShape: SliderComponentShape.noOverlay,
          ),
          child: ScalingSlider(
            value: value.clamp(0, 3),
            min: 0,
            max: 3,
            divisions: 3,
            semanticLabel: '设备强度',
            semanticsIdentifier: semanticsIdentifier,
            semanticValueFormatter: (v) {
              const labels = ['关', '弱', '中', '强'];
              final index = v.round().clamp(0, labels.length - 1);
              return labels[index];
            },
            onChanged: onChanged,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '关',
                style: TextStyle(
                  fontSize: metrics.strengthLabelFontSize,
                  color: const Color(0xFF797979),
                ),
              ),
              Text(
                '弱',
                style: TextStyle(
                  fontSize: metrics.strengthLabelFontSize,
                  color: const Color(0xFF797979),
                ),
              ),
              Text(
                '中',
                style: TextStyle(
                  fontSize: metrics.strengthLabelFontSize,
                  color: const Color(0xFF797979),
                ),
              ),
              Text(
                '强',
                style: TextStyle(
                  fontSize: metrics.strengthLabelFontSize,
                  color: const Color(0xFF797979),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _openControlPanel() {
    _snapDevicePanel(
      _DevicePanelSnap.expanded,
      bottomInset: MediaQuery.paddingOf(context).bottom,
    );
  }

  void _closeControlPanel() {
    _snapDevicePanel(
      _DevicePanelSnap.preview,
      bottomInset: MediaQuery.paddingOf(context).bottom,
    );
  }

  double _resolvedDevicePanelHeight({
    required double collapsedPanelHeight,
    required double previewPanelHeight,
    required double expandedPanelHeight,
  }) {
    final current = _devicePanelHeight ?? previewPanelHeight;
    return current.clamp(collapsedPanelHeight, expandedPanelHeight).toDouble();
  }

  double _devicePanelProgress({
    required double panelHeight,
    required double collapsedHeight,
    required double expandedHeight,
  }) {
    if (expandedHeight <= collapsedHeight) return 0;
    return ((panelHeight - collapsedHeight) /
            (expandedHeight - collapsedHeight))
        .clamp(0.0, 1.0);
  }

  void _snapDevicePanel(_DevicePanelSnap snap, {required double bottomInset}) {
    final target = switch (snap) {
      _DevicePanelSnap.collapsed =>
        PlayerBottomDevicePanel.collapsedPanelHeight(bottomInset),
      _DevicePanelSnap.preview => PlayerBottomDevicePanel.previewPanelHeight(
        bottomInset,
      ),
      _DevicePanelSnap.expanded => PlayerBottomDevicePanel.expandedPanelHeight(
        context,
        bottomInset,
      ),
    };

    setState(() {
      _isDraggingDevicePanel = false;
      _devicePanelHeight = target;
    });
  }

  void _handleDevicePanelDragUpdate(
    DragUpdateDetails details, {
    required double bottomInset,
  }) {
    final minHeight = PlayerBottomDevicePanel.collapsedPanelHeight(bottomInset);
    final maxHeight = PlayerBottomDevicePanel.expandedPanelHeight(
      context,
      bottomInset,
    );
    final current = _resolvedDevicePanelHeight(
      collapsedPanelHeight: minHeight,
      previewPanelHeight: PlayerBottomDevicePanel.previewPanelHeight(
        bottomInset,
      ),
      expandedPanelHeight: maxHeight,
    );

    setState(() {
      _isDraggingDevicePanel = true;
      _devicePanelHeight = (current - details.delta.dy).clamp(
        minHeight,
        maxHeight,
      );
    });
  }

  void _handleDevicePanelDragEnd(
    DragEndDetails details, {
    required double bottomInset,
  }) {
    final collapsedHeight = PlayerBottomDevicePanel.collapsedPanelHeight(
      bottomInset,
    );
    final previewHeight = PlayerBottomDevicePanel.previewPanelHeight(
      bottomInset,
    );
    final expandedHeight = PlayerBottomDevicePanel.expandedPanelHeight(
      context,
      bottomInset,
    );
    final current = _resolvedDevicePanelHeight(
      collapsedPanelHeight: collapsedHeight,
      previewPanelHeight: previewHeight,
      expandedPanelHeight: expandedHeight,
    );
    final velocity = details.primaryVelocity ?? 0;

    if (velocity <= -650) {
      if (current < previewHeight - 8) {
        _snapDevicePanel(_DevicePanelSnap.preview, bottomInset: bottomInset);
      } else {
        _snapDevicePanel(_DevicePanelSnap.expanded, bottomInset: bottomInset);
      }
      return;
    }

    if (velocity >= 650) {
      if (current > previewHeight + 32) {
        _snapDevicePanel(_DevicePanelSnap.preview, bottomInset: bottomInset);
      } else {
        _snapDevicePanel(_DevicePanelSnap.collapsed, bottomInset: bottomInset);
      }
      return;
    }

    final candidates = <_DevicePanelSnap, double>{
      _DevicePanelSnap.collapsed: collapsedHeight,
      _DevicePanelSnap.preview: previewHeight,
      _DevicePanelSnap.expanded: expandedHeight,
    };

    final nearest = candidates.entries.reduce(
      (best, candidate) =>
          (candidate.value - current).abs() < (best.value - current).abs()
              ? candidate
              : best,
    );
    _snapDevicePanel(nearest.key, bottomInset: bottomInset);
  }

  /// The first-level preset surface mirrors v19: it exposes each connected
  /// motor's current preset and strength control. Choosing a waveform is a
  /// deliberate second-level action from that motor's switch button.
  void _activateOrPickPreset() {
    // The Controller product states are the shared preset source of truth.
    // Entering this surface must preserve them so switching from Controller
    // to Resonance never loses the selected waveform or current strength.
    // Synchronous and preset playback are mutually exclusive. Do not retain
    // a non-zero synchronous intensity that would reappear on the next switch
    // back to the synchronous panel.
    ref.read(resonanceIntensityNotifierProvider.notifier).resetIntensities();
    ref.read(resonanceControlModeProvider.notifier).state =
        ResonanceControlMode.preset;
  }

  void _showPresetSelection(ResonanceMotorDescriptor motor) {
    final initialControls =
        ref.read(activeResonanceMotorControlsProvider).valueOrNull ??
        const <ResonanceMotorControlState>[];
    final initialControl =
        initialControls
            .where((control) => control.motor.id == motor.id)
            .firstOrNull;
    if (initialControl == null) return;
    var selectedPresetId = initialControl.selectedPresetId;

    void Function(void Function())? sheetSetState;

    final candidatesSubscription = ref.listenManual(
      activeResonanceMotorControlsProvider,
      (_, __) {
        sheetSetState?.call(() {});
      },
    );
    final playerTokens = AppearanceTokenCatalog.player(
      ref.read(appAppearanceProvider),
    );

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: playerTokens.secondarySheetBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      isScrollControlled: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.55,
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            sheetSetState = setSheetState;
            final controls = ref.read(activeResonanceMotorControlsProvider);
            final controlData =
                controls.valueOrNull
                    ?.where((control) => control.motor.id == motor.id)
                    .firstOrNull;

            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 6,
                      decoration: BoxDecoration(
                        color: const Color(0xFFDBD4EE),
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Text(
                        '${motor.title}预设',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                          color: playerTokens.sheetPrimaryText,
                        ),
                      ),
                      const Spacer(),
                      Semantics(
                        button: true,
                        label: '完成使用预设',
                        identifier: 'resonance.player.preset.done',
                        child: ExcludeSemantics(
                          child: GestureDetector(
                            onTap:
                                controlData == null ||
                                        !controlData.containsPreset(
                                          selectedPresetId,
                                        )
                                    ? null
                                    : () {
                                      _applyPresetSelection(
                                        motor.id,
                                        selectedPresetId,
                                      );
                                      Navigator.of(sheetContext).pop();
                                    },
                            child: const Text(
                              '完成',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w500,
                                color: Color(0xFF6A53A7),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Expanded(
                    child: ListView(
                      padding: EdgeInsets.zero,
                      children: [
                        if (controls.isLoading)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 32),
                            child: Center(child: CircularProgressIndicator()),
                          )
                        else if (controls.hasError)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 24),
                            child: Center(
                              child: TextButton(
                                onPressed:
                                    () => ref.invalidate(
                                      activeResonanceMotorControlsProvider,
                                    ),
                                child: const Text('预设加载失败，点击重试'),
                              ),
                            ),
                          )
                        else ...[
                          if (controlData case final control?) ...[
                            const Padding(
                              padding: EdgeInsets.only(bottom: 8),
                              child: Text(
                                '选择波形',
                                style: TextStyle(
                                  fontSize: 14,
                                  color: Color(0xFF797979),
                                ),
                              ),
                            ),
                            for (final candidate in control.candidates)
                              _PresetRow(
                                name: candidate.name,
                                semanticsIdentifier:
                                    'resonance.player.preset.${control.motor.semanticsKey}.${candidate.id}',
                                isSelected: selectedPresetId == candidate.id,
                                playerTokens: AppearanceTokenCatalog.player(
                                  ref.read(appAppearanceProvider),
                                ),
                                onTap:
                                    () => setSheetState(
                                      () => selectedPresetId = candidate.id,
                                    ),
                              ),
                            const SizedBox(height: 16),
                          ],
                        ],
                        const SizedBox(height: 20),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    ).whenComplete(() {
      sheetSetState = null;
      candidatesSubscription.close();
    });
  }

  void _applyPresetSelection(ResonanceMotorId motor, String? presetId) {
    switch (motor) {
      case ResonanceMotorId.oneSwing:
        final waveform =
            ref
                .read(oneControllerPresetCandidatesProvider)
                .valueOrNull
                ?.swing
                .where(
                  (candidate) => oneResonancePresetId(candidate) == presetId,
                )
                .firstOrNull;
        if (waveform == null) return;
        ref
            .read(oneControllerStateNotifierProvider.notifier)
            .selectSwingWaveform(waveform);
      case ResonanceMotorId.oneVibration:
        final waveform =
            ref
                .read(oneControllerPresetCandidatesProvider)
                .valueOrNull
                ?.vibration
                .where(
                  (candidate) => oneResonancePresetId(candidate) == presetId,
                )
                .firstOrNull;
        if (waveform == null) return;
        ref
            .read(oneControllerStateNotifierProvider.notifier)
            .selectVibrationWaveform(waveform);
      case ResonanceMotorId.mioSuction:
        final applied = ref
            .read(mioControllerStateNotifierProvider.notifier)
            .selectPreset(presetId);
        if (!applied) return;
    }
  }

  void _setPresetIntensity(ResonanceMotorId motor, int intensity) {
    switch (motor) {
      case ResonanceMotorId.oneSwing:
        ref
            .read(oneControllerStateNotifierProvider.notifier)
            .setSwingIntensity(intensity);
      case ResonanceMotorId.oneVibration:
        ref
            .read(oneControllerStateNotifierProvider.notifier)
            .setVibrationIntensity(intensity);
      case ResonanceMotorId.mioSuction:
        ref
            .read(mioControllerStateNotifierProvider.notifier)
            .setStrength(intensity);
    }
  }
}

class _DevicePanelMetrics {
  const _DevicePanelMetrics({
    required this.outerHorizontalPadding,
    required this.headerTopGap,
    required this.headerTitleFontSize,
    required this.headerTrailingIconSize,
    required this.headerIconButtonSize,
    required this.actionButtonHeight,
    required this.buttonHorizontalPadding,
    required this.buttonSideSlotWidth,
    required this.buttonCenterGap,
    required this.actionButtonFontSize,
    required this.actionButtonIconSize,
    required this.cardHorizontalPadding,
    required this.cardTopPadding,
    required this.cardBottomPadding,
    required this.cardHeaderGap,
    required this.cardTitleFontSize,
    required this.modeCardHeight,
    required this.modeCardFontSize,
    required this.sectionGap,
    required this.presetNameFontSize,
    required this.presetHeaderGap,
    required this.presetSwitchPadding,
    required this.presetSwitchIconSize,
    required this.presetHeaderBottomGap,
    required this.sectionIconContainerSize,
    required this.sectionIconSize,
    required this.sectionTitleGap,
    required this.sectionTitleFontSize,
    required this.sectionControlsGap,
    required this.sliderTrackHeight,
    required this.strengthLabelFontSize,
  });

  final double outerHorizontalPadding;
  final double headerTopGap;
  final double headerTitleFontSize;
  final double headerTrailingIconSize;
  final double headerIconButtonSize;
  final double actionButtonHeight;
  final double buttonHorizontalPadding;
  final double buttonSideSlotWidth;
  final double buttonCenterGap;
  final double actionButtonFontSize;
  final double actionButtonIconSize;
  final double cardHorizontalPadding;
  final double cardTopPadding;
  final double cardBottomPadding;
  final double cardHeaderGap;
  final double cardTitleFontSize;
  final double modeCardHeight;
  final double modeCardFontSize;
  final double sectionGap;
  final double presetNameFontSize;
  final double presetHeaderGap;
  final double presetSwitchPadding;
  final double presetSwitchIconSize;
  final double presetHeaderBottomGap;
  final double sectionIconContainerSize;
  final double sectionIconSize;
  final double sectionTitleGap;
  final double sectionTitleFontSize;
  final double sectionControlsGap;
  final double sliderTrackHeight;
  final double strengthLabelFontSize;

  factory _DevicePanelMetrics.fromWidth(double width) {
    if (width <= 360) {
      return const _DevicePanelMetrics(
        outerHorizontalPadding: 16,
        headerTopGap: 12,
        headerTitleFontSize: 15,
        headerTrailingIconSize: 24,
        headerIconButtonSize: 36,
        actionButtonHeight: 50,
        buttonHorizontalPadding: 14,
        buttonSideSlotWidth: 24,
        buttonCenterGap: 6,
        actionButtonFontSize: 15,
        actionButtonIconSize: 22,
        cardHorizontalPadding: 20,
        cardTopPadding: 14,
        cardBottomPadding: 16,
        cardHeaderGap: 12,
        cardTitleFontSize: 15,
        modeCardHeight: 50,
        modeCardFontSize: 15,
        sectionGap: 18,
        presetNameFontSize: 14,
        presetHeaderGap: 6,
        presetSwitchPadding: 2,
        presetSwitchIconSize: 22,
        presetHeaderBottomGap: 10,
        sectionIconContainerSize: 28,
        sectionIconSize: 16,
        sectionTitleGap: 7,
        sectionTitleFontSize: 15,
        sectionControlsGap: 10,
        sliderTrackHeight: 7,
        strengthLabelFontSize: 11,
      );
    }

    if (width <= 390) {
      return const _DevicePanelMetrics(
        outerHorizontalPadding: 18,
        headerTopGap: 13,
        headerTitleFontSize: 15.5,
        headerTrailingIconSize: 25,
        headerIconButtonSize: 38,
        actionButtonHeight: 51,
        buttonHorizontalPadding: 15,
        buttonSideSlotWidth: 26,
        buttonCenterGap: 7,
        actionButtonFontSize: 15.5,
        actionButtonIconSize: 23,
        cardHorizontalPadding: 22,
        cardTopPadding: 15,
        cardBottomPadding: 17,
        cardHeaderGap: 13,
        cardTitleFontSize: 15.5,
        modeCardHeight: 51,
        modeCardFontSize: 15.5,
        sectionGap: 19,
        presetNameFontSize: 15,
        presetHeaderGap: 7,
        presetSwitchPadding: 3,
        presetSwitchIconSize: 23,
        presetHeaderBottomGap: 11,
        sectionIconContainerSize: 29,
        sectionIconSize: 17,
        sectionTitleGap: 8,
        sectionTitleFontSize: 15.5,
        sectionControlsGap: 11,
        sliderTrackHeight: 7.5,
        strengthLabelFontSize: 11.5,
      );
    }

    return const _DevicePanelMetrics(
      outerHorizontalPadding: 20,
      headerTopGap: 14,
      headerTitleFontSize: 16,
      headerTrailingIconSize: 26,
      headerIconButtonSize: 40,
      actionButtonHeight: 52,
      buttonHorizontalPadding: 16,
      buttonSideSlotWidth: 28,
      buttonCenterGap: 8,
      actionButtonFontSize: 16,
      actionButtonIconSize: 24,
      cardHorizontalPadding: 26,
      cardTopPadding: 16,
      cardBottomPadding: 18,
      cardHeaderGap: 14,
      cardTitleFontSize: 16,
      modeCardHeight: 52,
      modeCardFontSize: 16,
      sectionGap: 20,
      presetNameFontSize: 16,
      presetHeaderGap: 8,
      presetSwitchPadding: 4,
      presetSwitchIconSize: 24,
      presetHeaderBottomGap: 12,
      sectionIconContainerSize: 30,
      sectionIconSize: 18,
      sectionTitleGap: 8,
      sectionTitleFontSize: 16,
      sectionControlsGap: 12,
      sliderTrackHeight: 8,
      strengthLabelFontSize: 12,
    );
  }
}

enum _DevicePanelSnap { collapsed, preview, expanded }

class _PresetRow extends StatelessWidget {
  const _PresetRow({
    required this.name,
    required this.semanticsIdentifier,
    required this.isSelected,
    required this.playerTokens,
    required this.onTap,
  });

  final String name;
  final String semanticsIdentifier;
  final bool isSelected;
  final PlayerAppearanceTokens playerTokens;
  final VoidCallback onTap;

  static const _selectedIcon =
      'assets/figma/import/icon_import_cover_select.png';
  static const _unselectedIcon =
      'assets/figma/import/icon_import_cover_select_no.png';

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: isSelected,
      label: name,
      identifier: semanticsIdentifier,
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(
              color:
                  isSelected
                      ? const Color(0xFFEDE6F8)
                      : playerTokens.sheetOptionCardBackground,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Image.asset(
                  isSelected ? _selectedIcon : _unselectedIcon,
                  width: 20,
                  height: 20,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    name,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w400,
                      color: playerTokens.presetRowTextColor,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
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
