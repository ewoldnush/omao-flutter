import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 单行文本：宽度足够时居中显示；超出时滚到末尾、停留后回到起点。
///
/// 外层用 [lineHeightFor] 固定槽位高度，可确保滚/不滚时布局完全一致。
class MarqueeText extends StatefulWidget {
  const MarqueeText({
    super.key,
    required this.text,
    required this.style,
    this.textAlign = TextAlign.center,
    this.velocity = 36,
    this.startPause = const Duration(seconds: 1),
    this.endPause = const Duration(seconds: 1),
    this.fadeInsetFraction,
  });

  final String text;
  final TextStyle style;
  final TextAlign textAlign;
  final double velocity;
  final Duration startPause;
  final Duration endPause;

  /// 左右淡出区占比（如 0.15）。
  ///
  /// 静止时首尾停在清晰区；滚动过程中可进入淡出区。
  final double? fadeInsetFraction;

  /// 与 [Text] 渲染一致的样式（略放大行高，避免大字重下延笔被裁）。
  static TextStyle layoutStyle(TextStyle style) {
    if (style.height != null) {
      return style;
    }
    final fontSize = style.fontSize ?? 14.0;
    final lineHeightFactor = fontSize >= 20 ? 1.28 : 1.18;
    return style.copyWith(height: lineHeightFactor);
  }

  /// 按字号比例预留 ink-bleed 余量（大字 / 粗体需要更多）。
  static double _inkBleedPadding(TextStyle style) {
    final fontSize = style.fontSize ?? 14.0;
    final weight = style.fontWeight ?? FontWeight.w400;
    final boldExtra =
        weight.index >= FontWeight.w500.index ? fontSize * 0.12 : 0.0;
    return fontSize * 0.2 + 2.0 + boldExtra;
  }

  /// 计算槽高供外层 [SizedBox] 使用。
  static double lineHeightFor(BuildContext context, TextStyle style) {
    final layoutStyle = MarqueeText.layoutStyle(style);
    final painter = TextPainter(
      text: TextSpan(text: 'Mgypq国', style: layoutStyle),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    return painter.height.ceilToDouble() + _inkBleedPadding(style);
  }

  /// 顶栏等紧凑场景：配合 [TextStyle.height] = 1.0，用最小槽高避免撑破父级。
  static double compactLineHeightFor(TextStyle style) {
    final fontSize = style.fontSize ?? 14.0;
    final weight = style.fontWeight ?? FontWeight.w400;
    final bleed =
        weight.index >= FontWeight.w500.index ? 2.0 : 1.0;
    return fontSize + bleed;
  }

  @override
  State<MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<MarqueeText>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  double? _scrollDistance;
  double? _fadeStartOffset;
  double? _fadeEndOffset;
  int _pauseGeneration = 0;
  bool _beginCycleScheduled = false;
  final GlobalKey _scrollTextKey = GlobalKey();
  double? _renderedTextWidth;

  @override
  void dispose() {
    _cancelPendingPauses();
    _controller?.removeStatusListener(_onAnimationStatus);
    _controller?.dispose();
    _controller = null;
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant MarqueeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        oldWidget.style != widget.style ||
        oldWidget.velocity != widget.velocity ||
        oldWidget.startPause != widget.startPause ||
        oldWidget.endPause != widget.endPause ||
        oldWidget.fadeInsetFraction != widget.fadeInsetFraction) {
      _renderedTextWidth = null;
      _fadeStartOffset = null;
      _fadeEndOffset = null;
      _stopScrolling();
    }
  }

  void _cancelPendingPauses() {
    _pauseGeneration++;
  }

  void _stopScrolling() {
    _cancelPendingPauses();
    _controller?.stop();
    _scrollDistance = null;
    _fadeStartOffset = null;
    _fadeEndOffset = null;
  }

  void _scheduleBeginCycle() {
    if (_beginCycleScheduled) {
      return;
    }
    _beginCycleScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _beginCycleScheduled = false;
      if (!mounted || _controller == null) {
        return;
      }
      _beginCycle();
    });
  }

  void _schedulePause(Duration pause, VoidCallback action) {
    final generation = _pauseGeneration;
    Future<void>.delayed(pause, () {
      if (!mounted || generation != _pauseGeneration) {
        return;
      }
      action();
    });
  }

  /// 回到起点 → 起始停顿 → 滚到末尾。
  void _beginCycle() {
    final controller = _controller;
    if (controller == null) {
      return;
    }
    controller.reset();
    _schedulePause(widget.startPause, () {
      if (!mounted || _controller == null) {
        return;
      }
      _controller!.forward();
    });
  }

  Duration _scrollDuration(double distance) {
    final durationMs = (distance / widget.velocity * 1000)
        .round()
        .clamp(2000, 120000);
    return Duration(milliseconds: durationMs);
  }

  void _onAnimationStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) {
      return;
    }

    _schedulePause(widget.endPause, _beginCycle);
  }

  void _syncController(
    double scrollDistance, {
    double? fadeStart,
    double? fadeEnd,
  }) {
    final travel = math.max(scrollDistance, 1.0);
    final duration = _scrollDuration(travel);

    if (fadeStart != null && fadeEnd != null) {
      _fadeStartOffset = fadeStart;
      _fadeEndOffset = fadeEnd;
    } else {
      _fadeStartOffset = null;
      _fadeEndOffset = null;
    }

    if (_controller == null) {
      _scrollDistance = travel;
      _controller = AnimationController(vsync: this, duration: duration)
        ..addStatusListener(_onAnimationStatus);
      _scheduleBeginCycle();
      return;
    }

    if (_scrollDistance == travel) {
      if (_controller!.status == AnimationStatus.dismissed) {
        _scheduleBeginCycle();
      }
      return;
    }

    _cancelPendingPauses();
    _scrollDistance = travel;
    _controller!
      ..stop()
      ..duration = duration
      ..reset();
    _scheduleBeginCycle();
  }

  void _scheduleRenderedWidthUpdate() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final renderObject = _scrollTextKey.currentContext?.findRenderObject();
      if (renderObject is! RenderBox || !renderObject.hasSize) {
        return;
      }

      final width = renderObject.size.width;
      if (_renderedTextWidth == width) {
        return;
      }

      setState(() {
        _renderedTextWidth = width;
      });
    });
  }

  TextStyle get _layoutStyle => MarqueeText.layoutStyle(widget.style);

  TextPainter _createPainter(BuildContext context) {
    return TextPainter(
      text: TextSpan(text: widget.text, style: _layoutStyle),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
  }

  /// 取字形右边界，作为 [TextPainter] 侧的宽度估计。
  double _textExtentWidth(TextPainter painter) {
    final length = widget.text.length;
    if (length == 0) {
      return 0;
    }
    final boxes = painter.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: length),
    );
    if (boxes.isEmpty) {
      return painter.width;
    }
    var extent = painter.width;
    for (final box in boxes) {
      if (box.right > extent) {
        extent = box.right;
      }
    }
    return extent;
  }

  /// 优先用 [Text] 真实渲染宽度，避免测量值偏小导致末尾被裁。
  double _effectiveTextWidth(BuildContext context) {
    final painter = _createPainter(context);
    final painterWidth = _textExtentWidth(painter);
    final renderedWidth = _renderedTextWidth;
    if (renderedWidth != null && renderedWidth > painterWidth) {
      return renderedWidth;
    }
    return painterWidth;
  }

  double _endRevealPadding() {
    final fontSize = _layoutStyle.fontSize ?? 14.0;
    final weight = _layoutStyle.fontWeight ?? FontWeight.w400;
    final boldExtra =
        weight.index >= FontWeight.w500.index ? fontSize * 0.15 : 0.0;
    return fontSize * 0.35 + 4.0 + boldExtra;
  }

  /// 滚到末尾时让最后一个字完整进入可视区（含墨迹余量）。
  double _scrollDistanceFor(BuildContext context, double viewportWidth) {
    final textWidth = _effectiveTextWidth(context);
    final endReveal = _endRevealPadding();
    return (textWidth - viewportWidth + endReveal)
        .clamp(0.0, double.infinity);
  }

  bool _usesFadeInsets(double? fraction) {
    return fraction != null && fraction > 0 && fraction < 0.5;
  }

  /// 带淡出区时：起始/末尾静止偏移，使首尾字符落在清晰区。
  ({double start, double end, double travel}) _fadeAwareOffsets(
    BuildContext context,
    double viewportWidth,
    double fraction,
  ) {
    final textWidth = _effectiveTextWidth(context);
    final endReveal = _endRevealPadding();
    final startOffset = viewportWidth * fraction;
    final endOffset = viewportWidth * (1 - fraction) - textWidth - endReveal;
    return (
      start: startOffset,
      end: endOffset,
      travel: (endOffset - startOffset).abs(),
    );
  }

  Widget _buildStaticText() {
    return Text(
      widget.text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: widget.textAlign,
      style: _layoutStyle,
    );
  }

  Widget _buildScrollText() {
    return Text(
      key: _scrollTextKey,
      widget.text,
      maxLines: 1,
      softWrap: false,
      textAlign: TextAlign.left,
      style: _layoutStyle,
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        if (!maxWidth.isFinite || maxWidth <= 0) {
          return _buildStaticText();
        }

        final bool hasFixedSlot =
            constraints.hasBoundedHeight && constraints.maxHeight.isFinite;
        final double slotHeight = hasFixedSlot
            ? constraints.maxHeight
            : _createPainter(context).height;

        final extentWidth = _effectiveTextWidth(context);
        final fadeFraction = widget.fadeInsetFraction;
        final usesFadeInsets = _usesFadeInsets(fadeFraction);
        final clearWidth = usesFadeInsets
            ? maxWidth * (1 - 2 * fadeFraction!)
            : maxWidth;
        final bool overflows = extentWidth > clearWidth + 0.5;

        if (!overflows) {
          _stopScrolling();
          return SizedBox(
            width: maxWidth,
            height: slotHeight,
            child: Align(
              alignment: Alignment.center,
              child: _buildStaticText(),
            ),
          );
        }

        final fadeOffsets = usesFadeInsets
            ? _fadeAwareOffsets(context, maxWidth, fadeFraction!)
            : null;
        final scrollDistance = fadeOffsets?.travel ??
            _scrollDistanceFor(context, maxWidth);
        _syncController(
          scrollDistance,
          fadeStart: fadeOffsets?.start,
          fadeEnd: fadeOffsets?.end,
        );
        _scheduleRenderedWidthUpdate();

        final controller = _controller;
        if (controller == null) {
          return SizedBox(
            width: maxWidth,
            height: slotHeight,
            child: ClipRect(
              child: Align(
                alignment: Alignment.centerLeft,
                child: _buildScrollText(),
              ),
            ),
          );
        }

        final distance = _scrollDistance ?? math.max(scrollDistance, 1.0);
        final fadeStart = _fadeStartOffset;
        final fadeEnd = _fadeEndOffset;

        return SizedBox(
          width: maxWidth,
          height: slotHeight,
          child: ClipRect(
            child: Align(
              alignment: Alignment.centerLeft,
              child: OverflowBox(
                alignment: Alignment.centerLeft,
                minWidth: 0,
                maxWidth: double.infinity,
                minHeight: 0,
                maxHeight: double.infinity,
                child: AnimatedBuilder(
                  animation: controller,
                  builder: (context, child) {
                    final double dx;
                    if (fadeStart != null && fadeEnd != null) {
                      dx = fadeStart +
                          controller.value * (fadeEnd - fadeStart);
                    } else {
                      dx = -controller.value * distance;
                    }
                    return Transform.translate(
                      offset: Offset(dx, 0),
                      child: child,
                    );
                  },
                  child: _buildScrollText(),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
