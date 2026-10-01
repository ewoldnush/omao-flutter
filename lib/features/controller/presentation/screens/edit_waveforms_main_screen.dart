import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:omao_app/core/router/route_names.dart';
import '../../../../core/error/omao_exception.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_scope.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../application/providers/controller_providers.dart';
import '../../application/services/waveform_config_editing_session.dart';
import '../../application/services/waveform_config_sync_coordinator.dart';
import '../../domain/models/favorite_slot.dart';
import '../../domain/models/waveform.dart';
import '../../domain/services/waveform_policy.dart';
import '../../../../shared/widgets/omao_toast.dart';
import '../widgets/edit_waveforms_channel_tabs.dart';
import '../widgets/edit_waveforms_common_waveforms_section.dart';
import '../widgets/edit_waveforms_preset_panel.dart';
import '../widgets/new_waveform_dialog.dart';
import '../widgets/waveform_editor_page_background.dart';
// import 'new_waveform_screen.dart';

/// 配置常用波形页面，点击摇摆设置进入
class EditWaveformsMainScreen extends ConsumerStatefulWidget {
  const EditWaveformsMainScreen({
    this.initialChannel = WaveformChannel.swing,
    super.key,
  });

  final WaveformChannel initialChannel;

  @override
  ConsumerState<EditWaveformsMainScreen> createState() =>
      _EditWaveformsMainScreenState();
}

class _EditWaveformsMainScreenState
    extends ConsumerState<EditWaveformsMainScreen> {
  static const _maxCustomWaveformsPerChannel = 18;
  late int _selectedChannelIndex =
      widget.initialChannel == WaveformChannel.swing ? 0 : 1;
  final List<int> _selectedCommonPageIndices = [0, 0];
  bool _isSaving = false;
  late final WaveformConfigEditingSession _editingSession;
  late final int _editingToken;
  final Map<WaveformChannel, List<FavoriteSlot>> _draftFavoriteSlotsByChannel =
      {};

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
    final favoriteSlotsAsync = ref.watch(favoriteSlotsProvider);
    final waveformsAsync = ref.watch(waveformsProvider);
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
                    _seedDraftFavoriteSlotsIfNeeded(favoriteSlots);

                    final currentChannel =
                        _selectedChannelIndex == 0
                            ? WaveformChannel.swing
                            : WaveformChannel.vibration;
                    final currentCommonPageIndex =
                        _selectedCommonPageIndices[_selectedChannelIndex];
                    final currentChannelSlots = _draftFavoriteSlotsForChannel(
                      currentChannel,
                    );
                    final allDraftFavoriteSlots = _allDraftFavoriteSlots();
                    final configuredWaveformIds =
                        currentChannelSlots
                            .map((slot) => slot.waveformId)
                            .toSet();
                    final officialPresets = _buildOfficialPresets(
                      currentChannel,
                      waveforms,
                    );
                    final customPresets = _buildCustomPresets(
                      currentChannel,
                      waveforms,
                    );
                    final pages = _buildCurrentCommonWaveformPages(
                      allDraftFavoriteSlots,
                      waveforms,
                    );

                    return SafeArea(
                      bottom: false,
                      child: Column(
                        children: [
                          const Padding(
                            padding: EdgeInsets.fromLTRB(20, 10, 20, 0),
                            child: SizedBox(
                              height: 44,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  Text(
                                    '配置常用波形',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 18,
                                      fontWeight: FontWeight.w400,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 75),
                            child: EditWaveformsChannelTabs(
                              selectedIndex: _selectedChannelIndex,
                              onChanged: (index) {
                                setState(() {
                                  _selectedChannelIndex = index;
                                });
                              },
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
                                      canAddToCurrentPage: _canAddToCurrentPage(
                                        currentChannel,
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

  void _seedDraftFavoriteSlotsIfNeeded(List<FavoriteSlot> favoriteSlots) {
    if (_draftFavoriteSlotsByChannel.isNotEmpty) {
      return;
    }

    for (final channel in WaveformChannel.values) {
      _draftFavoriteSlotsByChannel[channel] = _sortedFavoriteSlots(
        favoriteSlots.where((slot) => slot.channel == channel),
      );
    }
  }

  List<FavoriteSlot> _draftFavoriteSlotsForChannel(WaveformChannel channel) {
    return List<FavoriteSlot>.from(
      _draftFavoriteSlotsByChannel[channel] ?? const <FavoriteSlot>[],
    );
  }

  List<FavoriteSlot> _allDraftFavoriteSlots() {
    return WaveformChannel.values
        .expand(_draftFavoriteSlotsForChannel)
        .toList();
  }

  List<FavoriteSlot> _sortedFavoriteSlots(Iterable<FavoriteSlot> slots) {
    final sorted = slots.toList();
    sorted.sort((a, b) {
      final channelComparison = a.channel.index.compareTo(b.channel.index);
      if (channelComparison != 0) {
        return channelComparison;
      }

      final pageComparison = a.page.compareTo(b.page);
      if (pageComparison != 0) {
        return pageComparison;
      }

      return a.index.compareTo(b.index);
    });
    return sorted;
  }

  void _setDraftFavoriteSlotsForChannel(
    WaveformChannel channel,
    Iterable<FavoriteSlot> slots,
  ) {
    _draftFavoriteSlotsByChannel[channel] = _sortedFavoriteSlots(slots);
  }

  List<List<Waveform>> _buildCurrentCommonWaveformPages(
    List<FavoriteSlot> slots,
    List<Waveform> waveforms,
  ) {
    return _selectedChannelIndex == 0
        ? _buildWaveformPages(WaveformChannel.swing, slots, waveforms)
        : _buildWaveformPages(WaveformChannel.vibration, slots, waveforms);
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

    setState(() {
      _isSaving = true;
    });

    try {
      final repo = ref.read(controllerRepositoryProvider);
      final editLease = ref.read(sessionLifecycleProvider).activeLease;
      final slotsByChannel = {
        for (final channel in WaveformChannel.values)
          channel: _draftFavoriteSlotsForChannel(channel),
      };
      await repo.replaceFavoriteSlotsForChannels(slotsByChannel);
      final coordinator = ref.read(waveformConfigSyncCoordinatorProvider);
      coordinator.notifyLocalConfigDataChanged(editLease: editLease);
      for (final channel in WaveformChannel.values) {
        await repo.enqueueLatestLocalUpload(channel);
      }

      if (!mounted) {
        return;
      }

      // Local persistence is the save boundary. Do not keep the editor open
      // for network requests: each channel uploads the newest revision in the
      // background and retains its outbox entry if that request fails.
      for (final channel in WaveformChannel.values) {
        _editingSession.markLocalSave(_editingToken, channel);
        await coordinator.discardRemotePendingAfterLocalEdit(
          channel,
          editLease: editLease,
        );
      }
      if (!mounted) return;
      for (final channel in WaveformChannel.values) {
        unawaited(_flushLocalUploadInBackground(coordinator, channel));
      }
      OmaoToast.show(context, '已保存到本地，正在同步', isSuccess: true);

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
    final channelSlots = _draftFavoriteSlotsForChannel(channel);
    if (channelSlots.any((slot) => slot.waveformId == waveform.id)) {
      OmaoToast.show(context, '该波形已添加到常用位置', isSuccess: false);
      return;
    }
    final currentPageIndex = _selectedCommonPageIndices[_selectedChannelIndex];
    final totalCount = channelSlots.length;
    if (totalCount >= 12) {
      OmaoToast.show(context, '本页位置已满', isSuccess: false);
      return;
    }
    final currentPageSlots =
        channelSlots.where((slot) => slot.page == currentPageIndex).toList();
    if (currentPageSlots.length >= 4) {
      OmaoToast.show(context, '本页位置已满', isSuccess: false);
      return;
    }

    final updatedSlots = [
      ...channelSlots,
      FavoriteSlot(
        channel: channel,
        page: currentPageIndex,
        index: currentPageSlots.length,
        waveformId: waveform.id,
      ),
    ];
    setState(() {
      _setDraftFavoriteSlotsForChannel(channel, updatedSlots);
    });
  }

  bool _canAddToCurrentPage(WaveformChannel channel) {
    final slots = _draftFavoriteSlotsForChannel(channel);
    final currentPageIndex = _selectedCommonPageIndices[_selectedChannelIndex];
    return slots.length < 12 &&
        slots.where((slot) => slot.page == currentPageIndex).length < 4;
  }

  void _removeCurrentPageSlot({
    required WaveformChannel channel,
    required int pageIndex,
    required int itemIndex,
    required Waveform waveform,
  }) {
    if (_isWaveformPlaying(waveform)) {
      OmaoToast.show(context, '当前波形正在播放，请先停止后再操作', isSuccess: false);
      return;
    }
    final channelSlots = _draftFavoriteSlotsForChannel(channel);
    if (channelSlots.length <= 1) {
      OmaoToast.show(context, '至少添加1个波形预设', isSuccess: false);
      return;
    }

    final pageSlots =
        channelSlots.where((slot) => slot.page == pageIndex).toList()
          ..sort((a, b) => a.index.compareTo(b.index));

    final remainingPageSlots = <FavoriteSlot>[];
    for (var i = 0; i < pageSlots.length; i++) {
      if (i == itemIndex) {
        continue;
      }
      remainingPageSlots.add(
        FavoriteSlot(
          channel: channel,
          page: pageIndex,
          index: remainingPageSlots.length,
          waveformId: pageSlots[i].waveformId,
        ),
      );
    }

    final otherSlots = channelSlots.where((slot) => slot.page != pageIndex);
    setState(() {
      _setDraftFavoriteSlotsForChannel(channel, [
        ...otherSlots,
        ...remainingPageSlots,
      ]);
    });
  }

  Future<void> _openCustomWaveformEditor(Waveform waveform) async {
    if (_isWaveformPlaying(waveform)) {
      OmaoToast.show(context, '当前波形正在播放，请先停止后再操作', isSuccess: false);
      return;
    }
    await _openNewWaveformScreen(
      initialName: waveform.name,
      channel: waveform.channel,
      existingWaveform: waveform,
    );
  }

  bool _isWaveformPlaying(Waveform waveform) {
    final state = ref.read(controllerStateNotifierProvider);
    return (state.selectedSwingWaveform?.id == waveform.id &&
            state.swingIntensity > 0) ||
        (state.selectedVibrationWaveform?.id == waveform.id &&
            state.vibrationIntensity > 0);
  }

  Future<void> _showNewWaveformDialog() async {
    final channel =
        _selectedChannelIndex == 0
            ? WaveformChannel.swing
            : WaveformChannel.vibration;
    final waveforms =
        ref.read(waveformsProvider).valueOrNull ?? const <Waveform>[];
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
