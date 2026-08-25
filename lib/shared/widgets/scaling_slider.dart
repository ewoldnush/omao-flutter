import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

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
    this.semanticLabel,
    this.semanticsIdentifier,
    this.semanticValueFormatter,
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

  /// 读屏用途名，如「震动强度」。
  final String? semanticLabel;

  /// Patrol / E2E 锚点。
  final String? semanticsIdentifier;

  /// 当前值读屏文案；默认按 divisions 取整或一位小数。
  final String Function(double value)? semanticValueFormatter;

  @override
  State<ScalingSlider> createState() => _ScalingSliderState();
}

class _ScalingSliderState extends State<ScalingSlider>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  double get _step {
    if (widget.divisions != null && widget.divisions! > 0) {
      return (widget.max - widget.min) / widget.divisions!;
    }
    final range = widget.max - widget.min;
    if (range <= 0) return 1;
    return range >= 10 ? 1 : range / 10;
  }

  String _formatValue(double value) {
    if (widget.semanticValueFormatter != null) {
      return widget.semanticValueFormatter!(value);
    }
    if (widget.divisions != null) {
      return value.round().toString();
    }
    if (value == value.roundToDouble()) {
      return value.toInt().toString();
    }
    return value.toStringAsFixed(1);
  }

  void _bump(double delta) {
    final onChanged = widget.onChanged;
    if (onChanged == null) return;
    final next = (widget.value + delta).clamp(widget.min, widget.max);
    onChanged(next);
  }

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
    final enabled = widget.onChanged != null;
    final current = widget.value.clamp(widget.min, widget.max);
    final increased = (current + _step).clamp(widget.min, widget.max);
    final decreased = (current - _step).clamp(widget.min, widget.max);

    return Semantics(
      slider: true,
      label: widget.semanticLabel,
      identifier: widget.semanticsIdentifier,
      enabled: enabled,
      value: _formatValue(current),
      increasedValue: _formatValue(increased),
      decreasedValue: _formatValue(decreased),
      onIncrease: enabled ? () => _bump(_step) : null,
      onDecrease: enabled ? () => _bump(-_step) : null,
      excludeSemantics: true,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final t = Curves.easeOut.transform(_controller.value);
          final radius =
              widget.idleRadius +
              (widget.activeRadius - widget.idleRadius) * t;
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
              value: current,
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
                if (widget.semanticLabel != null) {
                  SemanticsService.announce(
                    '${widget.semanticLabel}，${_formatValue(v)}',
                    TextDirection.ltr,
                  );
                }
              },
            ),
          );
        },
      ),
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
      final shadowPaint =
          Paint()
            ..color = Colors.black.withValues(alpha: shadowOpacity)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
      canvas.drawCircle(center.translate(0, 1.5), radius, shadowPaint);
    }
    final fill = Paint()..color = sliderTheme.thumbColor ?? Colors.white;
    canvas.drawCircle(center, radius, fill);
  }
}
