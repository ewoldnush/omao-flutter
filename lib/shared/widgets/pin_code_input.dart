import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_colors.dart';

class PinCodeInput extends StatefulWidget {
  const PinCodeInput({
    super.key,
    required this.onCompleted,
    this.length = 6,
    this.itemWidth = 42,
    this.gap = 0,
    this.minItemWidth = 34,
    this.minGap = 6,
  });

  final ValueChanged<String> onCompleted;
  final int length;
  final double itemWidth;
  final double gap;
  final double minItemWidth;
  final double minGap;

  @override
  State<PinCodeInput> createState() => _PinCodeInputState();
}

class _PinCodeInputState extends State<PinCodeInput> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController();
    _focusNode = FocusNode();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => _focusNode.requestFocus(),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final resolvedMetrics = _PinCodeMetrics.resolve(
            availableWidth: constraints.maxWidth,
            length: widget.length,
            preferredItemWidth: widget.itemWidth,
            preferredGap: widget.gap,
            minItemWidth: widget.minItemWidth,
            minGap: widget.minGap,
          );

          return Stack(
            children: [
              Center(
                child: SizedBox(
                  width: resolvedMetrics.totalWidth,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.start,
                    children: List.generate(widget.length, (index) {
                      final hasValue = index < _controller.text.length;
                      final char = hasValue ? _controller.text[index] : '';
                      return Padding(
                        padding: EdgeInsets.only(
                          right:
                              index == widget.length - 1
                                  ? 0
                                  : resolvedMetrics.gap,
                        ),
                        child: SizedBox(
                          width: resolvedMetrics.itemWidth,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                height: 42,
                                child: Center(
                                  child: Text(
                                    char,
                                    style: TextStyle(
                                      fontSize: 26,
                                      fontWeight: FontWeight.w500,
                                      color:
                                          hasValue
                                              ? const Color(0xFF2D2A36)
                                              : AppColors.textPrimary,
                                    ),
                                  ),
                                ),
                              ),
                              Container(
                                height: 1.8,
                                color:
                                    hasValue
                                        ? const Color(0xFF65606F)
                                        : const Color(0xFF8E889E),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                  ),
                ),
              ),
              Positioned.fill(
                child: Opacity(
                  opacity: 0,
                  child: TextField(
                    controller: _controller,
                    focusNode: _focusNode,
                    keyboardType: TextInputType.number,
                    showCursor: false,
                    enableInteractiveSelection: false,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(widget.length),
                    ],
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      counterText: '',
                    ),
                    onChanged: (value) {
                      setState(() {});
                      if (value.length == widget.length) {
                        widget.onCompleted(value);
                      }
                    },
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _PinCodeMetrics {
  const _PinCodeMetrics({
    required this.length,
    required this.itemWidth,
    required this.gap,
  });

  final int length;
  final double itemWidth;
  final double gap;

  double get totalWidth => itemWidth * length + gap * (length - 1);

  static _PinCodeMetrics resolve({
    required double availableWidth,
    required int length,
    required double preferredItemWidth,
    required double preferredGap,
    required double minItemWidth,
    required double minGap,
  }) {
    if (!availableWidth.isFinite || availableWidth <= 0) {
      return _PinCodeMetrics(
        length: length,
        itemWidth: preferredItemWidth,
        gap: preferredGap,
      );
    }

    final slotCount = math.max(1, length);
    final gapCount = math.max(0, length - 1);
    var resolvedGap = preferredGap;
    var resolvedItemWidth = preferredItemWidth;

    final widthAtPreferredGap =
        (availableWidth - preferredGap * gapCount) / slotCount;
    if (widthAtPreferredGap >= preferredItemWidth) {
      return _PinCodeMetrics(
        length: length,
        itemWidth: preferredItemWidth,
        gap: preferredGap,
      );
    }

    resolvedItemWidth = math.max(minItemWidth, widthAtPreferredGap);

    if (gapCount > 0 && resolvedItemWidth == minItemWidth) {
      final maxGapAtMinWidth =
          (availableWidth - minItemWidth * slotCount) / gapCount;
      if (maxGapAtMinWidth >= minGap) {
        resolvedGap = math.min(preferredGap, maxGapAtMinWidth);
      } else {
        resolvedGap = math.max(0, maxGapAtMinWidth);
        resolvedItemWidth =
            (availableWidth - resolvedGap * gapCount) / slotCount;
      }
    }

    return _PinCodeMetrics(
      length: length,
      itemWidth: resolvedItemWidth,
      gap: resolvedGap,
    );
  }
}
