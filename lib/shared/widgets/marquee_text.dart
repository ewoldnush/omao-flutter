import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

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
  });

  final String text;
  final TextStyle style;
  final TextAlign textAlign;
  final double velocity;
  final Duration startPause;
  final Duration endPause;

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
  int _pauseGeneration = 0;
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
        oldWidget.endPause != widget.endPause) {
      _renderedTextWidth = null;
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

  void _syncController(double scrollDistance) {
    final duration = _scrollDuration(scrollDistance);

    if (_controller == null) {
      _scrollDistance = scrollDistance;
      _controller = AnimationController(vsync: this, duration: duration)
        ..addStatusListener(_onAnimationStatus);
      _beginCycle();
      return;
    }

    if (_scrollDistance == scrollDistance) {
      if (_controller!.status == AnimationStatus.dismissed) {
        _beginCycle();
      }
      return;
    }

    _cancelPendingPauses();
    _scrollDistance = scrollDistance;
    _controller!
      ..stop()
      ..duration = duration
      ..reset();
    _beginCycle();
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

  /// 滚到末尾时让最后一个字完整进入可视区（含墨迹余量）。
  double _scrollDistanceFor(BuildContext context, double viewportWidth) {
    final textWidth = _effectiveTextWidth(context);
    final fontSize = _layoutStyle.fontSize ?? 14.0;
    final weight = _layoutStyle.fontWeight ?? FontWeight.w400;
    final boldExtra =
        weight.index >= FontWeight.w500.index ? fontSize * 0.15 : 0.0;
    final endReveal = fontSize * 0.35 + 4.0 + boldExtra;
    return (textWidth - viewportWidth + endReveal)
        .clamp(0.0, double.infinity);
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
        final bool overflows = extentWidth > maxWidth + 0.5;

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

        final scrollDistance = _scrollDistanceFor(context, maxWidth);
        _syncController(scrollDistance);
        _scheduleRenderedWidthUpdate();

        final distance = _scrollDistance ?? scrollDistance;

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
                  animation: _controller!,
                  builder: (context, child) {
                    return Transform.translate(
                      offset: Offset(-_controller!.value * distance, 0),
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
