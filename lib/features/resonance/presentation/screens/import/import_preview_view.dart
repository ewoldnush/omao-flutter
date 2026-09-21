import 'package:flutter/material.dart';

import '../../../../../core/theme/app_colors.dart';
import '../../../application/models/import_preview.dart';
import '../../../application/providers/import_providers.dart';
import '../../../application/services/zip_password_verifier.dart';

String _passwordHint(ZipPasswordCheckStatus status) => switch (status) {
  ZipPasswordCheckStatus.checking => '正在验证密码…',
  ZipPasswordCheckStatus.accepted => '密码可用，正在开始导入。',
  ZipPasswordCheckStatus.rejected => '请重新输入密码后开始导入。',
  ZipPasswordCheckStatus.unsupported => '当前格式无法快速验证，将在导入时最终确认。',
  _ => '输入密码后点击开始导入。',
};

/// ZIP 文件预览界面 + 选择列表。
class ImportPreviewView extends StatelessWidget {
  const ImportPreviewView({
    super.key,
    required this.state,
    required this.onReselect,
    required this.onImport,
    required this.onToggle,
    required this.onSelectAll,
    required this.onInvertSelection,
    required this.passwordController,
    required this.onZipPasswordChanged,
    this.onCancel,
    this.keyboardVisible = false,
  });

  final ImportState state;
  final VoidCallback onReselect;
  final VoidCallback onImport;
  final ValueChanged<String> onToggle;
  final VoidCallback onSelectAll;
  final VoidCallback onInvertSelection;
  final TextEditingController passwordController;
  final ValueChanged<String> onZipPasswordChanged;
  final VoidCallback? onCancel;
  final bool keyboardVisible;

  @override
  Widget build(BuildContext context) {
    final preview = state.preview!;
    final importing =
        state.status == ImportStatus.importing ||
        state.status == ImportStatus.cancelling;
    final cancelling = state.status == ImportStatus.cancelling;
    final requiresZipPassword = preview.requiresZipPassword;
    final passwordCheck = state.zipPasswordCheckStatus;
    final passwordChecking = passwordCheck == ZipPasswordCheckStatus.checking;
    final passwordError =
        passwordCheck == ZipPasswordCheckStatus.rejected
            ? '密码错误，请重新输入'
            : state.error == '请输入压缩包密码'
            ? state.error
            : null;
    final keyboardVisible = this.keyboardVisible;

    return Column(
      key: ValueKey('preview-${preview.sourceType.name}'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      preview.sourceType == ImportSourceType.zip
                          ? 'ZIP 文件预览'
                          : '文件预览',
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  if (!importing) ...[
                    ImportSelectActionChip(label: '全选', onTap: onSelectAll),
                    const SizedBox(width: 6),
                    ImportSelectActionChip(
                      label: '反选',
                      onTap: onInvertSelection,
                    ),
                    const SizedBox(width: 6),
                  ],
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFE8FA),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      '已选 ${preview.selectedCount}/${preview.totalSelectableCount}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.primary,
                      ),
                    ),
                  ),
                ],
              ),
              if (!keyboardVisible) ...[
                const SizedBox(height: 10),
                Text(
                  '音频/视频 ${preview.selectedMediaCount} 条，资源文件会按名称自动匹配到对应条目。',
                  style: const TextStyle(
                    fontSize: 14,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
              if (requiresZipPassword) ...[
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    gradient: AppColors.purpleButtonGradient,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFF4A317E)),
                    boxShadow: AppShadows.soft(color: const Color(0xFF543A99)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '该压缩包受密码保护',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _passwordHint(passwordCheck),
                        style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xFFF7F2FF),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Semantics(
                        textField: true,
                        label: '压缩包密码',
                        identifier: 'resonance.import.preview.zip-password',
                        obscured: true,
                        excludeSemantics: true,
                        child: TextField(
                          controller: passwordController,
                          enabled: !importing,
                          obscureText: true,
                          textInputAction: TextInputAction.done,
                          onChanged: onZipPasswordChanged,
                          onSubmitted: importing ? null : (_) => onImport(),
                          decoration: InputDecoration(
                            hintText: '输入压缩包密码',
                            isDense: true,
                            filled: true,
                            fillColor: Colors.white,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                      ),
                      if (passwordError != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          passwordError,
                          style: const TextStyle(
                            color: Color(0xFFFFC1C1),
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              if (importing) ...[
                const SizedBox(height: 16),
                const _ImportBusyProgressBar(),
                const SizedBox(height: 8),
                Text(
                  cancelling
                      ? '正在取消导入并清理文件...'
                      : state.current < 0
                      ? '正在解压...'
                      : state.total == 0
                      ? '准备中...'
                      : '正在导入 ${state.current}/${state.total}',
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: preview.items.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final item = preview.items[index];
              return ImportPreviewFileTile(
                item: item,
                enabled: !importing,
                onChanged: item.selectable ? (_) => onToggle(item.path) : null,
              );
            },
          ),
        ),
        if (!keyboardVisible && importing)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: cancelling ? null : onCancel,
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFB42318),
                  side: const BorderSide(color: Color(0xFFF1B7B2)),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                ),
                child: Text(cancelling ? '正在取消...' : '取消导入'),
              ),
            ),
          )
        else if (!keyboardVisible)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: importing ? null : onReselect,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                      ),
                      side: const BorderSide(color: Color(0xFFD6CCE4)),
                    ),
                    child: const Text('重新选择'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: AppColors.purpleButtonGradient,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Semantics(
                      button: true,
                      label: '开始导入',
                      identifier: 'resonance.import.confirm',
                      enabled:
                          !(importing ||
                              !preview.hasSelectedMedia ||
                              passwordChecking),
                      onTap:
                          importing ||
                                  !preview.hasSelectedMedia ||
                                  passwordChecking
                              ? null
                              : onImport,
                      child: ExcludeSemantics(
                        child: ElevatedButton(
                          onPressed:
                              importing ||
                                      !preview.hasSelectedMedia ||
                                      passwordChecking
                                  ? null
                                  : onImport,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.transparent,
                            foregroundColor: Colors.white,
                            shadowColor: Colors.transparent,
                            disabledBackgroundColor: Colors.transparent,
                            disabledForegroundColor: Colors.white70,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18),
                            ),
                          ),
                          child: Text(passwordChecking ? '正在验证密码…' : '开始导入'),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// A deliberately obvious indeterminate progress bar for the entire import.
///
/// The item count reports which item is being handled, but does not mean that
/// all work for that item has completed. A determinate bar would therefore
/// misleadingly appear stuck at 100% during video extraction and finalization.
class _ImportBusyProgressBar extends StatefulWidget {
  const _ImportBusyProgressBar();

  @override
  State<_ImportBusyProgressBar> createState() => _ImportBusyProgressBarState();
}

class _ImportBusyProgressBarState extends State<_ImportBusyProgressBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '导入处理中，请稍候',
      liveRegion: true,
      child: SizedBox(
        height: 8,
        width: double.infinity,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: LayoutBuilder(
            builder: (context, constraints) {
              const segmentFraction = 0.34;
              final segmentWidth = constraints.maxWidth * segmentFraction;
              return Stack(
                fit: StackFit.expand,
                children: [
                  const ColoredBox(color: Color(0xFFE2D8F1)),
                  AnimatedBuilder(
                    animation: _controller,
                    builder: (context, child) {
                      final travel = constraints.maxWidth + segmentWidth;
                      final offset = -segmentWidth + travel * _controller.value;
                      return Transform.translate(
                        key: const ValueKey(
                          'resonance.import.busy-progress.segment',
                        ),
                        offset: Offset(offset, 0),
                        child: child,
                      );
                    },
                    child: SizedBox(
                      width: segmentWidth,
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              Color(0xFF8D61D7),
                              AppColors.primary,
                              Color(0xFFB99AEE),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// ZIP 预览列表 item 布局。
class ImportPreviewFileTile extends StatelessWidget {
  const ImportPreviewFileTile({
    super.key,
    required this.item,
    required this.enabled,
    this.onChanged,
  });

  final ImportPreviewItem item;
  final bool enabled;
  final ValueChanged<bool?>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
      ),
      child: CheckboxListTile(
        value: item.selectable ? item.selected : false,
        onChanged: enabled ? onChanged : null,
        controlAffinity: ListTileControlAffinity.leading,
        activeColor: AppColors.primary,
        title: Text(
          item.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: item.selectable ? AppColors.textPrimary : AppColors.textHint,
          ),
        ),
        subtitle: Text(
          item.matchedTo != null
              ? '${_typeLabel(item.type)} → ${item.matchedTo}'
              : _typeLabel(item.type),
          style: const TextStyle(color: AppColors.textSecondary),
        ),
      ),
    );
  }

  static String _typeLabel(ImportPreviewItemType type) {
    switch (type) {
      case ImportPreviewItemType.audio:
        return '音频';
      case ImportPreviewItemType.video:
        return '视频，导入后会提取音频';
      case ImportPreviewItemType.subtitle:
        return '字幕';
      case ImportPreviewItemType.cover:
        return '封面';
      case ImportPreviewItemType.script:
        return '台本';
      case ImportPreviewItemType.signal:
        return '蓝牙信号';
      case ImportPreviewItemType.unsupported:
        return '暂不支持的文件类型';
    }
  }
}

/// 全选或反选按钮布局。
class ImportSelectActionChip extends StatelessWidget {
  const ImportSelectActionChip({
    super.key,
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xFFD6CCE4)),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}
