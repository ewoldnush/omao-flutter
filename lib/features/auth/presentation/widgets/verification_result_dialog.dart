import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../shared/widgets/omao_dialog.dart';

class VerificationResultDialog extends StatefulWidget {
  const VerificationResultDialog._({
    required this.svgPath,
    required this.iconGradientColors,
    required this.title,
    this.subtitle,
  });

  final String svgPath;
  final List<Color> iconGradientColors;
  final String title;
  final String? subtitle;

  static Future<void> showSuccess(BuildContext context) {
    return showDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder:
          (_) => const VerificationResultDialog._(
            svgPath: AppIcons.success,
            iconGradientColors: [Color(0xFFECF9FD), Color(0xFF533A99)],
            title: '年龄认证通过，欢迎体验',
          ),
    );
  }

  static Future<void> showFailed(BuildContext context) {
    return showDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder:
          (_) => const VerificationResultDialog._(
            svgPath: AppIcons.fail,
            iconGradientColors: [Color(0xFFFDECEC), Color(0xFF993A3A)],
            title: '实名不匹配or信息有误',
          ),
    );
  }

  static Future<void> showUnderage(BuildContext context) {
    return showDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder:
          (_) => const VerificationResultDialog._(
            svgPath: AppIcons.fail,
            iconGradientColors: [Color(0xFFFDECEC), Color(0xFF993A3A)],
            title: '年龄验证不通过',
            subtitle: '很抱歉，根据相关法律法规要求，此功能仅面对成年用户开放。',
          ),
    );
  }

  @override
  State<VerificationResultDialog> createState() =>
      _VerificationResultDialogState();
}

class _VerificationResultDialogState extends State<VerificationResultDialog> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      SemanticsService.announce(widget.title, TextDirection.ltr);
    });
  }

  @override
  Widget build(BuildContext context) {
    return OmaoDialogFrame(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 38, vertical: 38),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(child: _buildIcon()),
            const SizedBox(height: 16),
            Semantics(
              header: true,
              label: widget.title,
              child: ExcludeSemantics(
                child: Text(
                  widget.title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w400,
                    letterSpacing: 1.6,
                    color: Color(0xFF5B5561),
                    decoration: TextDecoration.none,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            if (widget.subtitle != null) ...[
              const SizedBox(height: 8),
              Text(
                widget.subtitle!,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w300,
                  color: Color(0xFF5B5561),
                  height: 1.5,
                  decoration: TextDecoration.none,
                ),
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 24),
            OmaoDialogActionButton(
              label: '确定',
              filled: true,
              semanticsIdentifier: 'auth.verification.result.confirm',
              onTap: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildIcon() {
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: widget.iconGradientColors,
        ),
      ),
      child: Center(
        child: AppIcons.icon(widget.svgPath, size: 16, color: Colors.white),
      ),
    );
  }
}
