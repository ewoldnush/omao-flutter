import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:omao_app/core/router/route_names.dart';
import '../../../../core/devices/models/configuration_scope.dart';
import '../../../../core/error/omao_exception.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_scope.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../application/providers/controller_providers.dart';
import '../../application/services/waveform_config_editing_session.dart';
import '../../application/services/waveform_config_sync_coordinator.dart';
import '../../application/services/waveform_mutation_coordinator.dart';
import '../../application/services/waveform_playback_registry.dart';
import '../../domain/models/favorite_slot.dart';
import '../../domain/models/favorite_slot_configuration_commit.dart';
import '../../domain/models/waveform.dart';
import '../../domain/services/favorite_slot_normalizer.dart';
import '../../domain/services/waveform_policy.dart';
import '../../../../shared/widgets/omao_app_bar.dart';
import '../../../../shared/widgets/omao_toast.dart';
import '../widgets/edit_waveforms_channel_tabs.dart';
import '../widgets/edit_waveforms_common_waveforms_section.dart';
import '../widgets/edit_waveforms_preset_panel.dart';
import '../widgets/new_waveform_dialog.dart';
import '../widgets/waveform_editor_page_background.dart';
import '../controllers/favorite_slot_configuration_editor.dart';
import '../models/controller_editor_route_context.dart';
// import 'new_waveform_screen.dart';

/// 配置常用波形页面，点击摇摆设置进入
class EditWaveformsMainScreen extends ConsumerStatefulWidget {
  const EditWaveformsMainScreen({
    this.initialChannel = WaveformChannel.swing,
    this.routeContext,
    super.key,
  });

  final WaveformChannel initialChannel;
  final ControllerEditorRouteContext? routeContext;

  @override
  ConsumerState<EditWaveformsMainScreen> createState() =>
      _EditWaveformsMainScreenState();
}

class _EditWaveformsMainScreenState
    extends ConsumerState<EditWaveformsMainScreen> {
  static const _maxCustomWaveformsPerChannel = 18;
  late int _selectedChannelIndex =
      _supportedChannels
          .indexOf(widget.initialChannel)
          .clamp(0, _supportedChannels.length - 1)
          .toInt();
  late final List<int> _selectedCommonPageIndices = List.filled(
    _supportedChannels.length,
    0,
  );
  bool _isSaving = false;
  late final WaveformConfigEditingSession _editingSession;
  late final int _editingToken;
  var _editorInitializationQueued = false;
  List<Waveform>? _lastEditorWaveforms;
  List<FavoriteSlot>? _lastEditorFavoriteSlots;

  ConfigurationScope get _scope =>
      widget.routeContext?.scope ?? ConfigurationScope.omaoOne;

  List<WaveformChannel> get _supportedChannels =>
      _scope == ConfigurationScope.omaoMio
          ? const [WaveformChannel.vibration]
          : WaveformChannel.values;

  WaveformChannel get _currentChannel =>
      _supportedChannels[_selectedChannelIndex];

  @override
  void initState() {
    super.initState();
    _editingSession = ref.read(waveformConfigEditingSessionProvider);
    _editingToken = _editingSession.begin();
  }

  @override
  void dispose() {
    _editingSession.end(_editingToken);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final favoriteSlotsAsync =
        _scope == ConfigurationScope.omaoOne
            ? ref.watch(favoriteSlotsProvider)
            : ref.watch(favoriteSlotsForScopeProvider(_scope));
    final waveformsAsync =
        _scope == ConfigurationScope.omaoOne
            ? ref.watch(waveformsProvider)
            : ref.watch(waveformsForScopeProvider(_scope));
    final editorState = ref.watch(favoriteSlotConfigurationEditorProvider);
    final appearanceMode = ref.watch(appAppearanceProvider);
    final controllerTokens = AppearanceTokenCatalog.controller(appearanceMode);

    return AppearanceScope.controller(
      mode: appearanceMode,
      tokens: controllerTokens,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        resizeToAvoidBottomInset: false,
        body: WaveformEditorPageBackground(
          child: favoriteSlotsAsync.when(
            loading: () => const SafeArea(child: Center()),
            error:
                (error, _) => SafeArea(
                  child: Center(
                    child: Text(
                      '常用波形加载失败',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.9),
                      ),
                    ),
                  ),
                ),
            data:
                (favoriteSlots) => waveformsAsync.when(
                  loading: () => const SafeArea(child: Center()),
                  error:
                      (error, _) => SafeArea(
                        child: Center(
                          child: Text(
                            '波形数据加载失败',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.9),
                            ),
                          ),
                        ),
                      ),
                  data: (waveforms) {
                    if (editorState.status ==
                        FavoriteSlotEditorLoadStatus.uninitialized) {
                      _initializeEditorAfterBuild(
                        waveforms: waveforms,
                        favoriteSlots: favoriteSlots,
                      );
                      return const SafeArea(child: Center());
                    }

                    _refreshEditorAfterBuildIfNeeded(
                      waveforms: waveforms,
                      favoriteSlots: favoriteSlots,
                      editorState: editorState,
                    );

                    final eligibleWaveforms =
                        editorState.waveformsById.values.toList();

                    final currentChannel = _currentChannel;
                    final currentCommonPageIndex =
                        _selectedCommonPageIndices[_selectedChannelIndex];
                    final currentChannelSlots =
                        editorState.planFor(currentChannel)?.slots ??
                        const <FavoriteSlot>[];
                    final allDraftFavoriteSlots =
                        editorState.plansByChannel.values
                            .expand((plan) => plan.slots)
                            .toList();
                    final configuredWaveformIds =
                        currentChannelSlots
                            .map((slot) => slot.waveformId)
                            .toSet();
                    final officialPresets = _buildOfficialPresets(
                      currentChannel,
                      editorState.eligibleWaveformsByChannel[currentChannel] ??
                          const <Waveform>[],
                    );
                    final customPresets = _buildCustomPresets(
                      currentChannel,
                      editorState.eligibleWaveformsByChannel[currentChannel] ??
                          const <Waveform>[],
                    );
                    final pages = _buildCurrentCommonWaveformPages(
                      allDraftFavoriteSlots,
                      eligibleWaveforms,
                    );

                    return SafeArea(
                      bottom: false,
                      child: Column(
                        children: [
                          const OmaoAppBar(
                            primary: false,
                            showBackButton: false,
                            title: '配置常用波形',
                            foregroundColor: Colors.white,
                          ),
                          const SizedBox(height: 16),
                          if (_supportedChannels.length > 1)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 75,
                              ),
                              child: EditWaveformsChannelTabs(
                                selectedIndex: _selectedChannelIndex,
                                onChanged: (index) {
                                  setState(() {
                                    _selectedChannelIndex = index;
                                  });
                                },
                              ),
                            )
                          else
                            Semantics(
                              identifier: 'controller.waveform.editor.channel',
                              child: const Text(
                                '吮吸',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          const SizedBox(height: 24),
                          EditWaveformsCommonWaveformsSection(
                            pages: pages,
                            initialPageIndex: currentCommonPageIndex,
                            onPageChanged: (index) {
                              setState(() {
                                _selectedCommonPageIndices[_selectedChannelIndex] =
                                    index;
                              });
                            },
                            onRemoveTap:
                                (pageIndex, itemIndex, waveform) =>
                                    _removeCurrentPageSlot(
                                      channel: currentChannel,
                                      pageIndex: pageIndex,
                                      itemIndex: itemIndex,
                                      waveform: waveform,
                                    ),
                          ),
                          const SizedBox(height: 14),
                          Expanded(
                            child: ClipRRect(
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(24),
                              ),
                              child: ColoredBox(
                                color:
                                    controllerTokens
                                        .waveformEditPanelBackground,
                                child: Semantics(
                                  identifier:
                                      'controller.waveform.editor.candidates.scroll',
                                  container: true,
                                  child: SingleChildScrollView(
                                    physics: const BouncingScrollPhysics(),
                                    child: EditWaveformsPresetPanel(
                                      officialPresets: officialPresets,
                                      customPresets: customPresets,
                                      configuredWaveformIds:
                                          configuredWaveformIds,
                                      canAddToCurrentPage: ref
                                          .read(
                                            favoriteSlotConfigurationEditorProvider
                                                .notifier,
                                          )
                                          .canAddToPage(
                                            channel: currentChannel,
                                            page: currentCommonPageIndex,
                                          ),
                                      onOfficialPresetTap:
                                          (waveform) =>
                                              _addWaveformToCurrentPage(
                                                channel: currentChannel,
                                                waveform: waveform,
                                              ),
                                      onCustomPresetAddTap:
                                          (waveform) =>
                                              _addWaveformToCurrentPage(
                                                channel: currentChannel,
                                                waveform: waveform,
                                              ),
                                      onCustomPresetTap:
                                          (waveform) =>
                                              _openCustomWaveformEditor(
                                                waveform,
                                              ),
                                      onCreateTap: _showNewWaveformDialog,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
                            decoration: BoxDecoration(
                              color:
                                  controllerTokens.waveformEditPanelBackground,
                              border: Border(
                                top: BorderSide(
                                  color:
                                      controllerTokens
                                          .waveformEditSectionBorderColor,
                                ),
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: _ActionButton(
                                    label: '取消',
                                    semanticsIdentifier:
                                        'controller.waveform.edit.cancel',
                                    backgroundColor:
                                        controllerTokens
                                            .waveformEditCancelButtonBackground,
                                    textColor: const Color(0xFF777777),
                                    onTap:
                                        () => Navigator.of(context).maybePop(),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: _ActionButton(
                                    label: '保存',
                                    semanticsIdentifier:
                                        'controller.waveform.edit.save',
                                    backgroundGradient: const LinearGradient(
                                      begin: Alignment.centerLeft,
                                      end: Alignment.centerRight,
                                      colors: [
                                        Color(0xFFA89AE9),
                                        Color(0xFF543A99),
                                      ],
                                      stops: [0.0608, 0.8518],
                                      transform: GradientRotation(4.314),
                                    ),
                                    textColor: Colors.white,
                                    onTap: _saveAllChannelConfigs,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
          ),
        ),
      ),
    );
  }

  void _initializeEditorAfterBuild({
    required List<Waveform> waveforms,
    required List<FavoriteSlot> favoriteSlots,
  }) {
    if (_editorInitializationQueued) return;
    _editorInitializationQueued = true;
    final seed = FavoriteSlotConfigurationEditorSeed(
      waveforms: waveforms,
      favoriteSlots: favoriteSlots,
      channels: _supportedChannels,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _editorInitializationQueued = false;
      if (!mounted ||
          ref.read(favoriteSlotConfigurationEditorProvider).status !=
              FavoriteSlotEditorLoadStatus.uninitialized) {
        return;
      }
      ref
          .read(favoriteSlotConfigurationEditorProvider.notifier)
          .initialize(seed);
      _lastEditorWaveforms = List.of(waveforms);
      _lastEditorFavoriteSlots = List.of(favoriteSlots);
    });
  }

  void _refreshEditorAfterBuildIfNeeded({
    required List<Waveform> waveforms,
    required List<FavoriteSlot> favoriteSlots,
    required FavoriteSlotConfigurationEditorState editorState,
  }) {
    if (_sameList(_lastEditorWaveforms, waveforms) &&
        _sameList(_lastEditorFavoriteSlots, favoriteSlots)) {
      return;
    }

    final hasDirtyDraft = _hasDirtyLocalDraft(editorState);
    final seed = FavoriteSlotConfigurationEditorSeed(
      waveforms: waveforms,
      favoriteSlots: favoriteSlots,
    );
    _lastEditorWaveforms = List.of(waveforms);
    _lastEditorFavoriteSlots = List.of(favoriteSlots);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final editor = ref.read(favoriteSlotConfigurationEditorProvider.notifier);
      if (hasDirtyDraft) {
        editor.refreshCandidates(waveforms);
      } else {
        editor.initialize(seed);
      }
    });
  }

  bool _hasDirtyLocalDraft(FavoriteSlotConfigurationEditorState editorState) {
    return editorState.isDirty;
  }

  bool _sameList<T>(List<T>? left, List<T> right) {
    if (left == null || left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }

  List<List<Waveform>> _buildCurrentCommonWaveformPages(
    List<FavoriteSlot> slots,
    List<Waveform> waveforms,
  ) {
    return _buildWaveformPages(_currentChannel, slots, waveforms);
  }

  List<List<Waveform>> _buildWaveformPages(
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
          return Waveform(
            id: pageIndex * 100 + itemIndex,
            name: '',
            channel: channel,
          );
        }

        return _findWaveform(slot.waveformId, waveforms) ??
            Waveform(id: slot.waveformId, name: '', channel: channel);
      });
    });
  }

  List<Waveform> _buildOfficialPresets(
    WaveformChannel channel,
    List<Waveform> waveforms,
  ) {
    return waveforms
        .where(
          (waveform) =>
              waveform.channel == channel &&
              WaveformPolicy.isOfficial(waveform) &&
              waveform.name.trim().isNotEmpty,
        )
        .toList();
  }

  List<Waveform> _buildCustomPresets(
    WaveformChannel channel,
    List<Waveform> waveforms,
  ) {
    return waveforms
        .where(
          (waveform) =>
              waveform.channel == channel &&
              WaveformPolicy.canEdit(waveform) &&
              waveform.name.trim().isNotEmpty,
        )
        .toList();
  }

  Waveform? _findWaveform(int waveformId, List<Waveform> waveforms) {
    for (final waveform in waveforms) {
      if (waveform.id == waveformId) {
        return waveform;
      }
    }
    return null;
  }

  Future<void> _saveAllChannelConfigs() async {
    if (_isSaving) {
      return;
    }

    final draft = ref.read(favoriteSlotConfigurationEditorProvider);
    final editor = ref.read(favoriteSlotConfigurationEditorProvider.notifier);
    late FavoriteSlotConfigurationCommitRequest request;
    try {
      request = editor.buildCommitRequest();
    } on StateError {
      if (!mounted) return;
      final hasUnresolvedChannel = draft.plansByChannel.values.any(
        (plan) => plan.outcome == FavoriteSlotPlanOutcome.minimumSlotUnresolved,
      );
      OmaoToast.show(
        context,
        hasUnresolvedChannel ? '请至少添加一个可用波形后再保存' : '当前常用波形配置不可保存，请检查后重试',
        isSuccess: false,
      );
      return;
    }

    setState(() {
      _isSaving = true;
    });

    try {
      final mutation = await (_scope == ConfigurationScope.omaoOne
              ? ref.read(waveformMutationCoordinatorProvider)
              : ref.read(waveformMutationCoordinatorForScopeProvider(_scope)))
          .commitFavoriteSlotConfiguration(request);

      if (mutation case WaveformMutationFailed(:final error)) {
        throw error;
      }
      if (mutation case WaveformMutationBlocked()) {
        if (mounted) {
          OmaoToast.show(
            context,
            '当前播放的波形不能从常用配置中移除，请先停止后再操作',
            isSuccess: false,
          );
        }
        return;
      }
      if (mutation case WaveformMutationCommittedButUnpublished()) {
        if (mounted) {
          OmaoToast.show(context, '已保存到本地，请重新加载配置', isSuccess: false);
        }
        return;
      }
      final result = (mutation as WaveformMutationSucceeded).commitResult;
      final coordinator =
          _scope == ConfigurationScope.omaoOne
              ? ref.read(waveformConfigSyncCoordinatorProvider)
              : ref.read(waveformConfigSyncCoordinatorForScopeProvider(_scope));

      if (!mounted) {
        return;
      }

      // Local persistence is the save boundary. Do not keep the editor open
      // for network requests: each channel uploads the newest revision in the
      // background and retains its outbox entry if that request fails.
      for (final channel in result.changedChannels) {
        _editingSession.markLocalSave(_editingToken, channel);
      }
      if (!mounted) return;
      for (final channel in result.changedChannels) {
        unawaited(_flushLocalUploadInBackground(coordinator, channel));
      }
      OmaoToast.show(
        context,
        result.changedChannels.isEmpty ? '没有需要保存的修改' : '已保存到本地，正在同步',
        isSuccess: true,
      );

      Navigator.of(context).maybePop();
    } catch (error) {
      if (!mounted) {
        return;
      }
      OmaoToast.show(context, error.errorDisplayMessage, isSuccess: false);
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  Future<void> _flushLocalUploadInBackground(
    WaveformConfigSyncCoordinator coordinator,
    WaveformChannel channel,
  ) async {
    try {
      await coordinator.flushPendingLocalUpload(channel);
    } catch (error, stackTrace) {
      AppLogger().warning(
        '[WaveformConfigSync] editor upload queued for retry: $error',
      );
      AppLogger().debug('$stackTrace');
    }
  }

  void _addWaveformToCurrentPage({
    required WaveformChannel channel,
    required Waveform waveform,
  }) async {
    final currentPageIndex = _selectedCommonPageIndices[_selectedChannelIndex];
    final editor = ref.read(favoriteSlotConfigurationEditorProvider.notifier);
    editor.add(
      channel: channel,
      waveformId: waveform.id,
      page: currentPageIndex,
    );
    _showEditorRejectionIfAny();
  }

  void _removeCurrentPageSlot({
    required WaveformChannel channel,
    required int pageIndex,
    required int itemIndex,
    required Waveform waveform,
  }) {
    if (_isWaveformActuallyOutputting(waveform)) {
      OmaoToast.show(context, '当前播放的波形不能从常用配置中移除，请先停止后再操作', isSuccess: false);
      return;
    }
    ref
        .read(favoriteSlotConfigurationEditorProvider.notifier)
        .remove(channel: channel, page: pageIndex, index: itemIndex);
    _showEditorRejectionIfAny();
  }

  void _showEditorRejectionIfAny() {
    final rejection =
        ref.read(favoriteSlotConfigurationEditorProvider).lastRejection;
    if (rejection == null) return;

    final message = switch (rejection.slotPlan?.outcome) {
      FavoriteSlotPlanOutcome.lastSlotRemovalRejected => '至少添加1个波形预设',
      FavoriteSlotPlanOutcome.editRejected => switch (rejection
          .slotPlan
          ?.editRejection) {
        FavoriteSlotEditRejection.pageFull => '本页位置已满',
        FavoriteSlotEditRejection.waveformAlreadyConfigured => '该波形已添加到常用位置',
        FavoriteSlotEditRejection.waveformUnavailable => '波形内容异常，不能加入常用配置',
        _ => '无法调整常用配置',
      },
      _ when rejection.contentValidation != null => '波形内容异常，不能加入常用配置',
      _ => '无法调整常用配置',
    };
    OmaoToast.show(context, message, isSuccess: false);
  }

  Future<void> _openCustomWaveformEditor(Waveform waveform) async {
    if (_isWaveformActuallyOutputting(waveform)) {
      OmaoToast.show(context, '当前波形正在播放，请先停止后再操作', isSuccess: false);
      return;
    }
    await _openNewWaveformScreen(
      initialName: waveform.name,
      channel: waveform.channel,
      existingWaveform: waveform,
    );
  }

  bool _isWaveformActuallyOutputting(Waveform waveform) {
    return ref
        .read(waveformPlaybackRegistryProvider)
        .isActuallyOutputting(
          WaveformPlaybackIdentity(
            waveformId: waveform.id,
            waveformKey: waveform.waveformKey,
          ),
        );
  }

  Future<void> _showNewWaveformDialog() async {
    final channel = _currentChannel;
    final waveforms =
        (_scope == ConfigurationScope.omaoOne
            ? ref.read(waveformsProvider).valueOrNull
            : ref.read(waveformsForScopeProvider(_scope)).valueOrNull) ??
        const <Waveform>[];
    final customWaveformCount =
        waveforms
            .where(
              (waveform) =>
                  waveform.channel == channel &&
                  WaveformPolicy.canEdit(waveform) &&
                  waveform.name.trim().isNotEmpty,
            )
            .length;
    if (customWaveformCount >= _maxCustomWaveformsPerChannel) {
      OmaoToast.show(context, '最多保存18个自定义波形', isSuccess: false);
      return;
    }

    final waveformName = await NewWaveformDialog.show(context);
    if (!mounted || waveformName == null) {
      return;
    }

    await _openNewWaveformScreen(initialName: waveformName, channel: channel);
  }

  Future<void> _openNewWaveformScreen({
    required String initialName,
    required WaveformChannel channel,
    Waveform? existingWaveform,
  }) async {
    await context.pushNamed(
      RouteNames.newWaveform,
      extra: {
        'initialName': initialName,
        'channel': channel.name,
        if (widget.routeContext != null)
          'deviceContext': widget.routeContext!.forChannel(channel),
        if (existingWaveform != null) 'existingWaveform': existingWaveform,
      },
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.label,
    this.backgroundColor,
    this.backgroundGradient,
    required this.textColor,
    required this.onTap,
    this.semanticsIdentifier,
  });

  final String label;
  final Color? backgroundColor;
  final Gradient? backgroundGradient;
  final Color textColor;
  final VoidCallback onTap;
  final String? semanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      identifier: semanticsIdentifier,
      child: ExcludeSemantics(
        child: Material(
          borderRadius: BorderRadius.circular(999),
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(999),
            child: Container(
              height: 48,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: backgroundColor,
                gradient: backgroundGradient,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                label,
                style: TextStyle(color: textColor, fontSize: 15),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
