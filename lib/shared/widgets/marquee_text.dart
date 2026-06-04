import 'package:flutter/material.dart';

/// 单行文本：宽度足够时居中显示；超出时横向循环滚动。
///
/// 外层用 [lineHeightFor] 固定槽位高度，可确保滚/不滚时布局完全一致。
class MarqueeText extends StatefulWidget {
  const MarqueeText({
    super.key,
    required this.text,
    required this.style,
    this.textAlign = TextAlign.center,
    this.velocity = 36,
    this.gap = 48,
  });

  final String text;
  final TextStyle style;
  final TextAlign textAlign;
  final double velocity;
  final double gap;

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
    final boldExtra = weight.index >= FontWeight.w500.index ? fontSize * 0.12 : 0.0;
    return fontSize * 0.2 + 2.0 + boldExtra;
  }

  /// 计算槽高供外层 [SizedBox] 使用。
  static double lineHeightFor(BuildContext context, TextStyle style) {
    final layoutStyle = MarqueeText.layoutStyle(style);
    final painter = TextPainter(
      text: TextSpan(text: 'Mgypq国', style: layoutStyle),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaleFactor: MediaQuery.textScalerOf(context).scale(1),
    )..layout();
    return painter.height.ceilToDouble() + _inkBleedPadding(style);
  }

  @override
  State<MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<MarqueeText>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  double? _scrollDistance;

  @override
  void dispose() {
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
        oldWidget.gap != widget.gap) {
      _stopScrolling();
    }
  }

  void _stopScrolling() {
    _controller?.stop();
    _scrollDistance = null;
  }

  void _syncController(double scrollDistance) {
    final durationMs = (scrollDistance / widget.velocity * 1000)
        .round()
        .clamp(2000, 120000);
    final duration = Duration(milliseconds: durationMs);

    if (_controller == null) {
      _scrollDistance = scrollDistance;
      _controller = AnimationController(vsync: this, duration: duration)
        ..repeat();
      return;
    }

    if (_scrollDistance == scrollDistance) {
      if (!_controller!.isAnimating) _controller!.repeat();
      return;
    }

    _scrollDistance = scrollDistance;
    _controller!
      ..stop()
      ..duration = duration
      ..reset()
      ..repeat();
  }

  TextStyle get _layoutStyle => MarqueeText.layoutStyle(widget.style);

  TextPainter _createPainter(BuildContext context) {
    return TextPainter(
      text: TextSpan(text: widget.text, style: _layoutStyle),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaleFactor: MediaQuery.textScalerOf(context).scale(1),
    )..layout();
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
      widget.text,
      maxLines: 1,
      softWrap: false,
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

        // 优先使用父级传入的有界高度作为槽高（来自外层 SizedBox），
        // 否则退回到当前文本的自然行高。
        final bool hasFixedSlot =
            constraints.hasBoundedHeight && constraints.maxHeight.isFinite;
        final double slotHeight = hasFixedSlot
            ? constraints.maxHeight
            : _createPainter(context).height;

        final bool overflows =
            _createPainter(context).width > maxWidth + 0.5;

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

        // ── 滚动分支 ──────────────────────────────────────────────
        final double scrollDistance =
            _createPainter(context).width + widget.gap;
        _syncController(scrollDistance);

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
                      offset: Offset(-_controller!.value * scrollDistance, 0),
                      child: child,
                    );
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildScrollText(),
                      SizedBox(width: widget.gap),
                      _buildScrollText(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
