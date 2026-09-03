import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../shared/widgets/omao_back_button.dart';
import '../../../../shared/widgets/pressable_scale.dart';

class AuthPalette {
  AuthPalette._();

  static const title = Color(0xFF252036);
  static const body = Color(0xFF5E5870);
  static const hint = Color(0xFFA7A1BD);
  static const line = Color(0xFFC6C1D7);
  static const underline = line;
  static const link = Color(0xFF7761C8);
  static const action = link;
  static const actionDark = Color(0xFF5737B7);
  static const buttonTop = Color(0xFF8B6ED6);
  static const buttonBottom = Color(0xFF5D3ABC);
  static const buttonDisabledTop = Color(0xFFD7CCEA);
  static const buttonDisabledBottom = Color(0xFFC7BBDD);
  static const pageTop = Color(0xFFE2E0EE);
  static const pageBottom = Color(0xFFF2F0FA);
  static const heroTop = Color(0xFF7E7AA4);
  static const heroMid = Color(0xFFC3BEDD);
  static const heroBottom = Color(0xFFF3F1FA);
}

class AuthFonts {
  AuthFonts._();

  static String get chinese =>
      defaultTargetPlatform == TargetPlatform.iOS
          ? 'PingFang SC'
          : 'SourceHanSansCN';
  static const english = 'Alegreya Sans';

  static const _chineseFallback = [
    'PingFang HK',
    'PingFang TC',
    'SourceHanSansCN',
    'Source Han Sans SC',
    'Noto Sans SC',
    'sans-serif',
  ];

  static const _englishFallback = [
    'AlegreyaSans',
    'Avenir Next',
    'Avenir',
    'Helvetica Neue',
    'sans-serif',
  ];

  static TextStyle chineseTextStyle({
    double? fontSize,
    double? height,
    FontWeight? fontWeight,
    Color? color,
    double? letterSpacing,
    FontStyle? fontStyle,
    List<Shadow>? shadows,
  }) {
    return TextStyle(
      fontFamily: chinese,
      fontFamilyFallback: _chineseFallback,
      fontSize: fontSize,
      height: height,
      fontWeight: fontWeight,
      color: color,
      letterSpacing: letterSpacing,
      fontStyle: fontStyle,
      shadows: shadows,
    );
  }

  static TextStyle englishTextStyle({
    double? fontSize,
    double? height,
    FontWeight? fontWeight,
    Color? color,
    double? letterSpacing,
    FontStyle? fontStyle,
    List<Shadow>? shadows,
  }) {
    return TextStyle(
      fontFamily: english,
      fontFamilyFallback: [..._englishFallback, ..._chineseFallback],
      fontSize: fontSize,
      height: height,
      fontWeight: fontWeight,
      color: color,
      letterSpacing: letterSpacing,
      fontStyle: fontStyle,
      shadows: shadows,
    );
  }

  static TextStyle styleForText(
    String text, {
    double? fontSize,
    double? height,
    FontWeight? fontWeight,
    Color? color,
    double? letterSpacing,
    FontStyle? fontStyle,
    List<Shadow>? shadows,
  }) {
    final hasLatin = RegExp(r'[A-Za-z]').hasMatch(text);
    final hasChinese = RegExp(r'[\u3400-\u9FFF]').hasMatch(text);

    if (hasLatin && !hasChinese) {
      return englishTextStyle(
        fontSize: fontSize,
        height: height,
        fontWeight: fontWeight,
        color: color,
        letterSpacing: letterSpacing,
        fontStyle: fontStyle,
        shadows: shadows,
      );
    }

    return chineseTextStyle(
      fontSize: fontSize,
      height: height,
      fontWeight: fontWeight,
      color: color,
      letterSpacing: letterSpacing,
      fontStyle: fontStyle,
      shadows: shadows,
    );
  }
}

class AuthBackground extends StatelessWidget {
  const AuthBackground({
    super.key,
    required this.child,
    this.heroMode = false,
    this.showWatermark = false,
  });

  final Widget child;
  final bool heroMode;
  final bool showWatermark;

  static const _backgroundAsset = 'assets/figma/home/home_bg.png';

  @override
  Widget build(BuildContext context) {
    if (!heroMode) {
      return DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [AuthPalette.pageTop, AuthPalette.pageBottom],
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const Positioned(
              left: -88,
              right: -88,
              bottom: 14,
              height: 208,
              child: IgnorePointer(child: _WaveGlow(opacity: 0.2)),
            ),
            child,
          ],
        ),
      );
    }

    return ColoredBox(
      color: const Color(0xFF8A82AE),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const Positioned.fill(
            child: Image(
              image: AssetImage(_backgroundAsset),
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              filterQuality: FilterQuality.high,
            ),
          ),
          Positioned(
            top: heroMode ? -42 : -24,
            left: -36,
            right: -36,
            height: heroMode ? 240 : 180,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment.topCenter,
                    radius: 1.12,
                    colors: [
                      Colors.white.withValues(alpha: 0.18),
                      Colors.white.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const Positioned(
            left: -80,
            right: -80,
            bottom: -6,
            height: 250,
            child: IgnorePointer(child: _WaveGlow(opacity: 0.3)),
          ),
          if (showWatermark)
            Positioned(
              right: -16,
              top: 122,
              child: IgnorePointer(
                child: Opacity(
                  opacity: 0.55,
                  child: Image.asset(
                    'assets/figma/auth/omao_watermark.png',
                    width: 72,
                    height: 190,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            ),
          child,
        ],
      ),
    );
  }
}

class AuthBackButton extends StatelessWidget {
  const AuthBackButton({super.key, this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return OmaoBackButton(onTap: onTap);
  }
}

class AuthPageTitle extends StatelessWidget {
  const AuthPageTitle({
    super.key,
    required this.title,
    required this.subtitle,
    this.titleColor = AuthPalette.title,
    this.subtitleColor = AuthPalette.hint,
  });

  final String title;
  final String subtitle;
  final Color titleColor;
  final Color subtitleColor;

  @override
  Widget build(BuildContext context) {
    return AuthTitleBlock(
      title: title,
      subtitle: subtitle,
      titleColor: titleColor,
      subtitleColor: subtitleColor,
    );
  }
}

class AuthFrostedCard extends StatelessWidget {
  const AuthFrostedCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(28, 34, 28, 28),
  });

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(34),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.52),
            borderRadius: BorderRadius.circular(34),
            border: Border.all(color: Colors.white.withValues(alpha: 0.42)),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF7A6AAE).withValues(alpha: 0.12),
                blurRadius: 36,
                offset: const Offset(0, 16),
              ),
            ],
          ),
          padding: padding,
          child: child,
        ),
      ),
    );
  }
}

class AuthTitleBlock extends StatelessWidget {
  const AuthTitleBlock({
    super.key,
    required this.title,
    required this.subtitle,
    this.titleColor = AuthPalette.title,
    this.subtitleColor = AuthPalette.hint,
  });

  final String title;
  final String subtitle;
  final Color titleColor;
  final Color subtitleColor;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: AuthFonts.chineseTextStyle(
            fontSize: 22,
            height: 1.1,
            fontWeight: FontWeight.w500,
            color: titleColor,
          ),
        ),
        if (subtitle.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: TextStyle(
              fontFamily: 'Dancing Script',
              fontFamilyFallback: const [
                'Alegreya Sans',
                'Segoe Script',
                'cursive',
              ],
              fontSize: 15,
              height: 1.05,
              color: subtitleColor.withValues(alpha: 0.45),
              fontWeight: FontWeight.w400,
              letterSpacing: 0.6,
            ),
          ),
        ],
      ],
    );
  }
}

class AuthUnderlineField extends StatelessWidget {
  const AuthUnderlineField({
    super.key,
    this.label,
    required this.controller,
    required this.hintText,
    this.leadingText,
    this.trailing,
    this.keyboardType,
    this.inputFormatters,
    this.obscureText = false,
    this.onChanged,
    this.textStyle,
    this.semanticLabel,
    this.semanticsIdentifier,
  });

  final String? label;
  final TextEditingController controller;
  final String hintText;
  final String? leadingText;
  final Widget? trailing;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final bool obscureText;
  final ValueChanged<String>? onChanged;
  final TextStyle? textStyle;
  final String? semanticLabel;
  final String? semanticsIdentifier;

  String get _resolvedSemanticLabel {
    if (semanticLabel != null) return semanticLabel!;
    if (label != null) return label!;
    if (obscureText) return '密码';
    return hintText;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (label != null) ...[
          ExcludeSemantics(
            child: Text(
              label!,
              style: AuthFonts.chineseTextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: AuthPalette.body,
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        Container(
          padding: const EdgeInsets.only(bottom: 10),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: AuthPalette.line)),
          ),
          child: Row(
            children: [
              if (leadingText != null)
                ExcludeSemantics(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Text(
                      leadingText!,
                      style: AuthFonts.styleForText(
                        leadingText!,
                        fontSize: 16,
                        color: AuthPalette.title,
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: Semantics(
                  textField: true,
                  label: _resolvedSemanticLabel,
                  identifier: semanticsIdentifier,
                  obscured: obscureText,
                  excludeSemantics: true,
                  child: TextField(
                    controller: controller,
                    keyboardType: keyboardType,
                    inputFormatters: inputFormatters,
                    obscureText: obscureText,
                    cursorColor: AuthPalette.link,
                    style:
                        textStyle ??
                        AuthFonts.englishTextStyle(
                          fontSize: 16,
                          color: AuthPalette.title,
                        ),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: hintText,
                      hintStyle: AuthFonts.chineseTextStyle(
                        fontSize: 16,
                        color: AuthPalette.hint,
                      ),
                      contentPadding: EdgeInsets.zero,
                      border: InputBorder.none,
                    ),
                    onChanged: onChanged,
                  ),
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 8), trailing!],
            ],
          ),
        ),
      ],
    );
  }
}

class AuthPrimaryButton extends StatelessWidget {
  const AuthPrimaryButton({
    super.key,
    required this.label,
    required this.onTap,
    this.enabled = true,
    this.loading = false,
    this.semanticLabel,
    this.semanticsIdentifier,
  });

  final String label;
  final VoidCallback? onTap;
  final bool enabled;
  final bool loading;
  final String? semanticLabel;
  final String? semanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    final canTap = enabled && !loading && onTap != null;
    final effectiveLabel =
        loading ? '${semanticLabel ?? label}，加载中' : (semanticLabel ?? label);

    return Semantics(
      button: true,
      label: effectiveLabel,
      identifier: semanticsIdentifier,
      enabled: canTap,
      onTap: canTap ? onTap : null,
      child: ExcludeSemantics(
        child: PressableScale(
          onTap: canTap ? onTap : null,
          enabled: canTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            height: 52,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: const Alignment(-0.05, -1.0),
                end: const Alignment(0.05, 1.0),
                colors:
                    canTap
                        ? const [Color(0xFF8B6ED6), Color(0xFF543A99)]
                        : const [
                          AuthPalette.buttonDisabledTop,
                          AuthPalette.buttonDisabledBottom,
                        ],
              ),
              borderRadius: BorderRadius.circular(35),
              boxShadow:
                  canTap
                      ? [
                        BoxShadow(
                          color: const Color(
                            0xFF7B5EDB,
                          ).withValues(alpha: 0.3),
                          blurRadius: 24,
                          offset: const Offset(0, 10),
                        ),
                      ]
                      : null,
            ),
            alignment: Alignment.center,
            child:
                loading
                    ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: Colors.white,
                      ),
                    )
                    : Text(
                      label,
                      style: AuthFonts.chineseTextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        color: Colors.white,
                      ),
                    ),
          ),
        ),
      ),
    );
  }
}

class AuthClearButton extends StatelessWidget {
  const AuthClearButton({
    super.key,
    required this.onTap,
    this.semanticLabel = '清除',
    this.semanticsIdentifier,
  });

  final VoidCallback onTap;
  final String semanticLabel;
  final String? semanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      identifier: semanticsIdentifier,
      onTap: onTap,
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: const Color(0xFF9893A6).withValues(alpha: 0.9),
              shape: BoxShape.circle,
            ),
            child: AppIcons.icon(AppIcons.close2, size: 12, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

class AuthAgreementRow extends StatelessWidget {
  const AuthAgreementRow({
    super.key,
    required this.agreed,
    required this.onToggle,
    required this.onUserAgreementTap,
    required this.onPrivacyTap,
  });

  /// 勾选热区边长（不改变视觉圆点）。
  static const double _checkboxHitSize = 48;
  static const double _checkboxVisualSize = 14;

  final bool agreed;
  final VoidCallback onToggle;
  final VoidCallback onUserAgreementTap;
  final VoidCallback onPrivacyTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Semantics(
          button: true,
          checked: agreed,
          label: agreed ? '已同意用户协议与隐私政策' : '同意用户协议与隐私政策',
          identifier: 'auth.agreement.toggle',
          onTap: onToggle,
          child: ExcludeSemantics(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onToggle,
              child: SizedBox(
                width: _checkboxHitSize,
                height: _checkboxHitSize,
                child: Center(
                  child: Container(
                    width: _checkboxVisualSize,
                    height: _checkboxVisualSize,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: agreed ? AuthPalette.link : AuthPalette.hint,
                        width: 1,
                      ),
                      color: agreed ? AuthPalette.link : Colors.transparent,
                    ),
                    child:
                        agreed
                            ? const Center(
                              child: Icon(
                                Icons.check_rounded,
                                size: 11,
                                color: Colors.white,
                              ),
                            )
                            : null,
                  ),
                ),
              ),
            ),
          ),
        ),
        Text.rich(
          TextSpan(
            style: TextStyle(
              fontSize: 10.5,
              color: AuthPalette.body,
              fontFamily: AuthFonts.chinese,
            ),
            children: [
              const TextSpan(text: '我已阅读并同意'),
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Semantics(
                  button: true,
                  label: '用户协议',
                  identifier: 'auth.agreement.user',
                  onTap: onUserAgreementTap,
                  child: ExcludeSemantics(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onUserAgreementTap,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 2,
                          vertical: 10,
                        ),
                        child: Text(
                          '《用户协议》',
                          style: AuthFonts.chineseTextStyle(
                            fontSize: 10.5,
                            color: AuthPalette.link,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const TextSpan(text: '和'),
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Semantics(
                  button: true,
                  label: '隐私政策',
                  identifier: 'auth.agreement.privacy',
                  onTap: onPrivacyTap,
                  child: ExcludeSemantics(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onPrivacyTap,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 2,
                          vertical: 10,
                        ),
                        child: Text(
                          '《隐私政策》',
                          style: AuthFonts.chineseTextStyle(
                            fontSize: 10.5,
                            color: AuthPalette.link,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class AuthGhostLink extends StatelessWidget {
  const AuthGhostLink({
    super.key,
    required this.label,
    required this.onTap,
    this.trailingIcon,
  });

  final String label;
  final VoidCallback onTap;
  final Widget? trailingIcon;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      onTap: onTap,
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: onTap,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: AuthFonts.styleForText(
                  label,
                  fontSize: 13,
                  fontWeight: FontWeight.w400,
                  color: AuthPalette.link,
                ),
              ),
              if (trailingIcon != null) ...[
                const SizedBox(width: 4),
                trailingIcon!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _WaveGlow extends StatelessWidget {
  const _WaveGlow({required this.opacity});

  final double opacity;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(200),
        gradient: RadialGradient(
          center: const Alignment(0, 0.3),
          radius: 1.2,
          colors: [
            Colors.white.withValues(alpha: opacity),
            Colors.white.withValues(alpha: 0),
          ],
        ),
      ),
    );
  }
}
