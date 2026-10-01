import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/features/controller/controller_assets.dart';
import 'package:omao_app/shared/widgets/omao_toast.dart';

import '../../../../core/session/session_lifecycle.dart';
import '../../application/providers/controller_providers.dart';
import '../../application/services/waveform_config_editing_session.dart';
import '../../application/services/waveform_config_sync_coordinator.dart';
import '../../../../core/logging/app_logger.dart';
import '../../domain/models/waveform.dart';
import '../widgets/new_waveform_editor_card.dart';
import '../widgets/waveform_editor_page_background.dart';

class NewWaveformScreen extends ConsumerStatefulWidget {
  const NewWaveformScreen({
    required this.initialName,
    required this.channel,
    this.existingWaveform,
    super.key,
  });

  final String initialName;
  final WaveformChannel channel;
  final Waveform? existingWaveform;

  @override
  ConsumerState<NewWaveformScreen> createState() => _NewWaveformScreenState();
}

class _NewWaveformScreenState extends ConsumerState<NewWaveformScreen> {
  static const _pageCount = 4;
  static const _pageSeconds = 8;
  static const _controllerCount = 8;

  late final TextEditingController _nameController;
  late final WaveformConfigEditingSession _editingSession;
  late final int _editingToken;

  final List<List<int>> _pageValues = List.generate(
    _pageCount,
    (_) => List<int>.filled(_controllerCount, 0),
  );
  final List<bool> _pageEnabled = [true, false, false, false];

  int _currentPage = 0;

  @override
  void initState() {
    super.initState();
    _editingSession = ref.read(waveformConfigEditingSessionProvider);
    _editingToken = _editingSession.begin();
    _nameController = TextEditingController(text: widget.initialName);
    if (widget.existingWaveform != null) {
      _restoreExistingWaveform(widget.existingWaveform!);
    }
  }

  @override
  void dispose() {
    _editingSession.end(_editingToken);
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final allWaveforms =
        ref.watch(waveformsProvider).valueOrNull ?? const <Waveform>[];
    final name = _nameController.text.trim();
    final duplicateName = _isDuplicateName(name, allWaveforms);

    return Scaffold(
      backgroundColor: Colors.transparent,
      resizeToAvoidBottomInset: false,
      body: WaveformEditorPageBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _buildTopBar(context),
              const SizedBox(height: 10),
              _buildNameField(),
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
                  pageIndex: _currentPage,
                  isEnabled: _pageEnabled[_currentPage],
                  values: _pageValues[_currentPage],
                  onToggleEnabled: _toggleCurrentPageEnabled,
                  onReset: _resetCurrentPage,
                  onPreviousPage: _goPreviousPage,
                  onNextPage: _goNextPage,
                  onValueChanged: (index, value) {
                    setState(() {
                      _pageValues[_currentPage][index] = value;
                    });
                  },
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
                        onTap: _delete,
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
                        onTap: _save,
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

  Widget _buildTopBar(BuildContext context) {
    final title = widget.existingWaveform != null ? '编辑波形' : '自定义波形';
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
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
                identifier: 'controller.waveform.editor.back',
                onTap: _handleBackPressed,
                child: ExcludeSemantics(
                  child: GestureDetector(
                    onTap: _handleBackPressed,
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
              child: Text(
                title,
                style: const TextStyle(color: Colors.white, fontSize: 18),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNameField() {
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
                  controller: _nameController,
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
            AnimatedBuilder(
              animation: _nameController,
              builder: (context, _) {
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${_nameController.text.length}/10',
                      style: const TextStyle(
                        color: Color(0xFFC0C0C0),
                        fontSize: 13,
                      ),
                    ),
                    if (_nameController.text.isNotEmpty) ...[
                      const SizedBox(width: 12),
                      Semantics(
                        button: true,
                        label: '清除名称',
                        identifier: 'controller.waveform.editor.clear-name',
                        onTap: () => setState(_nameController.clear),
                        child: ExcludeSemantics(
                          child: GestureDetector(
                            onTap: () => setState(_nameController.clear),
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
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  void _toggleCurrentPageEnabled() {
    if (_currentPage == 0 && !_pageEnabled[_currentPage]) {
      return;
    }

    if (_currentPage == 0) {
      return;
    }

    setState(() {
      _pageEnabled[_currentPage] = !_pageEnabled[_currentPage];
    });
  }

  void _resetCurrentPage() {
    if (!_pageEnabled[_currentPage]) {
      return;
    }
    setState(() {
      _pageValues[_currentPage] = List<int>.filled(_controllerCount, 0);
    });
  }

  void _goPreviousPage() {
    if (_currentPage == 0) {
      return;
    }
    _switchToPage(_currentPage - 1);
  }

  void _goNextPage() {
    if (_currentPage >= _pageCount - 1 || !_pageEnabled[_currentPage]) {
      return;
    }
    _switchToPage(_currentPage + 1);
  }

  void _switchToPage(int targetPage) {
    setState(() {
      _currentPage = targetPage;
    });
  }

  Future<void> _save() async {
    final existing = widget.existingWaveform;
    if (existing != null && _isWaveformPlaying(existing)) {
      OmaoToast.show(context, '当前波形正在播放，请先停止后再操作', isSuccess: false);
      return;
    }

    final name = _nameController.text.trim();
    if (name.isEmpty) {
      OmaoToast.show(context, '请输入波形名称', isSuccess: false);
      return;
    }

    final waveforms =
        ref.read(waveformsProvider).valueOrNull ?? const <Waveform>[];
    if (_isDuplicateName(name, waveforms)) {
      _showDuplicateNameSnackBar();
      return;
    }

    final enabledPages = <int>[];
    for (var page = 0; page < _pageCount; page++) {
      if (_pageEnabled[page]) {
        enabledPages.add(page);
      }
    }

    final keyframes = <WaveformKeyframe>[];
    for (
      var enabledPageIndex = 0;
      enabledPageIndex < enabledPages.length;
      enabledPageIndex++
    ) {
      final page = enabledPages[enabledPageIndex];
      for (var second = 0; second < _controllerCount; second++) {
        keyframes.add(
          WaveformKeyframe(
            timeMs: enabledPageIndex * _pageSeconds * 1000 + second * 1000,
            value: _normalizeSavedWaveformValue(_pageValues[page][second]),
          ),
        );
      }
    }

    final waveform = Waveform(
      id: widget.existingWaveform?.id ?? 0,
      name: name,
      channel: widget.channel,
      durationMs: enabledPages.length * _pageSeconds * 1000,
      kind: WaveformKind.custom,
      isBuiltIn: false,
      keyframes: keyframes,
    );

    final repo = ref.read(controllerRepositoryProvider);
    final editLease = ref.read(sessionLifecycleProvider).activeLease;
    final waveformId = await repo.saveWaveform(waveform);
    final coordinator = ref.read(waveformConfigSyncCoordinatorProvider);
    coordinator.notifyLocalConfigDataChanged(editLease: editLease);

    final isUsedByFavoriteSlot = (await repo.getFavoriteSlotsByChannel(
      widget.channel,
    )).any((slot) => slot.waveformId == waveformId);
    if (isUsedByFavoriteSlot) {
      _editingSession.markLocalSave(_editingToken, widget.channel);
      await repo.enqueueLatestLocalUpload(widget.channel);
      await coordinator.discardRemotePendingAfterLocalEdit(
        widget.channel,
        editLease: editLease,
      );
      unawaited(_flushLocalUploadInBackground(coordinator, widget.channel));
    }

    if (mounted) {
      Navigator.of(context).pop();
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

  int _normalizeSavedWaveformValue(int rawValue) {
    final clampedValue = rawValue.clamp(0, 100);
    if (clampedValue <= 7) {
      return 0;
    }
    if (clampedValue <= 15) {
      return 15;
    }
    return clampedValue;
  }

  bool _isWaveformPlaying(Waveform waveform) {
    final state = ref.read(controllerStateNotifierProvider);
    return (state.selectedSwingWaveform?.id == waveform.id &&
            state.swingIntensity > 0) ||
        (state.selectedVibrationWaveform?.id == waveform.id &&
            state.vibrationIntensity > 0);
  }

  bool _isDuplicateName(String name, List<Waveform> waveforms) {
    if (name.isEmpty) {
      return false;
    }

    return waveforms.any(
      (waveform) =>
          waveform.name.trim() == name &&
          waveform.channel == widget.channel &&
          waveform.id != (widget.existingWaveform?.id ?? 0),
    );
  }

  void _showDuplicateNameSnackBar() {
    OmaoToast.show(context, '名称已存在，请换一个名字', isSuccess: false);
  }

  void _restoreExistingWaveform(Waveform waveform) {
    final pageValues = List.generate(
      _pageCount,
      (_) => List<int>.filled(_controllerCount, 0),
    );
    final pageEnabled = [true, false, false, false];
    final enabledPageCount = (waveform.durationMs / (_pageSeconds * 1000))
        .ceil()
        .clamp(1, _pageCount);
    for (var page = 0; page < enabledPageCount; page++) {
      pageEnabled[page] = true;
    }

    for (final keyframe in waveform.keyframes) {
      final pageIndex = keyframe.timeMs ~/ (_pageSeconds * 1000);
      final secondIndex = (keyframe.timeMs % (_pageSeconds * 1000)) ~/ 1000;
      if (pageIndex < 0 || pageIndex >= _pageCount) {
        continue;
      }
      if (secondIndex < 0 || secondIndex >= _controllerCount) {
        continue;
      }
      pageValues[pageIndex][secondIndex] = keyframe.value;
    }

    for (var i = 0; i < _pageCount; i++) {
      _pageValues[i] = pageValues[i];
      _pageEnabled[i] = i == 0 ? true : pageEnabled[i];
    }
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
      final repo = ref.read(controllerRepositoryProvider);
      final editLease = ref.read(sessionLifecycleProvider).activeLease;
      await repo.deleteWaveform(existing.id);
      ref
          .read(waveformConfigSyncCoordinatorProvider)
          .notifyLocalConfigDataChanged(editLease: editLease);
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
  final VoidCallback onTap;
  final String? semanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      identifier: semanticsIdentifier,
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
