import 'dart:io';

import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/appearance/appearance_scope.dart';
import '../../../../shared/widgets/vertical_dots_icon.dart';
import '../../domain/models/audio_collection.dart';

class CollectionCard extends StatelessWidget {
  const CollectionCard({
    super.key,
    required this.collection,
    this.onTap,
    this.onMoreTap,
  });

  final AudioCollection collection;
  final VoidCallback? onTap;
  final VoidCallback? onMoreTap;

  @override
  Widget build(BuildContext context) {
    final semanticLabel = '合集：${collection.title}，${collection.entryCount} 首';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                button: true,
                label: semanticLabel,
                identifier: 'resonance.collection.item.${collection.id}',
                onTap: onTap,
                child: ExcludeSemantics(
                  child: InkWell(
                    onTap: onTap,
                    borderRadius: BorderRadius.circular(AppRadii.md),
                    child: Row(
                      children: [
                        CollectionArtwork(coverPath: collection.coverPath),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                collection.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 1),
                              CollectionCountText(
                                count: collection.entryCount,
                                textStyle: const TextStyle(
                                  fontSize: 12,
                                  color: Colors.white,
                                  height: 18 / 12,
                                ),
                                countColor: Colors.white,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (onMoreTap != null)
              Semantics(
                button: true,
                label: '更多操作',
                identifier: 'resonance.collection.item.${collection.id}.more',
                onTap: onMoreTap,
                child: ExcludeSemantics(
                  child: IconButton(
                    icon: VerticalDotsIcon(
                      color:
                          context
                              .maybePlayerAppearanceTokens
                              .listItemMoreIconColor,
                      dotSize: 4,
                      spacing: 2,
                    ),
                    onPressed: onMoreTap,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 32,
                    ),
                    splashRadius: 16,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// 子tab合集下的新建合集及右边+号icon
class NewCollectionTile extends StatelessWidget {
  const NewCollectionTile({
    super.key,
    this.label = '新建合集',
    this.labelStyle,
    this.onTap,
    this.semanticsIdentifier = 'resonance.collection.create',
  });

  static const createTileColor = Color(0xFF8B8892);

  final String label;
  final TextStyle? labelStyle;
  final VoidCallback? onTap;

  /// 合集选择器里也复用本部件，届时它与合集 Tab 的新建卡片会同时在树上，
  /// 锚点必须能区分，否则 E2E 定位到两个同名节点。
  final String semanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      identifier: semanticsIdentifier,
      onTap: onTap,
      child: ExcludeSemantics(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.md),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Row(
              children: [
                const CollectionArtwork(isCreateTile: true),
                const SizedBox(width: 12),
                Text(
                  label,
                  style:
                      labelStyle ??
                      const TextStyle(
                        fontSize: 15,
                        color: Colors.white,
                        height: 20 / 15,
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

class CollectionCountText extends StatelessWidget {
  const CollectionCountText({
    super.key,
    required this.count,
    this.textStyle,
    this.countColor = AppColors.primary,
  });

  final int count;
  final TextStyle? textStyle;
  final Color countColor;

  @override
  Widget build(BuildContext context) {
    final baseStyle =
        textStyle ?? const TextStyle(fontSize: 14, color: Color(0xFF797979));
    return RichText(
      text: TextSpan(
        style: baseStyle,
        children: [
          const TextSpan(text: '共 '),
          TextSpan(
            text: '$count',
            style: baseStyle.copyWith(color: countColor),
          ),
          const TextSpan(text: ' 个'),
        ],
      ),
    );
  }
}

class CollectionArtwork extends StatelessWidget {
  const CollectionArtwork({
    super.key,
    this.coverPath,
    this.isCreateTile = false,
  });

  final String? coverPath;
  final bool isCreateTile;

  static const _size = 52.0;
  static const _radius = 8.0;

  @override
  Widget build(BuildContext context) {
    if (isCreateTile) {
      return SizedBox(
        width: _size,
        height: _size,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(_radius),
          child: _buildCreateTile(),
        ),
      );
    }

    // 合集封面右侧叠一个小白色矩形，形成"多层叠放"效果，区分专辑封面。
    return SizedBox(
      width: _size + 5,
      height: _size,
      child: Stack(
        children: [
          // 右侧白色小矩形（底层）
          Positioned(
            right: 0,
            top: 4,
            bottom: 4,
            width: 8,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.7),
                borderRadius: const BorderRadius.horizontal(
                  right: Radius.circular(4),
                ),
              ),
            ),
          ),
          // 封面（顶层）
          SizedBox(
            width: _size,
            height: _size,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(_radius),
              child: _buildCover(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCreateTile() {
    return DecoratedBox(
      decoration: const BoxDecoration(color: NewCollectionTile.createTileColor),
      child: Center(child: AppIcons.asset(AppIcons.add, width: 16, height: 16)),
    );
  }

  Widget _buildCover() {
    if (coverPath != null) {
      return Image.file(
        File(coverPath!),
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _buildPlaceholderCover(),
      );
    }
    return _buildPlaceholderCover();
  }

  Widget _buildPlaceholderCover() {
    return Image.asset(
      'assets/figma/合集页icon/默认合集封面.png',
      fit: BoxFit.cover,
    );
  }
}
