import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/omao_app_bar.dart';
import '../../../../shared/widgets/omao_page_background.dart';
import '../../application/providers/profile_providers.dart';

class UserAgreementScreen extends ConsumerWidget {
  const UserAgreementScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final docAsync = ref.watch(userAgreementDocProvider);
    final fallbackAsync = ref.watch(userAgreementFallbackProvider);

    return OmaoPageBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: const OmaoAppBar(title: '用户协议'),
        body: fallbackAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, __) => const Center(child: Text('协议内容加载失败')),
          data: (fallback) {
            final remote = docAsync.valueOrNull?.trim();
            final content =
                (remote?.isNotEmpty ?? false) ? remote! : fallback.trim();

            return Semantics(
              container: true,
              identifier: 'profile.user-agreement.scroll',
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
