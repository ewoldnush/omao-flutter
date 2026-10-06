import 'package:flutter/material.dart';

import '../../core/theme/app_icons.dart';
import 'omao_back_button.dart';

/// Standard application top bar.
///
/// The component owns the common AppBar geometry while allowing pages to
/// provide a custom title widget (for example a marquee player title), a
/// custom leading widget, and trailing actions.
///
/// Regular titles use [titleFontSize] (18px by default). A font size explicitly
/// provided through [titleTextStyle] takes precedence over [titleFontSize].
/// Titles default to black unless [titleTextStyle] or [foregroundColor]
/// provides an explicit color.
///
/// Set [primary] to false when placing the bar inside a page layout instead of
/// assigning it to [Scaffold.appBar]. The page can then reserve the system
/// status-bar area with [SafeArea] and keep the bar and body in one Column.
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
    this.titleFontSize = 18,
    this.backgroundColor = Colors.transparent,
    this.foregroundColor,
    this.titleTextStyle,
    this.elevation = 0,
    this.scrolledUnderElevation = 0,
    this.centerTitle = true,
    this.primary = true,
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
  final double titleFontSize;
  final Color backgroundColor;
  final Color? foregroundColor;
  final TextStyle? titleTextStyle;
  final double elevation;
  final double scrolledUnderElevation;
  final bool centerTitle;
  final bool primary;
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

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth =
            constraints.hasBoundedWidth
                ? constraints.maxWidth
                : double.infinity;
        return ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: titleHorizontalPadding),
            child: content,
          ),
        );
      },
    );
  }

  Widget _withTopPadding(Widget child) {
    if (topPadding == 0) return child;
    return Padding(padding: EdgeInsets.only(top: topPadding), child: child);
  }

  TextStyle _resolvedTitleTextStyle(BuildContext context) {
    final theme = Theme.of(context);
    final themeTitleStyle =
        theme.appBarTheme.titleTextStyle ?? theme.textTheme.titleLarge;
    final mergedStyle = (themeTitleStyle ?? const TextStyle()).merge(
      titleTextStyle,
    );
    return mergedStyle.copyWith(
      fontSize: titleTextStyle?.fontSize ?? titleFontSize,
      color: titleTextStyle?.color ?? foregroundColor ?? Colors.black,
    );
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
      titleTextStyle: _resolvedTitleTextStyle(context),
      elevation: elevation,
      scrolledUnderElevation: scrolledUnderElevation,
      centerTitle: centerTitle,
      primary: primary,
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
