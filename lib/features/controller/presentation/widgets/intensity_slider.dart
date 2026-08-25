import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/scaling_slider.dart';

class IntensitySlider extends StatelessWidget {
  final String label;
  final int value;
  final bool enabled;
  final ValueChanged<int> onChanged;

  const IntensitySlider({
    super.key,
    required this.label,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 40,
          child: ExcludeSemantics(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: enabled ? AppColors.textPrimary : AppColors.textHint,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: SliderTheme(
            data: SliderThemeData(
              activeTrackColor:
                  enabled ? AppColors.primary : AppColors.textHint,
              inactiveTrackColor: Colors.grey.shade200,
              thumbColor: enabled ? AppColors.primary : AppColors.textHint,
              overlayColor: AppColors.primary.withValues(alpha: 0.1),
              trackHeight: 4,
            ),
            child: ScalingSlider(
              value: value.toDouble(),
              min: 0,
              max: 100,
              semanticLabel: label,
              semanticValueFormatter: (v) => v.round().toString(),
              onChanged: enabled ? (v) => onChanged(v.round()) : null,
            ),
          ),
        ),
        ExcludeSemantics(
          child: SizedBox(
            width: 36,
            child: Text(
              '$value',
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: enabled ? AppColors.textPrimary : AppColors.textHint,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
