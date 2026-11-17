import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/features/controller/controller_assets.dart';
import 'package:omao_app/shared/widgets/omao_toast.dart';

import '../../../../core/devices/models/configuration_scope.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../application/providers/controller_providers.dart';
import '../../application/services/waveform_config_editing_session.dart';
import '../../application/services/waveform_config_sync_coordinator.dart';
import '../../application/services/waveform_mutation_coordinator.dart';
import '../../application/services/waveform_playback_registry.dart';
import '../../../../core/logging/app_logger.dart';
import '../../domain/models/favorite_slot_configuration_commit.dart';
import '../../domain/models/waveform.dart';
import '../controllers/custom_waveform_editor.dart';
import '../models/controller_editor_route_context.dart';
import '../../../../shared/widgets/omao_app_bar.dart';
import '../widgets/new_waveform_editor_card.dart';
import '../widgets/waveform_editor_page_background.dart';

class NewWaveformScreen extends ConsumerStatefulWidget {
  const NewWaveformScreen({
    required this.initialName,
    required this.channel,
    this.existingWaveform,
    this.routeContext,
    super.key,
  });

  final String initialName;
  final WaveformChannel channel;
  final Waveform? existingWaveform;
  final ControllerEditorRouteContext? routeContext;

  @override
  ConsumerState<NewWaveformScreen> createState() => _NewWaveformScreenState();
}

class _NewWaveformScreenState extends ConsumerState<NewWaveformScreen> {
  static const _pageCount = 4;

  late final WaveformConfigEditingSession _editingSession;
  late final int _editingToken;
  bool _editorInitialized = false;

  ConfigurationScope get _scope =>
      widget.routeContext?.scope ?? ConfigurationScope.omaoOne;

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
    final allWaveforms =
        (_scope == ConfigurationScope.omaoOne
            ? ref.watch(waveformsProvider).valueOrNull
            : ref.watch(waveformsForScopeProvider(_scope)).valueOrNull) ??
        const <Waveform>[];
    final channelWaveforms = allWaveforms
        .where((waveform) => waveform.channel == widget.channel)
        .toList(growable: false);
    final editor = ref.read(customWaveformEditorProvider.notifier);
    final editorState = ref.watch(customWaveformEditorProvider);
    final isPersisting = editorState.isSaving || editorState.isDeleting;
    if (!_editorInitialized) {
      _editorInitialized = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final seed = CustomWaveformEditorSeed(
          initialName: widget.initialName,
          channel: widget.channel,
          channelWaveforms: channelWaveforms,
          existingWaveform: widget.existingWaveform,
        );
        if (widget.existingWaveform == null) {
          editor.initializeNew(seed);
        } else {
          editor.initializeExisting(seed);
        }
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          editor.refreshCollection(channelWaveforms);
        }
      });
    }
    final duplicateName =
        editorState.hasHistoricalDuplicateDisplayName ||
        (editorState.collectionValidation?.issues.any(
              (issue) => issue.kind.name == 'duplicateDisplayName',
            ) ??
            false);

    return Scaffold(
      backgroundColor: Colors.transparent,
      resizeToAvoidBottomInset: false,
      body: WaveformEditorPageBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _buildTopBar(),
              const SizedBox(height: 10),
              _buildNameField(editorState),
              if (duplicateName) ...[
                const SizedBox(height: 8),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '名称已存在',
                      style: TextStyle(
                        color: Color(0xFFD94B4B),
                        fontSize: 12,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                child: NewWaveformEditorCard(
                  pageIndex: editorState.currentPage,
                  isEnabled: editorState.isCurrentPageEnabled,
                  values: editorState.pageValues[editorState.currentPage],
                  onToggleEnabled: _toggleCurrentPageEnabled,
                  onReset: _resetCurrentPage,
                  onPreviousPage: _goPreviousPage,
                  onNextPage: _goNextPage,
                  onValueChanged:
                      (index, value) => _updateCurrentPageValue(
                        page: editorState.currentPage,
                        index: index,
                        value: value,
                      ),
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
                decoration: BoxDecoration(
                  color: const Color(0xFFF7F6FB),
                  border: Border(
                    top: BorderSide(
                      color: const Color(0xFFDFDFDF).withValues(alpha: 0.5),
                    ),
                  ),
                ),

                child: Row(
                  children: [
                    Expanded(
                      child: _ActionButton(
                        label: '删除波形',
                        semanticsIdentifier:
                            'controller.waveform.editor.delete',
                        backgroundColor: const Color(0xFFD9D9DA),
                        textColor: const Color(0xFF777777),
                        onTap: isPersisting ? null : _delete,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _ActionButton(
                        label: '保存波形',
                        semanticsIdentifier: 'controller.waveform.editor.save',
                        backgroundGradient: const LinearGradient(
                          begin: Alignment.centerLeft,
                          end: Alignment.centerRight,
                          colors: [Color(0xFFA89AE9), Color(0xFF543A99)],
                          stops: [0.0608, 0.8518],
                          transform: GradientRotation(4.314),
                        ),
                        textColor: Colors.white,
                        onTap: isPersisting ? null : _save,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    final title = widget.existingWaveform != null ? '编辑波形' : '自定义波形';
    return OmaoAppBar(
      primary: false,
      title: title,
      backStyle: OmaoBackStyle.white,
      onBack: _handleBackPressed,
      foregroundColor: Colors.white,
      semanticLabel: '返回',
      semanticsIdentifier: 'controller.waveform.editor.back',
    );
  }

  Widget _buildNameField(CustomWaveformEditorState state) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        height: 48,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                identifier: 'controller.waveform.editor.name',
                child: TextField(
                  key: const Key('controller.waveform.editor.name-input'),
                  controller: TextEditingController.fromValue(
                    TextEditingValue(
                      text: state.name,
                      selection: TextSelection.collapsed(
                        offset: state.name.length,
                      ),
                    ),
                  ),
                  onChanged: _updateName,
                  maxLength: 10,
                  maxLengthEnforcement: MaxLengthEnforcement.enforced,
                  style: const TextStyle(
                    color: Color(0xFF1F1F24),
                    fontSize: 16,
                    fontWeight: FontWeight.w400,
                  ),
                  inputFormatters: [LengthLimitingTextInputFormatter(10)],
                  decoration: const InputDecoration(
                    hintText: '请输入名称',
                    border: InputBorder.none,
                    counterText: '',
                  ),
                ),
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${state.name.length}/10',
                  style: const TextStyle(
                    color: Color(0xFFC0C0C0),
                    fontSize: 13,
                  ),
                ),
                if (state.name.isNotEmpty) ...[
                  const SizedBox(width: 12),
                  Semantics(
                    button: true,
                    label: '清除名称',
                    identifier: 'controller.waveform.editor.clear-name',
                    onTap: () => _updateName(''),
                    child: ExcludeSemantics(
                      child: GestureDetector(
                        onTap: () => _updateName(''),
                        child: Container(
                          width: 20,
                          height: 20,
                          decoration: const BoxDecoration(
                            color: Color(0xFFB9B9BF),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.close,
                            size: 12,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _toggleCurrentPageEnabled() {
    if (!_canMutateExistingWaveformDraft()) return;
    final state = ref.read(customWaveformEditorProvider);
    ref
        .read(customWaveformEditorProvider.notifier)
        .togglePage(state.currentPage);
  }

  void _resetCurrentPage() {
    if (!_canMutateExistingWaveformDraft()) return;
    final state = ref.read(customWaveformEditorProvider);
    ref
        .read(customWaveformEditorProvider.notifier)
        .resetPage(state.currentPage);
  }

  void _goPreviousPage() {
    final state = ref.read(customWaveformEditorProvider);
    if (state.currentPage == 0) {
      return;
    }
    _switchToPage(state.currentPage - 1);
  }

  void _goNextPage() {
    final state = ref.read(customWaveformEditorProvider);
    if (state.currentPage >= _pageCount - 1 || !state.isCurrentPageEnabled) {
      return;
    }
    _switchToPage(state.currentPage + 1);
  }

  void _switchToPage(int targetPage) {
    ref.read(customWaveformEditorProvider.notifier).switchPage(targetPage);
  }

  void _updateName(String name) {
    if (!_canMutateExistingWaveformDraft()) return;
    ref.read(customWaveformEditorProvider.notifier).updateName(name);
  }

  void _updateCurrentPageValue({
    required int page,
    required int index,
    required int value,
  }) {
    if (!_canMutateExistingWaveformDraft()) return;
    ref
        .read(customWaveformEditorProvider.notifier)
        .updateValue(page: page, index: index, value: value);
  }

  bool _canMutateExistingWaveformDraft() {
    final existing = widget.existingWaveform;
    if (existing == null || !_isWaveformActuallyOutputting(existing)) {
      return true;
    }
    OmaoToast.show(context, '当前波形正在播放，请先停止后再操作', isSuccess: false);
    // A TextField has already accepted its temporary input by the time its
    // onChanged callback runs. Rebuilding restores the Editor's unchanged
    // draft value instead of leaving that unaccepted text on screen.
    setState(() {});
    return false;
  }

  Future<void> _save() async {
    final existing = widget.existingWaveform;
    if (existing != null && _isWaveformActuallyOutputting(existing)) {
      OmaoToast.show(context, '当前波形正在播放，请先停止后再操作', isSuccess: false);
      return;
    }

    final editorState = ref.read(customWaveformEditorProvider);
    if (editorState.contentValidation?.normalizedName.isEmpty ?? true) {
      OmaoToast.show(context, '请输入波形名称', isSuccess: false);
      return;
    }
    final hasDuplicateName =
        editorState.hasHistoricalDuplicateDisplayName ||
        (editorState.collectionValidation?.issues.any(
              (issue) => issue.kind.name == 'duplicateDisplayName',
            ) ??
            false);
    if (hasDuplicateName) {
      _showDuplicateNameSnackBar();
      return;
    }
    if (editorState.collectionValidation?.isValid == false) {
      OmaoToast.show(context, '波形配置无效，请检查后重试', isSuccess: false);
      return;
    }
    final waveform = editorState.candidate;
    if (waveform == null || !editorState.canSave) return;

    final editLease = ref.read(sessionLifecycleProvider).activeLease;
    final notifier = ref.read(customWaveformEditorProvider.notifier);
    notifier.setSaving(true);
    try {
      final mutation = await (_scope == ConfigurationScope.omaoOne
              ? ref.read(waveformMutationCoordinatorProvider)
              : ref.read(waveformMutationCoordinatorForScopeProvider(_scope)))
          .commitCustomWaveform(waveform);
      if (mutation case CustomWaveformMutationBlocked(:final reason)) {
        if (!mounted) return;
        OmaoToast.show(
          context,
          _customMutationBlockedMessage(reason),
          isSuccess: false,
        );
        return;
      }
      if (mutation case CustomWaveformMutationRejected(:final reason)) {
        if (!mounted) return;
        OmaoToast.show(
          context,
          _customMutationRejectedMessage(reason),
          isSuccess: false,
        );
        return;
      }
      if (mutation case CustomWaveformMutationFailed(:final error)) {
        AppLogger().warning(
          '[WaveformMutation] custom waveform save failed: $error',
        );
        if (mounted) {
          OmaoToast.show(context, '保存失败，请稍后重试', isSuccess: false);
        }
        return;
      }
      if (mutation case CustomWaveformMutationCommittedButUnpublished()) {
        if (!mounted) return;
        OmaoToast.show(context, '已保存到本地，请重新加载配置', isSuccess: false);
        return;
      }
      final commitResult =
          (mutation as CustomWaveformMutationSucceeded).commitResult;
      final coordinator =
          _scope == ConfigurationScope.omaoOne
              ? ref.read(waveformConfigSyncCoordinatorProvider)
              : ref.read(waveformConfigSyncCoordinatorForScopeProvider(_scope));

      if (commitResult.changedConfigurationChannels.contains(widget.channel)) {
        coordinator.notifyLocalConfigDataChanged(editLease: editLease);
        _editingSession.markLocalSave(_editingToken, widget.channel);
        await coordinator.discardRemotePendingAfterLocalEdit(
          widget.channel,
          editLease: editLease,
        );
        unawaited(_flushLocalUploadInBackground(coordinator, widget.channel));
      }

      if (mounted) Navigator.of(context).pop();
    } catch (error, stackTrace) {
      AppLogger().warning(
        '[WaveformMutation] custom waveform save follow-up failed: $error',
      );
      AppLogger().debug('$stackTrace');
      if (mounted) {
        OmaoToast.show(context, '保存失败，请稍后重试', isSuccess: false);
      }
    } finally {
      if (mounted) notifier.setSaving(false);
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
        '[WaveformConfigSync] waveform editor upload queued for retry: $error',
      );
      AppLogger().debug('$stackTrace');
    }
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

  void _showDuplicateNameSnackBar() {
    OmaoToast.show(context, '名称已存在，请换一个名字', isSuccess: false);
  }

  String _customMutationBlockedMessage(WaveformMutationLeaseDenial reason) {
    return switch (reason) {
      WaveformMutationLeaseDenial.playbackActive => '当前波形正在播放，请先停止后再操作',
      WaveformMutationLeaseDenial.mutationInProgress => '当前波形正在保存或删除，请稍后重试',
      WaveformMutationLeaseDenial.disposed => '控制器配置不可用，请重新加载后再试',
    };
  }

  String _customMutationRejectedMessage(
    CustomWaveformConfigurationRejection reason,
  ) {
    return switch (reason) {
      CustomWaveformConfigurationRejection.invalidContent => '波形内容异常，请检查后重试',
      CustomWaveformConfigurationRejection.invalidCollection =>
        '名称、波形标识或自定义数量不符合要求',
      CustomWaveformConfigurationRejection.minimumFavoriteSlotUnresolved =>
        '请先保留至少一个可用常用波形',
      CustomWaveformConfigurationRejection.targetMissingOrChanged =>
        '波形已变化，请重新加载后再试',
    };
  }

  Future<void> _delete() async {
    final confirmed = await _showConfirmDialog(
      title: '提示',
      message: '确定要删除自定义波形吗？',
      confirmLabel: '删除',
      cancelLabel: '取消',
      confirmResult: true,
    );
    if (!confirmed || !mounted) {
      return;
    }
    final existing = widget.existingWaveform;
    if (existing != null) {
      if (!_canMutateExistingWaveformDraft()) return;
      final editLease = ref.read(sessionLifecycleProvider).activeLease;
      final notifier = ref.read(customWaveformEditorProvider.notifier);
      notifier.setDeleting(true);
      try {
        final mutation = await (_scope == ConfigurationScope.omaoOne
                ? ref.read(waveformMutationCoordinatorProvider)
                : ref.read(waveformMutationCoordinatorForScopeProvider(_scope)))
            .deleteCustomWaveform(existing);
        if (mutation case CustomWaveformMutationBlocked(:final reason)) {
          if (!mounted) return;
          OmaoToast.show(
            context,
            _customMutationBlockedMessage(reason),
            isSuccess: false,
          );
          return;
        }
        if (mutation case CustomWaveformMutationRejected(:final reason)) {
          if (!mounted) return;
          OmaoToast.show(
            context,
            _customMutationRejectedMessage(reason),
            isSuccess: false,
          );
          return;
        }
        if (mutation case CustomWaveformMutationFailed(:final error)) {
          AppLogger().warning(
            '[WaveformMutation] custom waveform delete failed: $error',
          );
          if (mounted) {
            OmaoToast.show(context, '删除失败，请稍后重试', isSuccess: false);
          }
          return;
        }
        if (mutation case CustomWaveformMutationCommittedButUnpublished()) {
          if (!mounted) return;
          OmaoToast.show(context, '已删除本地波形，请重新加载配置', isSuccess: false);
          return;
        }
        final success = mutation as CustomWaveformMutationSucceeded;
        final coordinator =
            _scope == ConfigurationScope.omaoOne
                ? ref.read(waveformConfigSyncCoordinatorProvider)
                : ref.read(
                  waveformConfigSyncCoordinatorForScopeProvider(_scope),
                );
        if (success.commitResult.changedConfigurationChannels.contains(
          widget.channel,
        )) {
          coordinator.notifyLocalConfigDataChanged(editLease: editLease);
          _editingSession.markLocalSave(_editingToken, widget.channel);
          await coordinator.discardRemotePendingAfterLocalEdit(
            widget.channel,
            editLease: editLease,
          );
          unawaited(_flushLocalUploadInBackground(coordinator, widget.channel));
        }
      } catch (error, stackTrace) {
        AppLogger().warning(
          '[WaveformMutation] custom waveform delete follow-up failed: $error',
        );
        AppLogger().debug('$stackTrace');
        if (mounted) {
          OmaoToast.show(context, '删除失败，请稍后重试', isSuccess: false);
        }
      } finally {
        if (mounted) notifier.setDeleting(false);
      }
    }

    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _handleBackPressed() async {
    final shouldLeave = await _showConfirmDialog(
      title: '提示',
      message: '波形尚未保存，是否返回上一页？',
      confirmLabel: '确认返回',
      cancelLabel: '继续编辑',
      confirmResult: true,
    );
    if (shouldLeave && mounted) {
      Navigator.of(context).maybePop();
    }
  }

  Future<bool> _showConfirmDialog({
    required String title,
    required String message,
    required String confirmLabel,
    required String cancelLabel,
    required bool confirmResult,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return _WaveformConfirmDialog(
          title: title,
          message: message,
          confirmLabel: confirmLabel,
          cancelLabel: cancelLabel,
          confirmResult: confirmResult,
        );
      },
    );

    return result ?? false;
  }
}

class _WaveformConfirmDialog extends StatefulWidget {
  const _WaveformConfirmDialog({
    required this.title,
    required this.message,
    required this.confirmLabel,
    required this.cancelLabel,
    required this.confirmResult,
  });

  final String title;
  final String message;
  final String confirmLabel;
  final String cancelLabel;
  final bool confirmResult;

  @override
  State<_WaveformConfirmDialog> createState() => _WaveformConfirmDialogState();
}

class _WaveformConfirmDialogState extends State<_WaveformConfirmDialog> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      SemanticsService.sendAnnouncement(
        View.of(context),
        widget.title,
        TextDirection.ltr,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
      backgroundColor: Colors.transparent,
      shadowColor: Colors.transparent,
      child: Container(
        height: 252,
        decoration: const BoxDecoration(
          image: DecorationImage(
            image: AssetImage(ControllerAssets.waveformBg),
            fit: BoxFit.fill,
          ),
        ),
        padding: const EdgeInsets.fromLTRB(38, 60, 38, 50),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              label: widget.title,
              child: ExcludeSemantics(
                child: Text(
                  widget.title,
                  style: const TextStyle(
                    color: Color(0XFF6A53A7),
                    fontSize: 18,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              widget.message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xFF6F6F76),
                fontSize: 16,
                height: 1.25,
              ),
            ),
            const Spacer(),
            Row(
              children: [
                Expanded(
                  child: _buildDialogButton(
                    label: widget.cancelLabel,
                    semanticsIdentifier: 'controller.waveform.dialog.cancel',
                    backgroundColor: const Color(0xFFD9D9DA),
                    textColor: const Color(0xFF797979),
                    onTap: () => Navigator.of(context).pop(false),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: _buildDialogButton(
                    label: widget.confirmLabel,
                    semanticsIdentifier: 'controller.waveform.dialog.confirm',
                    backgroundColor: const Color(0xFF6A53A7),
                    textColor: Colors.white,
                    onTap:
                        () => Navigator.of(context).pop(widget.confirmResult),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDialogButton({
    required String label,
    required Color backgroundColor,
    required Color textColor,
    required VoidCallback onTap,
    String? semanticsIdentifier,
  }) {
    return Semantics(
      button: true,
      label: label,
      identifier: semanticsIdentifier,
      onTap: onTap,
      child: ExcludeSemantics(
        child: Material(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(999),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(999),
            child: SizedBox(
              height: 42,
              child: Center(
                child: Text(
                  label,
                  style: TextStyle(color: textColor, fontSize: 14),
                ),
              ),
            ),
          ),
        ),
      ),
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
  final VoidCallback? onTap;
  final String? semanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      identifier: semanticsIdentifier,
      enabled: onTap != null,
      onTap: onTap,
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
