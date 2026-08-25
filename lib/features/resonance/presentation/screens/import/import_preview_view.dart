import 'package:flutter/material.dart';

import '../../../../../core/theme/app_colors.dart';
import '../../../application/models/import_preview.dart';
import '../../../application/providers/import_providers.dart';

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
  });

  final ImportState state;
  final VoidCallback onReselect;
  final VoidCallback onImport;
  final ValueChanged<String> onToggle;
  final VoidCallback onSelectAll;
  final VoidCallback onInvertSelection;

  @override
  Widget build(BuildContext context) {
    final preview = state.preview!;
    final importing = state.status == ImportStatus.importing;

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
                    ImportSelectActionChip(label: '反选', onTap: onInvertSelection),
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
              const SizedBox(height: 10),
              Text(
                '音频/视频 ${preview.selectedMediaCount} 条，资源文件会按名称自动匹配到对应条目。',
                style: const TextStyle(
                  fontSize: 14,
                  color: AppColors.textSecondary,
                ),
              ),
              if (importing) ...[
                const SizedBox(height: 16),
                LinearProgressIndicator(
                  value:
                      state.current < 0 || state.total == 0
                          ? null
                          : state.current / state.total,
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(10),
                  color: AppColors.primary,
                  backgroundColor: const Color(0xFFE2D8F1),
                ),
                const SizedBox(height: 8),
                Text(
                  state.current < 0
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
                    enabled: !(importing || !preview.hasSelectedMedia),
                    onTap:
                        importing || !preview.hasSelectedMedia
                            ? null
                            : onImport,
                    child: ExcludeSemantics(
                      child: ElevatedButton(
                        onPressed:
                            importing || !preview.hasSelectedMedia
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
                        child: const Text('开始导入'),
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
