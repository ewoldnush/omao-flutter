import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_icons.dart';
import '../../domain/models/avatar_preset.dart';

class AvatarPickerSheet extends StatefulWidget {
  const AvatarPickerSheet({
    super.key,
    this.onPresetSelected,
    this.onCameraSelected,
    this.onGallerySelected,
  });

  final ValueChanged<AvatarPreset>? onPresetSelected;
  final VoidCallback? onCameraSelected;
  final VoidCallback? onGallerySelected;

  @override
  State<AvatarPickerSheet> createState() => _AvatarPickerSheetState();
}

class _AvatarPickerSheetState extends State<AvatarPickerSheet> {
  static const _title = '选择头像';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      SemanticsService.announce(_title, TextDirection.ltr);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            header: true,
            label: _title,
            child: const SizedBox.shrink(),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Semantics(
                button: true,
                label: '取消',
                identifier: 'profile.avatar-picker.cancel',
                child: ExcludeSemantics(
                  child: GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
                    child: const Text(
                      '取消',
                      style: TextStyle(
                        fontSize: 14,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Semantics(
            button: true,
            label: '相册',
            identifier: 'profile.avatar-picker.gallery',
            child: ExcludeSemantics(
              child: ListTile(
                leading: AppIcons.icon(AppIcons.album, size: 24),
                title: const Text('相册'),
                onTap: () {
                  Navigator.of(context).pop();
                  widget.onGallerySelected?.call();
                },
              ),
            ),
          ),
          Semantics(
            button: true,
            label: '相机',
            identifier: 'profile.avatar-picker.camera',
            child: ExcludeSemantics(
              child: ListTile(
                leading: AppIcons.icon(AppIcons.camera, size: 24),
                title: const Text('相机'),
                onTap: () {
                  Navigator.of(context).pop();
                  widget.onCameraSelected?.call();
                },
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
