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
import '../../../../shared/widgets/omao_primary_button.dart';
import '../../../../shared/widgets/top_banner_toast.dart';
import '../../application/providers/background_device_control_providers.dart';
import '../../application/providers/controller_connection_flow.dart';
import '../../application/providers/controller_providers.dart';
import '../../application/models/controller_catalog_initialization_result.dart';
import '../../application/services/controller_catalog_initialization_recovery_policy.dart';
import '../../application/services/controller_configuration_reset_coordinator.dart';
import '../../application/services/controller_sync_presentation_gate.dart';
import '../../application/services/waveform_config_editing_session.dart';
import '../../application/services/waveform_config_sync_coordinator.dart';
import '../../../resonance/application/providers/signal_providers.dart';
import '../../../resonance/domain/models/player_state.dart';
import '../../controller_assets.dart';
import '../../domain/models/controller_preset_candidates.dart';
import '../../domain/models/waveform.dart';
import '../widgets/android_overlay_permission_sheet.dart';
import '../widgets/controller_background_control_card.dart';
import '../widgets/controller_device_connect_item.dart';
import '../widgets/controller_device_status_card.dart';
import '../widgets/controller_motor_waveform_card.dart';
import '../widgets/controller_page_shell.dart';
import '../widgets/controller_one_product_content.dart';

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
  bool _hasRetriedConfigurationRepair = false;
  bool _hasRetriedWaveformRead = false;
  bool _publicationRefreshScheduled = false;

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
    ref.listenManual<AsyncValue<ControllerCatalogInitializationResult>>(
      controllerCatalogInitializationProvider,
      (_, next) => _handleCatalogInitializationStateChanged(next),
      fireImmediately: true,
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
    if (ref.read(controllerCatalogInitializationProvider).valueOrNull
        is! ControllerCatalogInitializationFailed) {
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

  void _handleCatalogInitializationStateChanged(
    AsyncValue<ControllerCatalogInitializationResult> state,
  ) {
    final result = state.valueOrNull;
    if (result is ControllerCatalogInitializationSucceeded ||
        result is ControllerCatalogInitializationStale ||
        result is ControllerCatalogInitializationFailed &&
            result.code !=
                ControllerCatalogInitializationFailureCode
                    .configurationRepairFailed) {
      _hasRetriedConfigurationRepair = false;
    }
    if (result is! ControllerCatalogInitializationFailed ||
        result.code !=
            ControllerCatalogInitializationFailureCode
                .readRefreshPublicationFailed) {
      _publicationRefreshScheduled = false;
    }
    if (result is! ControllerCatalogInitializationFailed ||
        result.code !=
            ControllerCatalogInitializationFailureCode
                .readRefreshPublicationFailed ||
        _publicationRefreshScheduled) {
      return;
    }
    _publicationRefreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _refreshWaveformReads();
    });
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
    return ControllerPageShell(content: _buildWaveformContent(connectionFlow));
  }

  Widget _buildWaveformContent(ControllerConnectionFlowState connectionFlow) {
    final initialization = ref.watch(controllerCatalogInitializationProvider);
    return initialization.when(
      loading: () => _buildOneProductFallback(connectionFlow, const Center()),
      error:
          (_, __) => _buildOneProductFallback(
            connectionFlow,
            _buildStorageRecoveryFailure(),
          ),
      data:
          (result) => _buildInitializedWaveformContent(
            result: result,
            connectionFlow: connectionFlow,
          ),
    );
  }

  Widget _buildInitializedWaveformContent({
    required ControllerCatalogInitializationResult result,
    required ControllerConnectionFlowState connectionFlow,
  }) {
    if (result is ControllerCatalogInitializationSucceeded ||
        result is ControllerCatalogInitializationFailed &&
            result.code ==
                ControllerCatalogInitializationFailureCode
                    .readRefreshPublicationFailed) {
      return _buildWaveformReadContent(connectionFlow);
    }
    if (result is ControllerCatalogInitializationStale) {
      return _buildOneProductFallback(connectionFlow, const Center());
    }
    final failure = result as ControllerCatalogInitializationFailed;
    return switch (const ControllerCatalogInitializationRecoveryPolicy()
        .actionFor(failure)) {
      ControllerCatalogInitializationRecoveryAction.retryOnly =>
        _buildOneProductFallback(
          connectionFlow,
          _buildWaveformLoadFailure(
            message: '控制器官方目录暂不可用',
            retryLabel: '重试',
            onRetry: _retryCatalogInitialization,
          ),
        ),
      ControllerCatalogInitializationRecoveryAction.retryAndReset =>
        _buildOneProductFallback(
          connectionFlow,
          _buildWaveformLoadFailure(
            message: '控制器配置修复失败',
            retryLabel: '重试',
            onRetry: _retryCatalogInitialization,
            showReset: _hasRetriedConfigurationRepair,
          ),
        ),
      ControllerCatalogInitializationRecoveryAction.storageRecovery =>
        _buildOneProductFallback(
          connectionFlow,
          _buildStorageRecoveryFailure(),
        ),
      ControllerCatalogInitializationRecoveryAction.none ||
      ControllerCatalogInitializationRecoveryAction.refreshReadsOnly =>
        _buildOneProductFallback(connectionFlow, const Center()),
    };
  }

  Widget _buildWaveformReadContent(
    ControllerConnectionFlowState connectionFlow,
  ) {
    final uiState = ref.watch(controllerStateNotifierProvider);
    final candidatesAsync = ref.watch(controllerPresetCandidatesProvider);
    return candidatesAsync.when(
      data: (candidates) {
        _clearWaveformReadFailureRecoveryAfterSuccess();
        return ControllerOneProductContent(
          candidates: candidates,
          uiState: uiState,
          isConnected: connectionFlow.isConnected,
          deviceName: connectionFlow.deviceName,
          batteryLevel: connectionFlow.batteryLevel,
          connectionStatus: connectionFlow.connectionStatus,
          onConnectionTap: () => _handleConnectionTap(connectionFlow),
          showTopGradient: _showTopGradient,
          onContentScroll: _handleContentScroll,
          onWaveformSelected: (channel, pageIndex, itemIndex, presets) {
            _selectWaveform(
              channel: channel,
              pageIndex: pageIndex,
              itemIndex: itemIndex,
              presets: presets,
            );
          },
          onSwingIntensityChanged: _setPresetSwingIntensity,
          onVibrationIntensityChanged: _setPresetVibrationIntensity,
          onConnectRequired: _showConnectRequiredToast,
          onStoryControlLocked: _showStoryControlLockedToast,
          onBackgroundControlSwitchTap:
              (isConnected, isSwitchOn) => _handleBackgroundControlSwitchTap(
                isConnected: isConnected,
                isSwitchOn: isSwitchOn,
              ),
        );
      },
      loading: () => _buildOneProductFallback(connectionFlow, const Center()),
      error:
          (error, _) => _buildOneProductFallback(
            connectionFlow,
            _buildWaveformLoadFailure(
              onRetry: _retryWaveformReads,
              retryLabel: '重新加载',
              showReset: _hasRetriedWaveformRead,
            ),
          ),
    );
  }

  Widget _buildOneProductFallback(
    ControllerConnectionFlowState connectionFlow,
    Widget content,
  ) => SingleChildScrollView(
    key: const PageStorageKey('controller.product.one.scroll'),
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
    child: Column(
      children: [
        ControllerDeviceStatusCard(
          deviceName: connectionFlow.deviceName,
          batteryLevel: connectionFlow.batteryLevel,
          connectionStatus: connectionFlow.connectionStatus,
          onConnectionTap: () => _handleConnectionTap(connectionFlow),
          onEditTap: () {},
        ),
        const SizedBox(height: 12),
        content,
      ],
    ),
  );

  /// A first transient DAO/read failure is retried without interruption. If
  /// the explicit retry also fails, offer the same user-confirmed, scoped
  /// controller reset used for an initialization repair failure.
  void _retryWaveformReads() {
    if (!_hasRetriedWaveformRead) {
      setState(() {
        _hasRetriedWaveformRead = true;
      });
    }
    _refreshWaveformReads();
  }

  void _clearWaveformReadFailureRecoveryAfterSuccess() {
    if (!_hasRetriedWaveformRead) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_hasRetriedWaveformRead) return;
      setState(() {
        _hasRetriedWaveformRead = false;
      });
    });
  }

  void _refreshWaveformReads() {
    ref
      ..invalidate(waveformsProvider)
      ..invalidate(favoriteSlotsProvider)
      ..invalidate(controllerPresetCandidatesProvider);
  }

  /// Re-runs catalog initialization after an initialization failure. The
  /// connection flow remains intact, so an already connected device is not
  /// disconnected merely because local configuration recovery is retried.
  void _retryCatalogInitialization() {
    final result =
        ref.read(controllerCatalogInitializationProvider).valueOrNull;
    if (result is ControllerCatalogInitializationFailed &&
        result.code ==
            ControllerCatalogInitializationFailureCode
                .configurationRepairFailed) {
      setState(() {
        _hasRetriedConfigurationRepair = true;
      });
    }
    ref
      ..invalidate(controllerCatalogInitializationProvider)
      ..invalidate(waveformsProvider)
      ..invalidate(favoriteSlotsProvider)
      ..invalidate(controllerPresetCandidatesProvider);
  }

  Future<void> _restoreWaveformConfiguration() async {
    // Capture the target before the confirmation dialog awaits. A confirmation
    // that belongs to an old account must never reset the account selected
    // while the dialog was open.
    final lease = _sessionLifecycle.activeLease;
    final storageEpoch = ref.read(userStorageEpochProvider);
    if (lease == null) return;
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
    if (!mounted || confirmed != true || !lease.isCurrent) return;
    if (ref.read(userStorageEpochProvider) != storageEpoch) return;

    final progress = showOmaoTaskProgressDialog(
      context,
      title: '重置控制器配置',
      statusLabel: '正在重置控制器，请稍候',
      canCancel: false,
      blockBackNavigation: true,
    );
    ControllerConfigurationResetOutcome? result;
    try {
      final storage = ref.read(userStorageNotifierProvider).requireValue;
      result = await storage.writeCoordinator.run(
        'controller.catalog.reset',
        () => ref
            .read(controllerConfigurationResetCoordinatorProvider)
            .reset(
              ControllerConfigurationResetRequest(
                lease: lease,
                storageEpoch: storageEpoch,
                resetAuthorized: true,
              ),
            ),
      );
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
    final message = switch (result) {
      ControllerConfigurationResetSuccess() => '已恢复官方默认预设',
      ControllerConfigurationResetCommittedButUnpublished() =>
        '已恢复官方默认预设，正在刷新页面',
      ControllerConfigurationResetFailure(
        kind: ControllerConfigurationResetFailureKind.staleSession,
      ) =>
        null,
      ControllerConfigurationResetFailure(
        kind: ControllerConfigurationResetFailureKind.authorityUnavailable,
      ) =>
        '无法获取官方配置，请稍后重试',
      ControllerConfigurationResetFailure(
        kind: ControllerConfigurationResetFailureKind.invalidAuthority,
      ) =>
        '官方配置无效，请稍后重试',
      ControllerConfigurationResetFailure() => '重置失败，请稍后重试',
    };
    if (result is ControllerConfigurationResetSuccess ||
        result is ControllerConfigurationResetCommittedButUnpublished) {
      _retryCatalogInitialization();
    }
    if (message != null) {
      TopBannerToast.show(
        context,
        message: message,
        isError: result is ControllerConfigurationResetFailure,
      );
    }
  }

  Widget _buildStorageRecoveryFailure() {
    return Center(
      child: Semantics(
        container: true,
        identifier: 'controller.waveform-load.storage-recovery',
        child: const Text('用户数据暂不可用，请重新登录或稍后重试'),
      ),
    );
  }

  Widget _buildWaveformLoadFailure({
    required VoidCallback onRetry,
    String message = '控制器配置加载失败',
    String retryLabel = '重试',
    bool showReset = false,
  }) {
    return Center(
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        identifier: 'controller.waveform-load.error',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message),
            const SizedBox(height: 8),
            SizedBox(
              width: 220,
              child: OmaoPrimaryButton(
                label: retryLabel,
                semanticsIdentifier: 'controller.waveform-load.retry',
                onTap: onRetry,
              ),
            ),
            if (showReset) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: 220,
                child: OmaoPrimaryButton(
                  label: '重置控制器配置',
                  semanticsIdentifier: 'controller.waveform-load.reinitialize',
                  onTap: _restoreWaveformConfiguration,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // Kept temporarily while the split is reviewed against existing history;
  // ControllerOneProductContent is the active ONE product-content path.
  // ignore: unused_element
  Widget _buildControlContent(
    ControllerPresetCandidates candidates,
    ControllerUiState uiState,
    bool isConnected,
  ) {
    final isStoryControl =
        ref.watch(signalModeNotifierProvider) == SignalMode.story;
    final strengthEnabled = isConnected && !isStoryControl;
    final strengthDisabledHint = isStoryControl ? '剧情进行中，暂不可调整设备控制' : '请先连接设备';
    final swingPages = _buildWaveformPages(
      candidates.resolvedForChannel(WaveformChannel.swing),
    );
    final vibrationPages = _buildWaveformPages(
      candidates.resolvedForChannel(WaveformChannel.vibration),
    );
    final swingSelection = _resolveSelection(
      selectedWaveform: uiState.selectedSwingWaveform,
      presets: candidates.resolvedForChannel(WaveformChannel.swing),
    );
    final vibrationSelection = _resolveSelection(
      selectedWaveform: uiState.selectedVibrationWaveform,
      presets: candidates.resolvedForChannel(WaveformChannel.vibration),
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
                      ControllerMotorWaveformCard(
                        cardId: 'one-swing',
                        title: '摇摆设置',
                        semanticLabel: 'OMAO-ONE 摇摆控制',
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
                              presets: candidates.resolvedForChannel(
                                WaveformChannel.swing,
                              ),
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
                        strengthSemanticLabel: '摇摆强度',
                        strengthSemanticsIdentifier:
                            'controller.motor-card.one-swing.strength',
                        onSettingsTap: () {
                          context.pushNamed(
                            RouteNames.editWaveformsMain,
                            extra: WaveformChannel.swing,
                          );
                        },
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
                              presets: candidates.resolvedForChannel(
                                WaveformChannel.vibration,
                              ),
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
                        strengthSemanticLabel: '震动强度',
                        strengthSemanticsIdentifier:
                            'controller.motor-card.one-vibration.strength',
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
    required List<ResolvedFavoriteSlotPreset> presets,
  }) {
    final selectedPreset =
        presets
            .where(
              (preset) =>
                  preset.slot.page == pageIndex &&
                  preset.slot.index == itemIndex,
            )
            .firstOrNull;
    AppLogger().debug(
      'ControllerScreen: select waveform '
      'channel=${channel.name} pageIndex=$pageIndex itemIndex=$itemIndex',
    );
    if (selectedPreset == null) {
      return;
    }

    final notifier = ref.read(controllerStateNotifierProvider.notifier);
    if (channel == WaveformChannel.swing) {
      notifier.selectSwingWaveform(selectedPreset.waveform);
      return;
    }
    notifier.selectVibrationWaveform(selectedPreset.waveform);
  }

  // ignore: unused_element
  List<List<ControllerWaveformItemData>> _buildWaveformPages(
    List<ResolvedFavoriteSlotPreset> presets,
  ) {
    return List.generate(3, (pageIndex) {
      final slotByIndex = {
        for (final preset in presets)
          if (preset.slot.page == pageIndex) preset.slot.index: preset,
      };

      return List.generate(4, (itemIndex) {
        final preset = slotByIndex[itemIndex];
        if (preset == null) {
          return const ControllerWaveformItemData(name: '', isEmpty: true);
        }
        return ControllerWaveformItemData(
          name: preset.waveform.name.trim(),
          isEmpty: false,
        );
      });
    });
  }

  // ignore: unused_element
  _WaveformSelection _resolveSelection({
    required Waveform? selectedWaveform,
    required List<ResolvedFavoriteSlotPreset> presets,
  }) {
    if (selectedWaveform == null) {
      return const _WaveformSelection(pageIndex: 0, itemIndex: 0);
    }

    for (final preset in presets) {
      if (preset.waveform.id == selectedWaveform.id) {
        return _WaveformSelection(
          pageIndex: preset.slot.page,
          itemIndex: preset.slot.index,
        );
      }
    }

    return const _WaveformSelection(pageIndex: 0, itemIndex: 0);
  }

  // ignore: unused_element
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
                    final candidate = connectionFlow.devices[index];
                    final device = candidate.device;
                    return ControllerDeviceConnectItem(
                      device: device,
                      isConnecting:
                          connectionFlow.connectingDeviceId == device.id,
                      onConnect:
                          () => ref
                              .read(controllerConnectionFlowProvider.notifier)
                              .connectCandidate(candidate),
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
