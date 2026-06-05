import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_icons.dart';
import '../../application/providers/player_providers.dart';

class MiniPlayerBar extends ConsumerStatefulWidget {
  const MiniPlayerBar({super.key, this.onTap, this.onPlaylistTap});

  /// 迷你播放器条高度（与 [build] 内 Container 一致）。
  static const double barHeight = 85;

  /// 播放器条距屏幕底部的间距：安全区域，至少 40px。
  static double screenBottomInset(BuildContext context) {
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    return safeBottom < 40 ? 40 : safeBottom;
  }

  /// 列表可视区域底边与标题/副标题 Column 垂直中线对齐时的底部 padding。
  static double listBottomPadding(BuildContext context) {
    return screenBottomInset(context) + barHeight / 2;
  }

  /// 列表内部额外底部留白，上滑时最后一条可完全滚到播放栏上方。
  static double listScrollExtraPadding(BuildContext context) {
    return barHeight / 2 + 12;
  }

  /// 列表底部淡出遮罩：自播放栏垂直中线至栏顶上方 8px，自下不透明向上透明。
  ///
  /// 置于播放栏图层之下，仅淡出列表内容；播放栏本体保持不透明。
  static Widget listFadeOverlay(BuildContext context) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: listBottomPadding(context),
      height: listScrollExtraPadding(context) + 10,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [
                AppColors.background,
                AppColors.background.withValues(alpha: 0),
              ],
            ),
          ),
        ),
      ),
    );
  }

  final VoidCallback? onTap;
  final VoidCallback? onPlaylistTap;

  @override
  ConsumerState<MiniPlayerBar> createState() => _MiniPlayerBarState();
}

class _MiniPlayerBarState extends ConsumerState<MiniPlayerBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _rotationController;

  @override
  void initState() {
    super.initState();
    _rotationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 8),
    );
  }

  @override
  void dispose() {
    _rotationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final playerState = ref.watch(playerStateNotifierProvider);
    final currentEntry = playerState.currentEntry;
    final hasEntry = currentEntry != null;
    final isPlaying = playerState.isPlaying;

    if (hasEntry && isPlaying) {
      if (!_rotationController.isAnimating) {
        _rotationController.repeat();
      }
    } else {
      _rotationController.stop();
      if (!hasEntry && _rotationController.value != 0) {
        _rotationController.value = 0;
      }
    }

    // 计算播放进度 0.0 ~ 1.0
    final progress =
        playerState.duration.inMilliseconds > 0
            ? playerState.position.inMilliseconds /
                playerState.duration.inMilliseconds
            : 0.0;

    return GestureDetector(
      onHorizontalDragEnd:
          hasEntry
              ? (details) {
                final notifier = ref.read(playerStateNotifierProvider.notifier);
                if (details.primaryVelocity != null) {
                  if (details.primaryVelocity! < -200) {
                    notifier.next();
                  } else if (details.primaryVelocity! > 200) {
                    notifier.previous();
                  }
                }
              }
              : null,
      child: Container(
        height: MiniPlayerBar.barHeight,
        margin: const EdgeInsets.symmetric(horizontal: 20),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final metrics = _MiniPlayerMetrics.fromWidth(constraints.maxWidth);

            return ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              child: Stack(
                children: [
                  // 背景层 — Figma: #EFECFD→#533A99 @70%
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient:
                            hasEntry
                                ? const LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    Color(0xFF735DB0),
                                    Color(0xFF8E80C0),
                                    Color(0xFFAA9FD1),
                                  ],
                                  stops: [0.0, 0.56, 1.0],
                                )
                                : const LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    Color(0xFFC7C0DD),
                                    Color(0xFFD5CFE6),
                                    Color(0xFFE3DEEE),
                                  ],
                                  stops: [0.0, 0.56, 1.0],
                                ),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.08),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(
                              0xFF6B57AA,
                            ).withValues(alpha: hasEntry ? 0.1 : 0.05),
                            blurRadius: 14,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                    ),
                  ),
                  // 内容层
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      metrics.horizontalPadding,
                      0,
                      metrics.trailingPadding,
                      0,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: hasEntry ? widget.onTap : null,
                            child: Row(
                              children: [
                                _buildCover(
                                  currentEntry?.coverPath,
                                  hasEntry,
                                  metrics,
                                ),
                                SizedBox(width: metrics.coverGap),
                                Expanded(
                                  child: Padding(
                                    padding: EdgeInsets.only(
                                      right: metrics.textTrailingGap,
                                    ),
                                    // 只有封面和文本区域负责打开播放器，避免点击控制按钮时误跳转。
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          hasEntry ? currentEntry.title : '无播放',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: metrics.titleFontSize,
                                            fontWeight: FontWeight.w600,
                                            letterSpacing: -0.2,
                                            color: Colors.white,
                                          ),
                                        ),
                                        SizedBox(height: metrics.subtitleGap),
                                        Text(
                                          hasEntry
                                              ? (currentEntry.artist ??
                                                  'Unknown Artist')
                                              : 'nobody',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: metrics.subtitleFontSize,
                                            letterSpacing: -0.1,
                                            color:
                                                hasEntry
                                                    ? Colors.white.withValues(
                                                      alpha: 0.58,
                                                    )
                                                    : Colors.white.withValues(
                                                      alpha: 0.7,
                                                    ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        SizedBox(width: metrics.textTrailingGap),
                        _buildPlayButton(
                          ref,
                          hasEntry,
                          isPlaying,
                          progress,
                          metrics,
                        ),
                        SizedBox(width: metrics.actionGap),
                        _buildPlaylistButton(hasEntry, metrics),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildCover(
    String? coverPath,
    bool hasEntry,
    _MiniPlayerMetrics metrics,
  ) {
    Widget coverImage;
    if (coverPath != null) {
      coverImage = ClipOval(
        child: DecoratedBox(
          decoration: const BoxDecoration(color: Color(0xFFF0ECE6)),
          child: Image.file(
            File(coverPath),
            width: metrics.coverSize,
            height: metrics.coverSize,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, __, ___) => _placeholderCover(hasEntry, metrics),
          ),
        ),
      );
    } else {
      coverImage = _placeholderCover(hasEntry, metrics);
    }

    return RotationTransition(
      turns: _rotationController,
      child: SizedBox(
        width: metrics.coverSize,
        height: metrics.coverSize,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.95),
              width: 2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.white.withValues(alpha: 0.16),
                blurRadius: 8,
                offset: const Offset(0, -1),
              ),
            ],
          ),
          child: Padding(padding: const EdgeInsets.all(2), child: coverImage),
        ),
      ),
    );
  }

  Widget _placeholderCover(bool hasEntry, _MiniPlayerMetrics metrics) {
    return ClipOval(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: hasEntry ? null : const Color(0xFFD5D5D7),
        ),
        child: Image.asset(
          'assets/figma/player/default_cover.png',
          width: metrics.placeholderImageSize,
          height: metrics.placeholderImageSize,
          fit: BoxFit.cover,
          color: hasEntry ? null : Colors.grey.shade500,
          colorBlendMode: hasEntry ? null : BlendMode.modulate,
        ),
      ),
    );
  }

  Widget _buildPlayButton(
    WidgetRef ref,
    bool hasEntry,
    bool isPlaying,
    double progress,
    _MiniPlayerMetrics metrics,
  ) {
    if (!hasEntry) {
      return _buildInactiveCircleButton(
        icon: AppIcons.play,
        onTap: null,
        metrics: metrics,
      );
    }

    return GestureDetector(
      onTap: () {
        final notifier = ref.read(playerStateNotifierProvider.notifier);
        isPlaying ? notifier.pause() : notifier.play();
      },
      child: SizedBox(
        width: metrics.actionButtonSize,
        height: metrics.actionButtonSize,
        child: CustomPaint(
          painter: _ProgressRingPainter(
            progress: progress,
            trackColor: Colors.white.withValues(alpha: 0.22),
            progressColor: Colors.white,
            strokeWidth: metrics.progressStrokeWidth,
          ),
          child: Center(
            child: AppIcons.icon(
              isPlaying ? AppIcons.pause : AppIcons.play,
              size: metrics.playIconSize,
              color: Colors.white,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPlaylistButton(bool hasEntry, _MiniPlayerMetrics metrics) {
    if (!hasEntry) {
      return _buildInactiveCircleButton(
        icon: AppIcons.playlist,
        onTap: null,
        metrics: metrics,
      );
    }

    return GestureDetector(
      onTap: widget.onPlaylistTap,
      child: SizedBox(
        width: metrics.actionButtonSize,
        height: metrics.actionButtonSize,
        child: Center(
          child: Container(
            width: metrics.playlistInnerSize,
            height: metrics.playlistInnerSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: 0.14),
            ),
            child: Center(
              child: AppIcons.icon(
                AppIcons.playlist,
                size: metrics.playlistIconSize,
                color: Colors.white.withValues(alpha: 0.82),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInactiveCircleButton({
    required String icon,
    required VoidCallback? onTap,
    required _MiniPlayerMetrics metrics,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: metrics.actionButtonSize,
        height: metrics.actionButtonSize,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white.withValues(alpha: 0.18),
          ),
          child: Center(
            child: AppIcons.icon(
              icon,
              size: metrics.inactiveIconSize,
              color: Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniPlayerMetrics {
  const _MiniPlayerMetrics({
    required this.horizontalPadding,
    required this.trailingPadding,
    required this.coverSize,
    required this.placeholderImageSize,
    required this.coverGap,
    required this.textTrailingGap,
    required this.titleFontSize,
    required this.subtitleFontSize,
    required this.subtitleGap,
    required this.actionButtonSize,
    required this.actionGap,
    required this.playlistInnerSize,
    required this.playIconSize,
    required this.playlistIconSize,
    required this.inactiveIconSize,
    required this.progressStrokeWidth,
  });

  final double horizontalPadding;
  final double trailingPadding;
  final double coverSize;
  final double placeholderImageSize;
  final double coverGap;
  final double textTrailingGap;
  final double titleFontSize;
  final double subtitleFontSize;
  final double subtitleGap;
  final double actionButtonSize;
  final double actionGap;
  final double playlistInnerSize;
  final double playIconSize;
  final double playlistIconSize;
  final double inactiveIconSize;
  final double progressStrokeWidth;

  factory _MiniPlayerMetrics.fromWidth(double width) {
    if (width <= 320) {
      return const _MiniPlayerMetrics(
        horizontalPadding: 8,
        trailingPadding: 8,
        coverSize: 52,
        placeholderImageSize: 44,
        coverGap: 8,
        textTrailingGap: 4,
        titleFontSize: 13,
        subtitleFontSize: 11,
        subtitleGap: 0.5,
        actionButtonSize: 36,
        actionGap: 2,
        playlistInnerSize: 30,
        playIconSize: 18,
        playlistIconSize: 15,
        inactiveIconSize: 16,
        progressStrokeWidth: 1.6,
      );
    }

    if (width <= 360) {
      return const _MiniPlayerMetrics(
        horizontalPadding: 9,
        trailingPadding: 10,
        coverSize: 56,
        placeholderImageSize: 47,
        coverGap: 8,
        textTrailingGap: 5,
        titleFontSize: 14,
        subtitleFontSize: 11.5,
        subtitleGap: 1,
        actionButtonSize: 38,
        actionGap: 3,
        playlistInnerSize: 32,
        playIconSize: 19,
        playlistIconSize: 16,
        inactiveIconSize: 17,
        progressStrokeWidth: 1.7,
      );
    }

    return const _MiniPlayerMetrics(
      horizontalPadding: 10,
      trailingPadding: 12,
      coverSize: 62,
      placeholderImageSize: 52,
      coverGap: 10,
      textTrailingGap: 6,
      titleFontSize: 15,
      subtitleFontSize: 12,
      subtitleGap: 1,
      actionButtonSize: 40,
      actionGap: 4,
      playlistInnerSize: 36,
      playIconSize: 20,
      playlistIconSize: 17,
      inactiveIconSize: 18,
      progressStrokeWidth: 1.8,
    );
  }
}

/// 播放进度环
class _ProgressRingPainter extends CustomPainter {
  const _ProgressRingPainter({
    required this.progress,
    required this.trackColor,
    required this.progressColor,
    required this.strokeWidth,
  });

  final double progress;
  final Color trackColor;
  final Color progressColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;

    // 底圈轨道
    final trackPaint =
        Paint()
          ..color = trackColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, trackPaint);

    // 进度弧
    if (progress > 0) {
      final progressPaint =
          Paint()
            ..color = progressColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth
            ..strokeCap = StrokeCap.round;
      final sweepAngle = 2 * math.pi * progress.clamp(0.0, 1.0);
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2, // 从顶部开始
        sweepAngle,
        false,
        progressPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_ProgressRingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.progressColor != progressColor;
  }
}
