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
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 30),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 12),
                  const OmaoBackButton(),
                  const SizedBox(height: 30),
                  Semantics(
                    header: true,
                    identifier: 'exploration.title',
                    child: const Text(
                      '体感探索',
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w600,
                        color: Colors.black,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '选择你想体验的互动方式',
                    style: TextStyle(fontSize: 14, color: Color(0xFF5E5E70)),
                  ),
                  const SizedBox(height: 38),
                  _ExplorationMenuCard(
                    title: '沉浸播放',
                    subtitle: '播放音声，体验同步共鸣',
                    semanticsIdentifier: 'exploration.menu.resonance',
                    onTap: () => context.pushNamed(RouteNames.resonance),
                  ),
                  const SizedBox(height: 14),
                  _ExplorationMenuCard(
                    title: '联动音声功能演示',
                    subtitle: '体验剧情互动与设备联动',
                    semanticsIdentifier: 'exploration.menu.linked-audio-demo',
                    onTap: () => _openLinkedAudioDemo(context, ref),
                  ),
                ],
              ),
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
      child: Align(
        alignment: Alignment.topCenter,
        child: Opacity(
          opacity: 0.45,
          child: SvgPicture.asset(
            'assets/figma/background/sub_home_bg.svg',
            fit: BoxFit.cover,
            width: double.infinity,
          ),
        ),
      ),
    );
  }
}

class _ExplorationMenuCard extends StatelessWidget {
  const _ExplorationMenuCard({
    required this.title,
    required this.subtitle,
    required this.semanticsIdentifier,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final String semanticsIdentifier;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: title,
      identifier: semanticsIdentifier,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            width: double.infinity,
            height: 100,
            padding: const EdgeInsets.only(left: 28, right: 22),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white),
              gradient: const LinearGradient(
                begin: Alignment.centerRight,
                end: Alignment.centerLeft,
                colors: [Color(0x8ACDCDF0), Color(0xE6FFFFFF)],
                stops: [0.29429, 0.61862],
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 16,
                          color: Colors.black,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF5E5E70),
                        ),
                      ),
                    ],
                  ),
                ),
                SvgPicture.asset(
                  'assets/figma/components/home_menu/arrow_button.svg',
                  width: 32,
                  height: 32,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
