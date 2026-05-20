import 'package:flutter/material.dart';

class VerticalDotsIcon extends StatelessWidget {
  const VerticalDotsIcon({
    super.key,
    this.color = Colors.white,
    this.dotSize = 4,
    this.spacing = 3,
  });

  final Color color;
  final double dotSize;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: dotSize,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Dot(size: dotSize, color: color),
          SizedBox(height: spacing),
          _Dot(size: dotSize, color: color),
          SizedBox(height: spacing),
          _Dot(size: dotSize, color: color),
        ],
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}
