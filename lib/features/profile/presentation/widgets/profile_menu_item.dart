import 'package:flutter/material.dart';

import '../../../../core/theme/app_icons.dart';

class ProfileMenuItem extends StatelessWidget {
  const ProfileMenuItem({
    super.key,
    required this.icon,
    required this.title,
    this.svgPath,
    this.trailing,
    this.onTap,
    this.showDivider = true,
    this.showArrow = true,
    this.semanticLabel,
    this.semanticsIdentifier,
    this.excludeContentSemantics = false,
  });

  final IconData icon;
  final String title;
  final String? svgPath;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool showDivider;
  final bool showArrow;

  /// 读屏标签；默认 [title]。可合并状态，如「暗色模式，已开启」。
  final String? semanticLabel;

  /// Patrol / E2E 锚点。
  final String? semanticsIdentifier;

  /// 为 true 时左侧图标与标题不参与读屏（开关等控件在 [trailing] 上单独语义）。
  final bool excludeContentSemantics;

  static const _iconColor = Color(0xFF6A53A7);
  static const _dividerColor = Color(0x668988AB); // #8988AB @ 0.4

  @override
  Widget build(BuildContext context) {
    final titleRow = Row(
      children: [
        SizedBox(
          width: 28,
          height: 28,
          child: Center(
            child:
                svgPath != null
                    ? AppIcons.icon(svgPath!, size: 24, color: _iconColor)
                    : Icon(icon, size: 24, color: _iconColor),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w400,
              color: Color(0xFF000000),
            ),
          ),
        ),
      ],
    );

    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Row(
        children: [
          Expanded(
            child:
                excludeContentSemantics
                    ? ExcludeSemantics(child: titleRow)
                    : titleRow,
          ),
          if (trailing != null) ...[
            trailing!,
            if (showArrow) const SizedBox(width: 4),
          ],
          if (onTap != null && showArrow)
            AppIcons.icon(
              AppIcons.arrowRight,
              size: 20,
              color: const Color(0xFF000000),
            ),
        ],
      ),
    );

    final interactive =
        onTap != null
            ? Semantics(
              button: true,
              label: semanticLabel ?? title,
              identifier: semanticsIdentifier,
              onTap: onTap,
              child: ExcludeSemantics(
                child: InkWell(onTap: onTap, child: row),
              ),
            )
            : row;

    return Column(
      children: [
        interactive,
        if (showDivider)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            child: Divider(height: 1, thickness: 0.5, color: _dividerColor),
          ),
      ],
    );
  }
}
