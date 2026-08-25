import 'package:flutter/material.dart';

import '../../../../../core/theme/app_colors.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../domain/models/import_result.dart';
import 'import_shared_widgets.dart';

/// 导入完成的结果页面。
class ImportResultView extends StatelessWidget {
  const ImportResultView({
    super.key,
    required this.result,
    required this.showCoverMatchEntry,
    required this.onOpenCoverMatching,
    required this.onImportAgain,
    required this.onFinish,
  });

  final ImportResult result;
  final bool showCoverMatchEntry;
  final VoidCallback onOpenCoverMatching;
  final VoidCallback onImportAgain;
  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey('result'),
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        result.hasFailures ? '导入完成，存在部分失败' : '导入完成！',
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    ImportResultStatCard(
                      label: '成功',
                      value: result.succeeded.length.toString(),
                    ),
                    const SizedBox(width: 12),
                    ImportResultStatCard(
                      label: '失败',
                      value: result.failed.length.toString(),
                      accent: AppColors.error,
                    ),
                  ],
                ),
                if (showCoverMatchEntry) ...[
                  const SizedBox(height: 22),
                  ImportSourceCard(
                    iconWidget: AppIcons.icon(
                      AppIcons.importCorver,
                      size: 24,
                      color: AppColors.primary,
                    ),
                    title: '封面匹配',
                    subtitle: '因封面命名与音频不匹配需要手动匹配音频封面',
                    semanticsIdentifier: 'resonance.import.cover-match-entry',
                    onTap: onOpenCoverMatching,
                  ),
                ],
                if (result.failed.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  const Text(
                    '失败原因',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  ...result.failed.map(
                    (failure) => Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: const Color(0xFFF0D7D7)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            failure.fileName,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            failure.reason,
                            style: const TextStyle(
                              fontSize: 13,
                              height: 1.45,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  button: true,
                  label: '继续导入',
                  identifier: 'resonance.import.again',
                  onTap: onImportAgain,
                  child: ExcludeSemantics(
                    child: OutlinedButton(
                      onPressed: onImportAgain,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                        ),
                        side: const BorderSide(color: Color(0xFFD6CCE4)),
                      ),
                      child: const Text('继续导入'),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Semantics(
                  button: true,
                  label: '返回全部',
                  identifier: 'resonance.import.finish',
                  onTap: onFinish,
                  child: ExcludeSemantics(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: AppColors.purpleButtonGradient,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: ElevatedButton(
                        onPressed: onFinish,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.transparent,
                          foregroundColor: Colors.white,
                          shadowColor: Colors.transparent,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                          ),
                        ),
                        child: const Text('返回全部'),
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

/// 结果页面的成功或失败统计卡片。
class ImportResultStatCard extends StatelessWidget {
  const ImportResultStatCard({
    super.key,
    required this.label,
    required this.value,
    this.accent = AppColors.primary,
  });

  final String label;
  final String value;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 18),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w700,
                color: accent,
              ),
            ),
            const SizedBox(height: 6),
            Text(label, style: const TextStyle(color: AppColors.textSecondary)),
          ],
        ),
      ),
    );
  }
}
