import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import 'mini_player_bar.dart';

/// 列表页底部迷你播放栏区域：淡出遮罩 + 播放栏，坐标与共鸣「全部」页一致。
class MiniPlayerListChrome extends StatelessWidget {
  const MiniPlayerListChrome({
    super.key,
    required this.child,
    required this.onPlayerTap,
    required this.onPlaylistTap,
    this.forceLightAppearance = false,
  });

  final Widget child;
  final VoidCallback onPlayerTap;
  final VoidCallback onPlaylistTap;

  /// 合集详情页不支持暗色：淡出遮罩与空闲播放条强制亮色。
  final bool forceLightAppearance;

  /// 列表可视区域底边与播放栏标题区垂直中线对齐时的 padding。
  static EdgeInsets viewportPadding(BuildContext context) {
    return EdgeInsets.only(bottom: MiniPlayerBar.listBottomPadding(context));
  }

  /// 可滚动列表底部留白，与 [viewportPadding] 配合使用。
  static EdgeInsets scrollPadding(BuildContext context, {double top = 6}) {
    return EdgeInsets.only(
      top: top,
      bottom: 6 + MiniPlayerBar.listScrollExtraPadding(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        child,
        MiniPlayerBar.listFadeOverlay(
          context,
          fadeMaskColor: forceLightAppearance ? AppColors.background : null,
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MiniPlayerBar.screenBottomInset(context),
            ),
            child: MiniPlayerBar(
              onTap: onPlayerTap,
              onPlaylistTap: onPlaylistTap,
              forceLightAppearance: forceLightAppearance,
            ),
          ),
        ),
      ],
    );
  }
}

/// 抬高列表可视底边，避免内容绘制到播放栏区域。
class MiniPlayerListViewport extends StatelessWidget {
  const MiniPlayerListViewport({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: MiniPlayerListChrome.viewportPadding(context),
      child: child,
    );
  }
}
