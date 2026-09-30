import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/router/route_names.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/omao_back_button.dart';
import '../../../story/application/services/story_entry_gate.dart';

/// 体感功能的二级入口，承接首页原有的沉浸播放与剧情体验入口。
class SensoryExplorationScreen extends ConsumerWidget {
  const SensoryExplorationScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const _ExplorationBackdrop(),
          const Positioned(
            top: 60,
            left: 0,
            right: 0,
            height: 42,
            child: _ExplorationHeader(),
          ),
          Positioned.fill(
            child: _ExplorationCards(
              onResonanceTap: () => context.pushNamed(RouteNames.resonance),
              onLinkedAudioTap: () => _openLinkedAudioDemo(context, ref),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openLinkedAudioDemo(BuildContext context, WidgetRef ref) async {
    final passed = await StoryEntryGate.check(context, ref);
    if (passed && context.mounted) {
      context.pushNamed(RouteNames.story);
    }
  }
}

class _ExplorationHeader extends StatelessWidget {
  const _ExplorationHeader();

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const Positioned(
          left: 20,
          top: 1,
          width: 40,
          height: 40,
          child: OmaoBackButton(),
        ),
        Center(
          child: Semantics(
            header: true,
            identifier: 'exploration.title',
            child: const Text(
              '体感探索',
              style: TextStyle(fontSize: 18, height: 1.0, color: Colors.black),
            ),
          ),
        ),
      ],
    );
  }
}

class _ExplorationBackdrop extends StatelessWidget {
  const _ExplorationBackdrop();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFE7EAFF), Color(0xFFF9F8FF)],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: Image.asset(
              'assets/figma/background/sub_home_bg.png',
              fit: BoxFit.fill,
            ),
          ),
        ],
      ),
    );
  }
}

class _ExplorationCards extends StatelessWidget {
  const _ExplorationCards({
    required this.onResonanceTap,
    required this.onLinkedAudioTap,
  });

  final VoidCallback onResonanceTap;
  final VoidCallback onLinkedAudioTap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = constraints.maxWidth / 393;
        final cardWidth = 321 * scale;
        final middle = constraints.maxHeight / 2;
        return Stack(
          children: [
            Positioned(
              top: middle - 12 - 225,
              left: (constraints.maxWidth - cardWidth) / 2,
              width: cardWidth,
              height: 225,
              child: _ResonanceCard(onTap: onResonanceTap),
            ),
            Positioned(
              top: middle + 12,
              left: (constraints.maxWidth - cardWidth) / 2,
              width: cardWidth,
              height: 120,
              child: _LinkedAudioCard(onTap: onLinkedAudioTap),
            ),
          ],
        );
      },
    );
  }
}

class _ResonanceCard extends StatelessWidget {
  const _ResonanceCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '沉浸播放',
      identifier: 'exploration.menu.resonance',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: Image.asset(
                'assets/figma/subhome/card_resonance_entrance.png',
                fit: BoxFit.fill,
              ),
            ),
            Positioned(
              top: -30,
              left: 0,
              right: 0,
              height: 134,
              child: Center(
                child: Image.asset(
                  'assets/figma/subhome/card_ornament_resonance.png',
                  width: 222,
                  height: 134,
                  fit: BoxFit.fill,
                ),
              ),
            ),
            const Positioned(
              left: 0,
              right: 0,
              bottom: 108.5,
              child: Center(
                child: Text(
                  '沉浸播放',
                  style: TextStyle(fontSize: 20, color: Colors.black),
                ),
              ),
            ),
            const Positioned(
              left: 0,
              right: 0,
              top: 116.5,
              child: Center(
                child: Text(
                  '一键导入音频 音声联动播放',
                  style: TextStyle(fontSize: 16, color: Color(0xFF5E5E70)),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 24,
              child: Center(
                child: Container(
                  width: 118,
                  height: 42,
                  decoration: BoxDecoration(
                    color: const Color(0xFF7167C8),
                    borderRadius: BorderRadius.circular(21),
                  ),
                  alignment: Alignment.center,
                  child: const Text(
                    '去体验',
                    style: TextStyle(fontSize: 20, color: Colors.white),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LinkedAudioCard extends StatelessWidget {
  const _LinkedAudioCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '联动音声功能演示',
      identifier: 'exploration.menu.linked-audio-demo',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Stack(
          children: [
            Positioned.fill(
              child: Image.asset(
                'assets/figma/subhome/card_story_entrance.png',
                fit: BoxFit.fill,
              ),
            ),
            Positioned(
              right: 0,
              top: 1,
              width: 153,
              height: 118,
              child: Image.asset(
                'assets/figma/subhome/card_ornament_story.png',
                fit: BoxFit.fill,
              ),
            ),
            const Positioned(
              left: 12,
              bottom: 56,
              child: Text(
                '联动音声功能演示',
                style: TextStyle(fontSize: 16, color: Colors.black),
              ),
            ),
            Positioned(
              left: 12,
              top: 64,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    '特邀cv 原创动画',
                    style: TextStyle(fontSize: 14, color: Color(0xFF5E5E70)),
                  ),
                  const SizedBox(width: 4),
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: SvgPicture.asset(
                      'assets/figma/subhome/icon_clean_arrow_right.svg',
                      fit: BoxFit.fill,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
