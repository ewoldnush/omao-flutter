import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/omao_back_button.dart';
import '../../../../shared/widgets/omao_page_background.dart';
import '../../application/providers/profile_providers.dart';

class PrivacyPolicyScreen extends ConsumerWidget {
  const PrivacyPolicyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final docAsync = ref.watch(privacyPolicyDocProvider);
    final fallbackAsync = ref.watch(privacyPolicyFallbackProvider);

    return OmaoPageBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          centerTitle: true,
          automaticallyImplyLeading: false,
          title: const Text('隐私政策'),
          leading: const Padding(
            padding: EdgeInsets.only(left: 16),
            child: Center(child: OmaoBackButton(showBackground: false)),
          ),
          leadingWidth: 56,
        ),
        body: fallbackAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, __) => const Center(child: Text('隐私政策加载失败')),
          data: (fallback) {
            final remote = docAsync.valueOrNull?.trim();
            final content =
                (remote?.isNotEmpty ?? false) ? remote! : fallback.trim();

            return Semantics(
              container: true,
              identifier: 'profile.privacy-policy.scroll',
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Text(
                  content,
                  style: const TextStyle(
                    fontSize: 15,
                    height: 1.8,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
