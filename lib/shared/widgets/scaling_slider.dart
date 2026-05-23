import 'package:flutter/material.dart';

/// Slider 的封装：拖动时 thumb 平滑放大 + 添加柔和阴影，松手后还原。
///
/// API 与 [Slider] 保持一致，直接替换即可。
class ScalingSlider extends StatefulWidget {
  const ScalingSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0.0,
    this.max = 1.0,
    this.divisions,
    this.onChangeStart,
    this.onChangeEnd,
    this.idleRadius = 7.0,
    this.activeRadius = 10.0,
    this.animationDuration = const Duration(milliseconds: 140),
  });

  final double value;
  final double min;
  final double max;
  final int? divisions;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;

  /// 静止时 thumb 半径
  final double idleRadius;

  /// 拖动时 thumb 半径
  final double activeRadius;

  final Duration animationDuration;

  @override
  State<ScalingSlider> createState() => _ScalingSliderState();
}

class _ScalingSliderState extends State<ScalingSlider>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.animationDuration,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final baseTheme = SliderTheme.of(context);
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = Curves.easeOut.transform(_controller.value);
        final radius =
            widget.idleRadius + (widget.activeRadius - widget.idleRadius) * t;
        final shadowOpacity = 0.22 * t;
        return SliderTheme(
          data: baseTheme.copyWith(
            thumbShape: _AnimatedThumbShape(
              radius: radius,
              shadowOpacity: shadowOpacity,
            ),
            overlayShape: SliderComponentShape.noOverlay,
          ),
          child: Slider(
            value: widget.value.clamp(widget.min, widget.max),
            min: widget.min,
            max: widget.max,
            divisions: widget.divisions,
            onChanged: widget.onChanged,
            onChangeStart: (v) {
              _controller.forward();
              widget.onChangeStart?.call(v);
            },
            onChangeEnd: (v) {
              _controller.reverse();
              widget.onChangeEnd?.call(v);
            },
          ),
        );
      },
    );
  }
}

class _AnimatedThumbShape extends SliderComponentShape {
  const _AnimatedThumbShape({
    required this.radius,
    required this.shadowOpacity,
  });

  final double radius;
  final double shadowOpacity;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      Size.fromRadius(radius);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    if (shadowOpacity > 0) {
      final shadowPaint = Paint()
        ..color = Colors.black.withValues(alpha: shadowOpacity)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
      canvas.drawCircle(center.translate(0, 1.5), radius, shadowPaint);
    }
    final fill = Paint()..color = sliderTheme.thumbColor ?? Colors.white;
    canvas.drawCircle(center, radius, fill);
  }
}
