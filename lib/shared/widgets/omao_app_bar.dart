import 'package:flutter/material.dart';

import '../../core/theme/app_icons.dart';
import 'omao_back_button.dart';

/// Standard application top bar.
///
/// The component owns the common AppBar geometry while allowing pages to
/// provide a custom title widget (for example a marquee player title), a
/// custom leading widget, and trailing actions.
class OmaoAppBar extends StatelessWidget implements PreferredSizeWidget {
  const OmaoAppBar({
    super.key,
    this.title,
    this.titleWidget,
    this.leading,
    this.actions = const <Widget>[],
    this.backStyle = OmaoBackStyle.dark,
    this.showBackButton = true,
    this.onBack,
    this.toolbarHeight = 56,
    this.topPadding = 0,
    this.leadingLeft = 20,
    this.leadingWidth,
    this.backButtonSize = 40,
    this.titleHorizontalPadding = 8,
    this.backgroundColor = Colors.transparent,
    this.foregroundColor,
    this.titleTextStyle,
    this.elevation = 0,
    this.scrolledUnderElevation = 0,
    this.centerTitle = true,
    this.semanticLabel,
    this.semanticsIdentifier,
  }) : assert(
         title == null || titleWidget == null,
         'Provide either title or titleWidget, not both.',
       );

  final String? title;
  final Widget? titleWidget;
  final Widget? leading;
  final List<Widget> actions;
  final OmaoBackStyle backStyle;
  final bool showBackButton;
  final VoidCallback? onBack;
  final double toolbarHeight;
  final double topPadding;
  final double leadingLeft;
  final double? leadingWidth;
  final double backButtonSize;
  final double titleHorizontalPadding;
  final Color backgroundColor;
  final Color? foregroundColor;
  final TextStyle? titleTextStyle;
  final double elevation;
  final double scrolledUnderElevation;
  final bool centerTitle;
  final String? semanticLabel;
  final String? semanticsIdentifier;

  @override
  Size get preferredSize => Size.fromHeight(toolbarHeight + topPadding);

  String get _backAsset {
    return switch (backStyle) {
      OmaoBackStyle.dark => AppIcons.backButtonDark,
      OmaoBackStyle.white => AppIcons.backButtonWhite,
    };
  }

  Widget? get _leading {
    if (leading != null) return leading;
    if (!showBackButton) return null;

    return OmaoBackButton(
      assetPath: _backAsset,
      size: backButtonSize,
      onTap: onBack,
      semanticLabel: semanticLabel ?? '返回',
      semanticsIdentifier: semanticsIdentifier ?? 'common.back',
    );
  }

  Widget? get _title {
    final content = titleWidget ?? (title == null ? null : Text(title!));
    if (content == null) return null;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: titleHorizontalPadding),
      child: content,
    );
  }

  Widget _withTopPadding(Widget child) {
    if (topPadding == 0) return child;
    return Padding(padding: EdgeInsets.only(top: topPadding), child: child);
  }

  @override
  Widget build(BuildContext context) {
    final resolvedLeading = _leading;
    final resolvedLeadingWidth =
        leadingWidth ??
        (resolvedLeading == null ? null : leadingLeft + backButtonSize);

    return AppBar(
      automaticallyImplyLeading: false,
      backgroundColor: backgroundColor,
      foregroundColor: foregroundColor,
      titleTextStyle: titleTextStyle,
      elevation: elevation,
      scrolledUnderElevation: scrolledUnderElevation,
      centerTitle: centerTitle,
      toolbarHeight: toolbarHeight + topPadding,
      titleSpacing: 0,
      leadingWidth: resolvedLeadingWidth,
      leading:
          resolvedLeading == null
              ? null
              : _withTopPadding(
                Padding(
                  padding: EdgeInsets.only(left: leadingLeft),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: resolvedLeading,
                  ),
                ),
              ),
      title: _title == null ? null : _withTopPadding(_title!),
      actions:
          actions.isEmpty
              ? null
              : [for (final action in actions) _withTopPadding(action)],
    );
  }
}

enum OmaoBackStyle { dark, white }
