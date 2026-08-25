import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';

/// 导入提示弹框
class ImportInstructionSheet extends ConsumerStatefulWidget {
  const ImportInstructionSheet({super.key});

  static const _title = '导入说明';

  static Future<bool?> show(BuildContext context) {
    final tokens = AppearanceTokenCatalog.player(
      ProviderScope.containerOf(context).read(appAppearanceProvider),
    );
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: tokens.secondarySheetBackground,
      builder: (_) => const ImportInstructionSheet(),
    );
  }

  @override
  ConsumerState<ImportInstructionSheet> createState() =>
      _ImportInstructionSheetState();
}

class _ImportInstructionSheetState
    extends ConsumerState<ImportInstructionSheet> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      SemanticsService.announce(
        ImportInstructionSheet._title,
        TextDirection.ltr,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppearanceTokenCatalog.player(
      ref.watch(appAppearanceProvider),
    );
    final bodyStyle = TextStyle(
      fontSize: 14,
      height: 1.6,
      color: tokens.sheetPrimaryText,
    );

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              label: ImportInstructionSheet._title,
              child: ExcludeSemantics(
                child: Text(
                  ImportInstructionSheet._title,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    color: tokens.sheetPrimaryText,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 20),
            Text(
              '当前支持导入的类型包括媒体文件（音频、视频、字幕/歌词、封面、台本）以及压缩包。压缩包会先进入预览，再导入用户勾选的文件。',
              style: bodyStyle,
            ),
            const SizedBox(height: 16),
            Text(
              '当前支持导入的视频，实际上为提取视频中的音频，并在app中存为音频格式',
              style: bodyStyle,
            ),
            const SizedBox(height: 16),
            Text(
              '字幕/歌词、封面、台本会按名称自动匹配到对应的音频，匹配不到的资源不会单独导入。',
              style: bodyStyle,
            ),
            const SizedBox(height: 16),
            Text(
              '导入的资源中必须至少包含一个音频或视频；普通文件导入仅支持选择同一级目录内的文件。',
              style: bodyStyle,
            ),
            const SizedBox(height: 32),
            Semantics(
              button: true,
              label: '我已知悉',
              identifier: 'resonance.import.instruction.confirm',
              child: ExcludeSemantics(
                child: SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                    child: const Text(
                      '我已知悉',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
