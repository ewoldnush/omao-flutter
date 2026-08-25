import 'package:flutter/material.dart';

import '../../controller_assets.dart';

class EditWaveformsChannelTabs extends StatelessWidget {
  const EditWaveformsChannelTabs({
    required this.selectedIndex,
    required this.onChanged,
    super.key,
  });

  final int selectedIndex;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        children: [
          Expanded(
            child: _ChannelTabButton(
              label: '摇摆波形',
              iconAsset: ControllerAssets.swingTag,
              selected: selectedIndex == 0,
              semanticsIdentifier: 'controller.waveform.channel.swing',
              onTap: () => onChanged(0),
            ),
          ),
          Expanded(
            child: _ChannelTabButton(
              label: '震动波形',
              iconAsset: ControllerAssets.vibratingTag,
              selected: selectedIndex == 1,
              semanticsIdentifier: 'controller.waveform.channel.vibration',
              onTap: () => onChanged(1),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChannelTabButton extends StatelessWidget {
  const _ChannelTabButton({
    required this.label,
    required this.iconAsset,
    required this.selected,
    required this.onTap,
    this.semanticsIdentifier,
  });

  final String label;
  final String iconAsset;
  final bool selected;
  final VoidCallback onTap;
  final String? semanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      selected: selected,
      identifier: semanticsIdentifier,
      onTap: onTap,
      child: ExcludeSemantics(
        child: Material(
          color: selected ? ControllerAssets.accent : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: onTap,
            child: SizedBox(
              height: 40,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Image.asset(
                    iconAsset,
                    width: 22,
                    height: 22,
                    fit: BoxFit.contain,
                    color: Colors.white,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
