import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/router/route_names.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../profile/application/providers/profile_providers.dart';

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  static const _designWidth = 393.0;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(profileNotifierProvider).valueOrNull;

    return DecoratedBox(
      decoration: const BoxDecoration(color: AppColors.background),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const _HomeBackdrop(),
          LayoutBuilder(
            builder: (context, constraints) {
              final contentWidth = math.min(_designWidth, constraints.maxWidth);
              final scale = contentWidth / _designWidth;

              return Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: contentWidth,
                  height: constraints.maxHeight,
                  child: Stack(
                    children: [
                      Positioned(
                        left: (contentWidth - 328 * scale) / 2,
                        top: 75,
                        child: SizedBox(
                          width: 328 * scale,
                          height: 40,
                          child: Stack(
                            children: [
                              Positioned(
                                left: 0,
                                top: (40 - 13) / 2,
                                child: SvgPicture.asset(
                                  _HomeAssets.title,
                                  width: 147,
                                  height: 13,
                                  fit: BoxFit.fill,
                                ),
                              ),
                              Positioned(
                                right: 0,
                                top: 0,
                                child: _AvatarButton(
                                  imageUrl: profile?.avatarUrl,
                                  size: 40,
                                  semanticLabel: '编辑个人资料',
                                  semanticsIdentifier: 'home.avatar',
                                  onTap:
                                      () => context.pushNamed(
                                        RouteNames.profileEdit,
                                      ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Positioned(
                        left: 30 * scale,
                        top: constraints.maxHeight / 2 - 12 - 240,
                        child: _HomeEntranceCard(
                          scale: scale,
                          cardAsset: _HomeAssets.controllerCard,
                          cardHeight: 240,
                          semanticLabel: '设备控制',
                          semanticsIdentifier: 'home.menu.controller',
                          onTap: () => context.pushNamed(RouteNames.controller),
                          children: [
                            Positioned(
                              top: 20,
                              left: (333 * scale - 263) / 2,
                              width: 263,
                              height: 43,
                              child: SvgPicture.asset(
                                _HomeAssets.controllerOrnament,
                                fit: BoxFit.fill,
                              ),
                            ),
                            Positioned(
                              top: (240 - 198) / 2 + 28,
                              right: -25,
                              width: 198,
                              height: 198,
                              child: SvgPicture.asset(
                                _HomeAssets.controllerIcon,
                                fit: BoxFit.contain,
                              ),
                            ),
                            Positioned(
                              left: (333 * scale - 285 * scale) / 2,
                              top: (240 - 158) / 2,
                              width: 285 * scale,
                              height: 158,
                              child: const _ControllerEntryText(),
                            ),
                          ],
                        ),
                      ),
                      Positioned(
                        left: 30 * scale,
                        top: constraints.maxHeight / 2 + 12,
                        child: _HomeEntranceCard(
                          scale: scale,
                          cardAsset: _HomeAssets.explorationCard,
                          cardHeight: 140,
                          semanticLabel: '体感探索',
                          semanticsIdentifier: 'home.menu.exploration',
                          onTap:
                              () => context.pushNamed(
                                RouteNames.sensoryExploration,
                              ),
                          children: [
                            Positioned(
                              top: 10,
                              left: (333 * scale - 189) / 2 + 28,
                              width: 189,
                              height: 28,
                              child: SvgPicture.asset(
                                _HomeAssets.explorationOrnament,
                                fit: BoxFit.fill,
                              ),
                            ),
                            Positioned(
                              top: (140 - 165) / 2 + 14,
                              left: -20,
                              width: 196,
                              height: 165,
                              child: SvgPicture.asset(
                                _HomeAssets.explorationIcon,
                                fit: BoxFit.contain,
                              ),
                            ),
                            Positioned(
                              left: (333 * scale - 285 * scale) / 2,
                              top: 0,
                              width: 285 * scale,
                              height: 140,
                              child: const _ExplorationEntryText(),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _HomeAssets {
  const _HomeAssets._();

  static const background = 'assets/figma/background/home_bg.png';
  static const title = 'assets/figma/home/title_omao_with_you.svg';
  static const avatarFallback = 'assets/figma/home/avatar_fallback.png';
  static const controllerCard =
      'assets/figma/home/card_controller_entrance.svg';
  static const controllerOrnament =
      'assets/figma/home/card_ornament_controller.svg';
  static const controllerIcon =
      'assets/figma/home/icon_controller_entrance.svg';
  static const explorationCard = 'assets/figma/home/card_link_entrance.svg';
  static const explorationOrnament = 'assets/figma/home/card_ornament_link.svg';
  static const explorationIcon = 'assets/figma/home/icon_link_entrance.svg';
  static const arrow = 'assets/figma/home/icon_entrance.svg';
}

class _HomeBackdrop extends StatelessWidget {
  const _HomeBackdrop();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final screenWidth = constraints.maxWidth;
        final scale = screenWidth / HomePage._designWidth;
        final backgroundHeight = math.max(
          874 * scale,
          constraints.maxHeight + 24 * scale,
        );
        final overlayHeight = math.max(
          857 * scale,
          constraints.maxHeight + 2 * scale,
        );

        return Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: AppColors.background),
            Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: -48 * scale,
                  top: -10 * scale,
                  width: 490 * scale,
                  height: backgroundHeight,
                  child: Image.asset(
                    _HomeAssets.background,
                    fit: BoxFit.cover,
                    alignment: Alignment.topCenter,
                  ),
                ),
                Positioned(
                  left: 0,
                  top: -1 * scale,
                  width: screenWidth,
                  height: overlayHeight,
                  child: ClipRect(
                    child: BackdropFilter(
                      filter: ui.ImageFilter.blur(
                        sigmaX: 0.5 * scale,
                        sigmaY: 0.5 * scale,
                      ),
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Color(0x5C28307C), Color(0x5CE7EAFF)],
                            stops: [0.10659, 0.69387],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _AvatarButton extends StatelessWidget {
  const _AvatarButton({
    required this.imageUrl,
    required this.size,
    required this.onTap,
    required this.semanticLabel,
    this.semanticsIdentifier,
  });

  final String? imageUrl;
  final double size;
  final VoidCallback onTap;
  final String semanticLabel;
  final String? semanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      identifier: semanticsIdentifier,
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 1),
            ),
            child: ClipOval(child: _buildAvatarImage()),
          ),
        ),
      ),
    );
  }

  Widget _buildAvatarImage() {
    final value = imageUrl?.trim();
    if (value == null || value.isEmpty) {
      return _fallbackAvatar();
    }

    final localPath = _resolveLocalPath(value);
    if (localPath != null) {
      return Image.file(
        File(localPath),
        fit: BoxFit.cover,
        filterQuality: FilterQuality.high,
        errorBuilder: (_, __, ___) => _fallbackAvatar(),
      );
    }

    return Image.network(
      value,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.high,
      errorBuilder: (_, __, ___) => _fallbackAvatar(),
    );
  }

  String? _resolveLocalPath(String value) {
    if (value.startsWith('file://')) {
      final uri = Uri.tryParse(value);
      return uri?.toFilePath();
    }

    if (value.startsWith('http://') || value.startsWith('https://')) {
      return null;
    }

    final file = File(value);
    return file.existsSync() ? file.path : null;
  }

  Widget _fallbackAvatar() {
    return Image.asset(
      _HomeAssets.avatarFallback,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.high,
    );
  }
}

class _HomeEntranceCard extends StatelessWidget {
  const _HomeEntranceCard({
    required this.scale,
    required this.cardAsset,
    required this.cardHeight,
    required this.children,
    required this.semanticLabel,
    required this.onTap,
    this.semanticsIdentifier,
  });

  final double scale;
  final String cardAsset;
  final double cardHeight;
  final List<Widget> children;
  final String semanticLabel;
  final VoidCallback onTap;
  final String? semanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      identifier: semanticsIdentifier,
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: SizedBox(
            width: 333 * scale,
            height: cardHeight,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: SvgPicture.asset(cardAsset, fit: BoxFit.fill),
                ),
                ...children,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ControllerEntryText extends StatelessWidget {
  const _ControllerEntryText();

  @override
  Widget build(BuildContext context) {
    const titleLeft = -10.0;
    const subtitleTop = 158 / 2 + 6;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: titleLeft,
          bottom: 158 / 2 + 6,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Text(
                '设备控制',
                style: TextStyle(
                  fontSize: 24,
                  height: 1.2,
                  fontWeight: FontWeight.w400,
                  color: Colors.black,
                ),
              ),
              const SizedBox(width: 4),
              SizedBox(
                width: 25,
                height: 25,
                child: SvgPicture.asset(_HomeAssets.arrow, fit: BoxFit.fill),
              ),
            ],
          ),
        ),
        const Positioned(
          left: titleLeft,
          top: subtitleTop,
          child: Text(
            '多重频率，随心设定',
            style: TextStyle(
              fontSize: 16,
              height: 1.2,
              color: Color(0xFF5E5E70),
            ),
          ),
        ),
      ],
    );
  }
}

class _ExplorationEntryText extends StatelessWidget {
  const _ExplorationEntryText();

  @override
  Widget build(BuildContext context) {
    const textLeft = 285 / 2 - 4;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: textLeft,
          bottom: 140 / 2 + 4,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Text(
                '体感探索',
                style: TextStyle(
                  fontSize: 20,
                  height: 1.2,
                  fontWeight: FontWeight.w400,
                  color: Colors.black,
                ),
              ),
              const SizedBox(width: 4),
              SizedBox(
                width: 25,
                height: 25,
                child: SvgPicture.asset(_HomeAssets.arrow, fit: BoxFit.fill),
              ),
            ],
          ),
        ),
        const Positioned(
          left: textLeft,
          top: 140 / 2 + 4,
          child: Text(
            '音声联动新玩法',
            style: TextStyle(
              fontSize: 16,
              height: 1.2,
              color: Color(0xFF5E5E70),
            ),
          ),
        ),
      ],
    );
  }
}
