import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:omao_app/core/router/route_names.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../../core/storage/app_storage.dart';
import '../../../../core/storage/user_storage_service.dart';
import '../../../../shared/widgets/omao_dialog.dart';
import '../../../../shared/widgets/omao_task_progress_dialog.dart';
import '../../../../shared/widgets/top_banner_toast.dart';
import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_scope.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../application/providers/background_device_control_providers.dart';
import '../../application/providers/controller_connection_flow.dart';
import '../../application/providers/controller_providers.dart';
import '../../application/services/controller_sync_presentation_gate.dart';
import '../../application/services/waveform_config_editing_session.dart';
import '../../application/services/waveform_config_sync_coordinator.dart';
import '../../../resonance/application/providers/signal_providers.dart';
import '../../../resonance/domain/models/player_state.dart';
import '../../controller_assets.dart';
import '../../domain/models/favorite_slot.dart';
import '../../domain/models/waveform.dart';
import '../widgets/android_overlay_permission_sheet.dart';
import '../widgets/controller_background_control_card.dart';
import '../widgets/controller_device_connect_item.dart';
import '../widgets/controller_device_status_card.dart';
import '../widgets/controller_page_background.dart';
import '../widgets/controller_setting_card.dart';

class ControllerScreen extends ConsumerStatefulWidget {
  const ControllerScreen({super.key});

  @override
  ConsumerState<ControllerScreen> createState() => _ControllerScreenState();
}

class _ControllerScreenState extends ConsumerState<ControllerScreen>
    with WidgetsBindingObserver {
  static const _gradientAsset = ControllerAssets.gradientSliding;
  static const List<int> _strengthValues = [0, 33, 66, 100];
  static const _gradientRevealOffset = 20.0;
  static const _topBannerExitAnimationDuration = Duration(milliseconds: 300);

  bool _isDeviceSheetOpen = false;
  bool _showTopGradient = false;
  bool _isConnectRequiredToastVisible = false;
  bool _isRemoteConfigDialogOpen = false;
  bool _isRemoteConfigProcessing = false;
  SessionLease? _remoteConfigConfirmationLease;
  late final WaveformConfigEditingSession _editingSession;
  late final ControllerSyncPresentationGate _syncPresentationGate;
  late final SessionLifecycle _sessionLifecycle;
  late final StreamSubscription<SessionSnapshot> _sessionSubscription;
  Timer? _connectRequiredToastTimer;
  late final BackgroundDeviceControlNotifier _backgroundControlNotifier;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _editingSession = ref.read(waveformConfigEditingSessionProvider);
    _syncPresentationGate = ref.read(controllerSyncPresentationGateProvider);
    _sessionLifecycle = ref.read(sessionLifecycleProvider);
    _sessionSubscription = _sessionLifecycle.changes.listen((_) {
      _dismissStaleRemoteConfigConfirmation();
    });
    _editingSession.addListener(_onEditingSessionChanged);
    _backgroundControlNotifier = ref.read(
      backgroundDeviceControlProvider.notifier,
    );
    // 每次进入控制页都关闭开关与悬浮框，需重新打开才能后台控制。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      unawaited(_backgroundControlNotifier.disableSwitch());
      _retryFailedCatalogInitializationIfAllowed();
    });

    ref.listenManual<ControllerConnectionFlowState>(
      controllerConnectionFlowProvider,
      (previous, next) {
        final errorMessage = next.errorMessage;
        if (errorMessage != null &&
            errorMessage != previous?.errorMessage &&
            mounted) {
          TopBannerToast.show(context, message: errorMessage);
          ref.read(controllerConnectionFlowProvider.notifier).clearError();
        }

        if (next.deviceSheetRequestToken != previous?.deviceSheetRequestToken &&
            next.deviceSheetRequestToken > 0 &&
            mounted) {
          unawaited(_showDeviceSheet());
        }

        if (_wasConnectionPresentationBlocked(previous) &&
            !_isConnectionPresentationBlocked(next)) {
          unawaited(_offerPendingRemoteConfig());
        }
      },
    );
    ref.listenManual<int>(waveformConfigSyncVersionProvider, (_, __) {
      unawaited(_offerPendingRemoteConfig());
    });

    unawaited(ref.read(waveformUsageLogServiceProvider).flushPendingLogs());
    // A failed local edit may have left a durable outbox while the app stayed
    // in the same authenticated session. Page entry is a safe extra retry
    // trigger; the coordinator deduplicates concurrent attempts per channel.
    unawaited(
      ref
          .read(waveformConfigSyncCoordinatorProvider)
          .retryPendingLocalUploads(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_offerPendingRemoteConfig());
    });
  }

  Future<void> _offerPendingRemoteConfig() async {
    if (_isRemoteConfigDialogOpen || !_canPresentRemoteConfig()) {
      return;
    }
    final lease = _sessionLifecycle.activeLease;
    if (lease == null) return;
    // Claim the dialog slot before awaiting the pending-state reconciliation.
    // The post-frame callback and sync-version listener can both arrive while
    // that reconciliation is in flight; claiming afterwards would stack one
    // dialog for every caller.
    _isRemoteConfigDialogOpen = true;
    try {
      final coordinator = ref.read(waveformConfigSyncCoordinatorProvider);
      final pending = await coordinator.pendingForController();
      // A device picker, permission prompt, or another route can be opened
      // while the database reconciliation above is awaiting. Re-check every
      // presentation condition immediately before creating the dialog.
      if (!lease.isCurrent ||
          !mounted ||
          !_canPresentRemoteConfig() ||
          pending.isEmpty) {
        return;
      }
      // Keep the exact local content/version shown by this dialog. The
      // coordinator verifies it again inside its cloud-apply transaction.
      final localGuards = await coordinator.captureLocalGuards(
        pending.map((snapshot) => snapshot.channel),
      );
      if (!lease.isCurrent || !mounted || !_canPresentRemoteConfig()) return;
      final names = pending
          .map(
            (snapshot) =>
                snapshot.channel == WaveformChannel.swing ? '摇摆' : '震动',
          )
          .join(' / ');
      _remoteConfigConfirmationLease = lease;
      final bool? useCloud;
      try {
        useCloud = await showOmaoConfirmDialog(
          context,
          title: '常用配置更新',
          message: '$names 检测到有自定义配置修改记录，是否同步自定义的配置？',
          cancelLabel: '保留当前配置',
          confirmLabel: '使用自定义记录',
          barrierDismissible: false,
          cancelSemanticsIdentifier: 'controller.remote-config.keep-local',
          confirmSemanticsIdentifier: 'controller.remote-config.use-cloud',
        );
      } finally {
        if (identical(_remoteConfigConfirmationLease, lease)) {
          _remoteConfigConfirmationLease = null;
        }
      }
      if (!lease.isCurrent ||
          !mounted ||
          useCloud == null ||
          _editingSession.isEditing) {
        return;
      }
      _isRemoteConfigProcessing = true;
      final progress = showOmaoTaskProgressDialog(
        context,
        title: useCloud ? '正在同步自定义配置' : '正在保存本地配置',
        statusLabel: useCloud ? '正在获取最新配置，请稍候' : '正在同步最新本地配置，请稍候',
        canCancel: false,
        blockBackNavigation: true,
      );
      late final WaveformConfigResolutionResult result;
      try {
        result =
            useCloud
                ? await coordinator.useLatestCloud(
                  pending.map((snapshot) => snapshot.channel),
                  expectedLocalGuards: localGuards,
                )
                : await coordinator.keepLatestLocal(
                  pending.map((snapshot) => snapshot.channel),
                );
      } finally {
        _isRemoteConfigProcessing = false;
        progress.close();
      }
      if (!mounted) return;
      if (result.cancelled) return;
      // Keep cards stable until every selected channel has completed and the
      // progress dialog has been dismissed. Keeping local only changes its
      // outbox, so it deliberately needs no card refresh.
      if (useCloud && result.applied.isNotEmpty) {
        coordinator.notifyResolvedConfigDataChanged();
      }
      if (result.failed.isEmpty && result.localChanged.isEmpty) {
        TopBannerToast.show(context, message: '配置同步完成');
      } else {
        final labels = result.failed.keys
            .map((channel) => channel == WaveformChannel.swing ? '摇摆' : '震动')
            .join('、');
        final protectedLabels = result.localChanged
            .map((channel) => channel == WaveformChannel.swing ? '摇摆' : '震动')
            .join('、');
        final message = switch ((
          result.failed.isEmpty,
          result.localChanged.isEmpty,
          result.succeeded.isEmpty,
        )) {
          (true, false, _) => '$protectedLabels 配置已在处理期间更新，已保留本地配置',
          (false, true, true) => '$labels 配置同步失败，已保留待重试',
          (false, true, false) => '$labels 配置同步失败，其余配置已完成',
          (false, false, _) => '$labels 配置同步失败；$protectedLabels 已保留本地配置',
          _ => '配置同步完成',
        };
        TopBannerToast.show(context, message: message);
      }
    } catch (error) {
      if (mounted) TopBannerToast.show(context, message: '配置同步失败，请稍后重试');
    } finally {
      _isRemoteConfigDialogOpen = false;
    }
  }

  void _handleContentScroll(double offset) {
    final shouldShow = offset > _gradientRevealOffset;
    if (_showTopGradient == shouldShow || !mounted) {
      return;
    }
    setState(() {
      _showTopGradient = shouldShow;
    });
  }

  void _onEditingSessionChanged() {
    if (!mounted || _editingSession.isEditing) return;
    unawaited(_offerPendingRemoteConfig());
  }

  void _dismissStaleRemoteConfigConfirmation() {
    final lease = _remoteConfigConfirmationLease;
    if (lease == null || lease.isCurrent || !mounted) return;
    // The confirmation route may already have been popped by the user's tap
    // while its Future has not resumed yet. In that short interval the lease
    // is still retained, but the controller route is current again; popping
    // now would dismiss the controller page itself.
    if (ModalRoute.of(context)?.isCurrent != false) return;
    _remoteConfigConfirmationLease = null;
    unawaited(Navigator.of(context, rootNavigator: true).maybePop());
  }

  bool _canPresentRemoteConfig() {
    final flow = ref.read(controllerConnectionFlowProvider);
    return _syncPresentationGate.canPresent(
      isMounted: mounted,
      isCurrentRoute: ModalRoute.of(context)?.isCurrent == true,
      isEditing: _editingSession.isEditing,
      isProcessing: _isRemoteConfigProcessing,
      isDeviceSheetOpen: _isDeviceSheetOpen,
      isBluetoothSearching: flow.isSearching,
      isAwaitingDeviceSelection: flow.isAwaitingDeviceSelection,
    );
  }

  bool _isConnectionPresentationBlocked(ControllerConnectionFlowState state) =>
      state.isSearching || state.isAwaitingDeviceSelection;

  bool _wasConnectionPresentationBlocked(
    ControllerConnectionFlowState? state,
  ) => state != null && _isConnectionPresentationBlocked(state);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sessionSubscription.cancel();
    _editingSession.removeListener(_onEditingSessionChanged);
    _connectRequiredToastTimer?.cancel();
    unawaited(_backgroundControlNotifier.disableSwitch());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _syncPresentationGate.updateAppLifecycle(state);
    if (state != AppLifecycleState.resumed || !mounted) {
      return;
    }
    _retryFailedCatalogInitializationIfAllowed();
    unawaited(_offerPendingRemoteConfig());
    unawaited(_handleAppResumed());
  }

  void _retryFailedCatalogInitializationIfAllowed() {
    // Do not re-run healthy catalog work when entering or returning to this
    // page. A known historical-data conflict is retried only after its
    // per-storage backoff window has elapsed.
    if (ref.read(controllerCatalogInitializationProvider).valueOrNull !=
        ControllerCatalogInitializationResult.failed) {
      return;
    }
    final storageEpoch = ref.read(userStorageEpochProvider);
    if (!ref
        .read(controllerCatalogRetryGateProvider)
        .shouldRetry(storageEpoch)) {
      return;
    }
    ref.invalidate(controllerCatalogInitializationProvider);
  }

  Future<void> _handleAppResumed() async {
    if (!Platform.isAndroid) {
      return;
    }
    final bgState = ref.read(backgroundDeviceControlProvider);
    final notifier = ref.read(backgroundDeviceControlProvider.notifier);

    if (bgState.awaitingOverlayGrant && !bgState.isSwitchOn) {
      final activated = await notifier.retryActivateAfterOverlayGrant();
      if (!mounted || !activated) {
        return;
      }
      TopBannerToast.show(context, message: '悬浮框权限已开启', isError: false);
      return;
    }

    // 从桌面回到控制页：关开关、关悬浮框，设备档位保持。
    await notifier.handleForegroundFromAppEntry();
  }

  @override
  Widget build(BuildContext context) {
    final connectionFlow = ref.watch(controllerConnectionFlowProvider);
    ref.watch(backgroundDeviceControlProvider);
    // Phase 1 示例：监听全局外观模式，解析 Controller Token。
    final appearanceMode = ref.watch(appAppearanceProvider);
    final controllerTokens = AppearanceTokenCatalog.controller(appearanceMode);

    return AppearanceScope.controller(
      mode: appearanceMode,
      tokens: controllerTokens,
      child: Scaffold(
        body: Stack(
          children: [
            const ControllerPageBackground(),
            SafeArea(
              child: Column(
                children: [
                  _buildTopBar(context),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                    child: ControllerDeviceStatusCard(
                      deviceName: connectionFlow.deviceName,
                      batteryLevel: connectionFlow.batteryLevel,
                      connectionStatus: connectionFlow.connectionStatus,
                      onConnectionTap:
                          () => _handleConnectionTap(connectionFlow),
                      onEditTap: () {},
                    ),
                  ),
                  Expanded(
                    child: _buildWaveformContent(connectionFlow.isConnected),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWaveformContent(bool isConnected) {
    final uiState = ref.watch(controllerStateNotifierProvider);
    final favoriteSlotsAsync = ref.watch(favoriteSlotsProvider);
    final waveformsAsync = ref.watch(waveformsProvider);
    return favoriteSlotsAsync.when(
      data:
          (slots) => waveformsAsync.when(
            data:
                (waveforms) => _buildControlContent(
                  slots,
                  waveforms,
                  uiState,
                  isConnected,
                ),
            loading: () => const Center(),
            error: (error, _) => _buildWaveformLoadFailure(),
          ),
      loading: () => const Center(),
      error: (error, _) => _buildWaveformLoadFailure(),
    );
  }

  /// Retries only the data that backs the controller setting cards. The
  /// connection flow remains intact, so an already connected device is not
  /// disconnected merely because local catalog initialization failed.
  void _retryWaveformLoad() {
    ref
      ..invalidate(controllerCatalogInitializationProvider)
      ..invalidate(waveformsProvider)
      ..invalidate(favoriteSlotsProvider);
  }

  Future<void> _restoreWaveformConfiguration() async {
    final confirmed = await showOmaoConfirmDialog(
      context,
      title: '重置控制器配置',
      message: '此操作可能删除本机所有自定义波形、关键帧和常用槽位，并恢复默认设置，此操作不可撤销。',
      cancelLabel: '取消',
      confirmLabel: '重置',
      barrierDismissible: false,
      cancelSemanticsIdentifier: 'controller.waveform-reset.cancel',
      confirmSemanticsIdentifier: 'controller.waveform-reset.confirm',
    );
    if (!mounted || confirmed != true) return;

    final progress = showOmaoTaskProgressDialog(
      context,
      title: '重置控制器配置',
      statusLabel: '正在重置控制器，请稍候',
      canCancel: false,
      blockBackNavigation: true,
    );
    WaveformConfigFactoryResetResult? result;
    try {
      result =
          await ref
              .read(waveformConfigSyncCoordinatorProvider)
              .restoreFactoryDefaultsAndFetchRemote();
    } catch (error, stackTrace) {
      AppLogger().error(
        '[Controller] waveform configuration reset failed',
        error: error,
        stackTrace: stackTrace,
      );
    } finally {
      progress.close();
    }
    if (!mounted) return;
    if (result == null) {
      TopBannerToast.show(context, message: '重置失败，请稍后重试');
      return;
    }
    _retryWaveformLoad();
    final message = switch (result) {
      WaveformConfigFactoryResetResult.remoteConfigurationApplied =>
        '已恢复控制器配置并同步远端配置',
      WaveformConfigFactoryResetResult.officialDefaultsRetained => '已恢复官方默认预设',
      WaveformConfigFactoryResetResult.officialDefaultsAfterRemoteFailure =>
        '远端配置无效，已恢复官方默认预设',
      WaveformConfigFactoryResetResult.cancelled => '账号已切换，未修改当前配置',
    };
    TopBannerToast.show(context, message: message, isError: false);
  }

  Widget _buildWaveformLoadFailure() {
    return Center(
      child: Semantics(
        container: true,
        identifier: 'controller.waveform-load.error',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('控制器配置加载失败'),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _retryWaveformLoad,
              style: FilledButton.styleFrom(
                backgroundColor: ControllerAssets.accent,
                foregroundColor: Colors.white,
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.all(Radius.circular(999)),
                ),
              ),
              child: Semantics(
                identifier: 'controller.waveform-load.retry',
                button: true,
                child: const Text('重试'),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _restoreWaveformConfiguration,
              style: FilledButton.styleFrom(
                backgroundColor: ControllerAssets.accent,
                foregroundColor: Colors.white,
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.all(Radius.circular(999)),
                ),
              ),
              child: Semantics(
                identifier: 'controller.waveform-load.reinitialize',
                button: true,
                child: const Text('重置控制器配置'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildControlContent(
    List<FavoriteSlot> slots,
    List<Waveform> waveforms,
    ControllerUiState uiState,
    bool isConnected,
  ) {
    final isStoryControl =
        ref.watch(signalModeNotifierProvider) == SignalMode.story;
    final strengthEnabled = isConnected && !isStoryControl;
    final strengthDisabledHint = isStoryControl ? '剧情进行中，暂不可调整设备控制' : '请先连接设备';
    final swingPages = _buildWaveformPages(
      WaveformChannel.swing,
      slots,
      waveforms,
    );
    final vibrationPages = _buildWaveformPages(
      WaveformChannel.vibration,
      slots,
      waveforms,
    );
    final swingSelection = _resolveSelection(
      channel: WaveformChannel.swing,
      selectedWaveform: uiState.selectedSwingWaveform,
      slots: slots,
    );
    final vibrationSelection = _resolveSelection(
      channel: WaveformChannel.vibration,
      selectedWaveform: uiState.selectedVibrationWaveform,
      slots: slots,
    );

    return Stack(
      children: [
        Positioned.fill(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            color: _showTopGradient ? Colors.transparent : Colors.transparent,
            child: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification.metrics.axis == Axis.vertical) {
                  _handleContentScroll(notification.metrics.pixels);
                }
                return false;
              },
              child: Semantics(
                container: true,
                identifier: 'controller.content.scroll',
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                  child: Column(
                    children: [
                      ControllerSettingCard(
                        title: '摇摆设置',
                        headerIconAsset: ControllerAssets.swingTag,
                        waveformIconAsset: ControllerAssets.swingItemTag,
                        waveformSelectedAnimationAsset:
                            ControllerAssets.swingItemAnimation,
                        waveformPages: swingPages,
                        selectedPageIndex: swingSelection.pageIndex,
                        selectedItemIndex: swingSelection.itemIndex,
                        strengthIndex: _strengthIndexFromValue(
                          uiState.swingIntensity,
                        ),
                        onWaveformSelected:
                            (pageIndex, itemIndex) => _selectWaveform(
                              channel: WaveformChannel.swing,
                              pageIndex: pageIndex,
                              itemIndex: itemIndex,
                              slots: slots,
                              waveforms: waveforms,
                            ),
                        onStrengthChanged:
                            (index) => _setPresetSwingIntensity(
                              _strengthValues[index],
                            ),
                        isStrengthEnabled: strengthEnabled,
                        onStrengthDisabledInteraction:
                            isStoryControl
                                ? _showStoryControlLockedToast
                                : _showConnectRequiredToast,
                        strengthSemanticHint: strengthDisabledHint,
                        onSettingsTap: () {
                          context.pushNamed(
                            RouteNames.editWaveformsMain,
                            extra: WaveformChannel.swing,
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                      ControllerSettingCard(
                        title: '震动设置',
                        headerIconAsset: ControllerAssets.vibratingTag,
                        waveformIconAsset: ControllerAssets.vibratingItemTag,
                        waveformSelectedAnimationAsset:
                            ControllerAssets.vibratingItemAnimation,
                        waveformPages: vibrationPages,
                        selectedPageIndex: vibrationSelection.pageIndex,
                        selectedItemIndex: vibrationSelection.itemIndex,
                        strengthIndex: _strengthIndexFromValue(
                          uiState.vibrationIntensity,
                        ),
                        onWaveformSelected:
                            (pageIndex, itemIndex) => _selectWaveform(
                              channel: WaveformChannel.vibration,
                              pageIndex: pageIndex,
                              itemIndex: itemIndex,
                              slots: slots,
                              waveforms: waveforms,
                            ),
                        onStrengthChanged:
                            (index) => _setPresetVibrationIntensity(
                              _strengthValues[index],
                            ),
                        isStrengthEnabled: strengthEnabled,
                        onStrengthDisabledInteraction:
                            isStoryControl
                                ? _showStoryControlLockedToast
                                : _showConnectRequiredToast,
                        strengthSemanticHint: strengthDisabledHint,
                        onSettingsTap: () {
                          context.pushNamed(
                            RouteNames.editWaveformsMain,
                            extra: WaveformChannel.vibration,
                          );
                        },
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
                              () => _handleBackgroundControlSwitchTap(
                                isConnected: isConnected,
                                isSwitchOn:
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
        ),
        if (!AppStorage.isDarkOpen)
          Positioned(
            top: -20,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 180),
                opacity: _showTopGradient ? 1 : 0,
                child: Image.asset(
                  _gradientAsset,
                  height: 60,
                  fit: BoxFit.fill,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildTopBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      child: SizedBox(
        height: 44,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Semantics(
                button: true,
                label: '返回',
                identifier: 'controller.screen.back',
                onTap: () => Navigator.of(context).maybePop(),
                child: ExcludeSemantics(
                  child: GestureDetector(
                    onTap: () => Navigator.of(context).maybePop(),
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.24),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.chevron_left_rounded,
                        color: Colors.white,
                        size: 24,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Semantics(
              header: true,
              child: const Text(
                '控制',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _handleBackgroundControlSwitchTap({
    required bool isConnected,
    required bool isSwitchOn,
  }) async {
    if (!Platform.isAndroid) {
      return;
    }
    if (isSwitchOn) {
      return;
    }

    if (!isConnected) {
      TopBannerToast.show(context, message: '请先连接蓝牙设备');
      return;
    }

    final notifier = ref.read(backgroundDeviceControlProvider.notifier);
    final bridge = ref.read(backgroundDeviceControlBridgeProvider);
    final hasOverlay = await bridge.isOverlayPermissionGranted();
    if (!mounted) {
      return;
    }
    if (!hasOverlay) {
      final goSettings = await AndroidOverlayPermissionSheet.show(context);
      if (!mounted) {
        return;
      }
      if (goSettings != true) {
        return;
      }
      notifier.markAwaitingOverlayGrant();
      await bridge.openOverlayPermissionSettings();
      return;
    }

    final enabled = await notifier.tryEnableSwitch();
    if (!enabled && mounted) {
      TopBannerToast.show(context, message: '开启悬浮控制失败');
    }
  }

  Future<void> _handleConnectionTap(
    ControllerConnectionFlowState connectionFlow,
  ) async {
    final notifier = ref.read(controllerConnectionFlowProvider.notifier);

    if (connectionFlow.isConnected) {
      await notifier.disconnect();
      return;
    }

    if (connectionFlow.isConnecting) {
      return;
    }

    await notifier.startScan();
  }

  void _showConnectRequiredToast() {
    if (!mounted || _isConnectRequiredToastVisible) {
      return;
    }
    // 该提示在屏幕可见期间只允许存在一份，避免连续拖动强度时重复叠加弹出。
    _isConnectRequiredToastVisible = true;
    TopBannerToast.show(context, message: '请先连接设备');
    _connectRequiredToastTimer?.cancel();
    _connectRequiredToastTimer = Timer(
      TopBannerToast.defaultDuration + _topBannerExitAnimationDuration,
      () {
        _isConnectRequiredToastVisible = false;
      },
    );
  }

  void _showStoryControlLockedToast() {
    if (!mounted || _isConnectRequiredToastVisible) {
      return;
    }
    _isConnectRequiredToastVisible = true;
    TopBannerToast.show(context, message: '剧情进行中，暂不可调整设备控制');
    _connectRequiredToastTimer?.cancel();
    _connectRequiredToastTimer = Timer(
      TopBannerToast.defaultDuration + _topBannerExitAnimationDuration,
      () {
        _isConnectRequiredToastVisible = false;
      },
    );
  }

  void _setPresetSwingIntensity(int intensity) {
    ref
        .read(signalModeNotifierProvider.notifier)
        .setPresetSwingIntensity(intensity);
  }

  void _setPresetVibrationIntensity(int intensity) {
    ref
        .read(signalModeNotifierProvider.notifier)
        .setPresetVibrationIntensity(intensity);
  }

  Future<void> _showDeviceSheet() async {
    if (_isDeviceSheetOpen || !mounted) {
      return;
    }

    _isDeviceSheetOpen = true;
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (context) => const _ControllerDeviceSheet(),
      );
    } finally {
      _isDeviceSheetOpen = false;
    }

    final notifier = ref.read(controllerConnectionFlowProvider.notifier);
    final latestState = ref.read(controllerConnectionFlowProvider);
    if (!latestState.isConnected && latestState.isAwaitingDeviceSelection) {
      await notifier.cancelDeviceSelection();
    }
    if (mounted) unawaited(_offerPendingRemoteConfig());
  }

  void _selectWaveform({
    required WaveformChannel channel,
    required int pageIndex,
    required int itemIndex,
    required List<FavoriteSlot> slots,
    required List<Waveform> waveforms,
  }) {
    final selectedSlot = _findSlot(
      channel: channel,
      pageIndex: pageIndex,
      itemIndex: itemIndex,
      slots: slots,
    );
    AppLogger().debug(
      'ControllerScreen: select waveform '
      'channel=${channel.name} pageIndex=$pageIndex itemIndex=$itemIndex',
    );
    if (selectedSlot == null) {
      return;
    }

    final waveform = _findWaveform(selectedSlot.waveformId, waveforms);
    if (waveform == null || waveform.name.trim().isEmpty) {
      return;
    }

    final notifier = ref.read(controllerStateNotifierProvider.notifier);
    if (channel == WaveformChannel.swing) {
      notifier.selectSwingWaveform(waveform);
      return;
    }
    notifier.selectVibrationWaveform(waveform);
  }

  List<List<ControllerWaveformItemData>> _buildWaveformPages(
    WaveformChannel channel,
    List<FavoriteSlot> slots,
    List<Waveform> waveforms,
  ) {
    return List.generate(3, (pageIndex) {
      final pageSlots =
          slots
              .where(
                (slot) => slot.channel == channel && slot.page == pageIndex,
              )
              .toList()
            ..sort((a, b) => a.index.compareTo(b.index));
      final slotByIndex = {for (final slot in pageSlots) slot.index: slot};

      return List.generate(4, (itemIndex) {
        final slot = slotByIndex[itemIndex];
        if (slot == null) {
          return const ControllerWaveformItemData(name: '', isEmpty: true);
        }

        final waveform = _findWaveform(slot.waveformId, waveforms);
        final name = waveform?.name.trim() ?? '';
        return ControllerWaveformItemData(name: name, isEmpty: name.isEmpty);
      });
    });
  }

  _WaveformSelection _resolveSelection({
    required WaveformChannel channel,
    required Waveform? selectedWaveform,
    required List<FavoriteSlot> slots,
  }) {
    if (selectedWaveform == null) {
      return const _WaveformSelection(pageIndex: 0, itemIndex: 0);
    }

    for (final slot in slots) {
      if (slot.channel == channel && slot.waveformId == selectedWaveform.id) {
        return _WaveformSelection(pageIndex: slot.page, itemIndex: slot.index);
      }
    }

    return const _WaveformSelection(pageIndex: 0, itemIndex: 0);
  }

  FavoriteSlot? _findSlot({
    required WaveformChannel channel,
    required int pageIndex,
    required int itemIndex,
    required List<FavoriteSlot> slots,
  }) {
    for (final slot in slots) {
      if (slot.channel == channel &&
          slot.page == pageIndex &&
          slot.index == itemIndex) {
        return slot;
      }
    }
    return null;
  }

  Waveform? _findWaveform(int waveformId, List<Waveform> waveforms) {
    for (final waveform in waveforms) {
      if (waveform.id == waveformId) {
        return waveform;
      }
    }
    return null;
  }

  int _strengthIndexFromValue(int value) {
    if (value <= 0) {
      return 0;
    }
    if (value <= 33) {
      return 1;
    }
    if (value <= 66) {
      return 2;
    }
    return 3;
  }
}

class _ControllerDeviceSheet extends ConsumerStatefulWidget {
  const _ControllerDeviceSheet();

  @override
  ConsumerState<_ControllerDeviceSheet> createState() =>
      _ControllerDeviceSheetState();
}

class _ControllerDeviceSheetState
    extends ConsumerState<_ControllerDeviceSheet> {
  bool _closeRequested = false;

  @override
  Widget build(BuildContext context) {
    final connectionFlow = ref.watch(controllerConnectionFlowProvider);

    if (connectionFlow.isConnected && !_closeRequested) {
      _closeRequested = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        final route = ModalRoute.of(context);
        if (route?.isCurrent != true) {
          return;
        }
        Navigator.of(context).pop();
      });
    }

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Semantics(
                  header: true,
                  child: const Text(
                    '发现附近设备',
                    style: TextStyle(
                      color: Color(0xFF333333),
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const Spacer(),
                Semantics(
                  button: true,
                  label: '取消',
                  identifier: 'controller.connection.sheet.cancel',
                  onTap: () => Navigator.of(context).pop(),
                  child: ExcludeSemantics(
                    child: GestureDetector(
                      onTap: () => Navigator.of(context).pop(),
                      child: const Text(
                        '取消',
                        style: TextStyle(
                          color: ControllerAssets.accent,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 12),
            if (!connectionFlow.hasMultipleDevices &&
                !connectionFlow.isConnecting)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 12),
                      Text(
                        '正在搜索设备...',
                        style: TextStyle(
                          color: Color(0xFF666666),
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: connectionFlow.devices.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final device = connectionFlow.devices[index];
                    return ControllerDeviceConnectItem(
                      device: device,
                      isConnecting:
                          connectionFlow.connectingDeviceId == device.id,
                      onConnect:
                          () => ref
                              .read(controllerConnectionFlowProvider.notifier)
                              .connectDevice(device),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

@immutable
class _WaveformSelection {
  const _WaveformSelection({required this.pageIndex, required this.itemIndex});

  final int pageIndex;
  final int itemIndex;
}
