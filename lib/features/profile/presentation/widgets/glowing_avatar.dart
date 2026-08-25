import 'dart:io';

import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_icons.dart';

class GlowingAvatar extends StatelessWidget {
  const GlowingAvatar({
    super.key,
    this.imageUrl,
    this.size = 72,
    this.onTap,
    this.semanticLabel,
    this.semanticsIdentifier,
  });

  final String? imageUrl;
  final double size;
  final VoidCallback? onTap;

  /// 读屏标签；[onTap] 非空时建议提供中文动作名。
  final String? semanticLabel;

  /// Patrol / E2E 锚点。
  final String? semanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    final content = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [
            AppColors.primary.withValues(alpha: 0.3),
            AppColors.primary.withValues(alpha: 0.1),
            Colors.transparent,
          ],
          stops: const [0.6, 0.8, 1.0],
        ),
      ),
      child: Center(
        child: Container(
          width: size * 0.85,
          height: size * 0.85,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: AppColors.primary.withValues(alpha: 0.2),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.4),
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF33294F).withValues(alpha: 0.28),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
              BoxShadow(
                color: Colors.white.withValues(alpha: 0.16),
                blurRadius: 10,
                offset: const Offset(0, -2),
              ),
            ],
          ),
          child:
              imageUrl != null
                  ? ClipOval(child: _buildAvatarImage(imageUrl!))
                  : _defaultIcon(),
        ),
      ),
    );

    final tappable = GestureDetector(onTap: onTap, child: content);

    if (onTap == null) {
      return tappable;
    }

    return Semantics(
      button: true,
      label: semanticLabel ?? '头像',
      identifier: semanticsIdentifier,
      enabled: true,
      child: ExcludeSemantics(child: tappable),
    );
  }

  Widget _defaultIcon() {
    return AppIcons.icon(
      AppIcons.user,
      size: size * 0.4,
      color: Colors.white.withValues(alpha: 0.8),
    );
  }

  Widget _buildAvatarImage(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return _defaultIcon();

    final localPath = _resolveLocalPath(value);
    if (localPath != null) {
      return Image.file(
        File(localPath),
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _defaultIcon(),
      );
    }

    return Image.network(
      value,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => _defaultIcon(),
    );
  }

  String? _resolveLocalPath(String value) {
    if (value.startsWith('file://')) {
      final uri = Uri.tryParse(value);
      if (uri == null) return null;
      return uri.toFilePath();
    }

    if (value.startsWith('http://') || value.startsWith('https://')) {
      return null;
    }

    final file = File(value);
    return file.existsSync() ? file.path : null;
  }
}
