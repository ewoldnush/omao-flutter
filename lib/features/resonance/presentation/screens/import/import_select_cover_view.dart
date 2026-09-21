import 'dart:io';

import 'package:flutter/material.dart';

import '../../../../../core/theme/app_colors.dart';
import '../../../application/providers/import_providers.dart';
import 'import_cover_icons.dart';
import 'import_shared_widgets.dart';

/// 封面匹配 封面图片网格展示页面
class ImportSelectCoverView extends StatelessWidget {
  const ImportSelectCoverView({
    super.key,
    required this.state,
    required this.onSkip,
    required this.onOpenCover,
    required this.onConfirm,
  });

  final ImportState state;
  final VoidCallback onSkip;
  final ValueChanged<String> onOpenCover;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey('cover-match'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Align(
                alignment: Alignment.centerRight,
                child: GestureDetector(
                  onTap: onSkip,
                  child: const Text(
                    '跳过匹配',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primary,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                '封面匹配',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                '已检测到以下文件为图片格式，请选择匹配对应音频，如果未选择，将根据名称执行自动匹配',
                style: TextStyle(
                  fontSize: 14,
                  height: 1.5,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 1,
            ),
            itemCount: state.coverImages.length,
            itemBuilder: (context, index) {
              final image = state.coverImages[index];
              final matched = state.isCoverMatched(image.id);
              return ImportCoverGridTile(
                imagePath: image.path,
                coverId: image.id,
                matched: matched,
                onTap: () => onOpenCover(image.id),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          child: ImportGradientButton(
            label: '确定匹配',
            semanticsIdentifier: 'resonance.import.cover.confirm',
            onPressed: onConfirm,
          ),
        ),
      ],
    );
  }
}

class ImportCoverGridTile extends StatelessWidget {
  const ImportCoverGridTile({
    super.key,
    required this.imagePath,
    required this.coverId,
    required this.matched,
    required this.onTap,
  });

  final String imagePath;
  final String coverId;
  final bool matched;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fileName = imagePath.split(Platform.pathSeparator).last;
    final label =
        matched ? '封面已匹配，$fileName' : '选择封面，$fileName';

    return Semantics(
      button: true,
      checked: matched,
      label: label,
      identifier: 'resonance.import.cover.item.$coverId',
      child: ExcludeSemantics(
        child: Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.file(
                  File(imagePath),
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const ColoredBox(
                    color: Color(0xFFF1EBFA),
                    child: Icon(
                      Icons.broken_image_outlined,
                      color: AppColors.textHint,
                    ),
                  ),
                ),
                if (matched)
                  Positioned(
                    top: 6,
                    left: 6,
                    child: Image.asset(
                      ImportCoverIcons.select,
                      width: 22,
                      height: 22,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
