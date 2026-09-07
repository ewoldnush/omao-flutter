import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/omao_back_button.dart';
import '../../../../shared/widgets/omao_page_background.dart';
import '../../../../shared/widgets/omao_resource_image.dart';
import '../../application/providers/profile_providers.dart';

class ContactScreen extends ConsumerWidget {
  const ContactScreen({super.key});

  static const _rednoteQrFallback =
      'assets/contact/20260502170632_137b9822b92145a285ba0dca464a01ee.png';
  static const _wxQrFallback = 'assets/contact/20260629-040648-1.jpg';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final contactQrAsync = ref.watch(contactQrInfoProvider);

    return OmaoPageBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          centerTitle: true,
          automaticallyImplyLeading: false,
          leading: const Padding(
            padding: EdgeInsets.only(left: 16),
            child: Center(child: OmaoBackButton(showBackground: false)),
          ),
          leadingWidth: 56,
        ),
        body: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: contactQrAsync.when(
            data:
                (info) => Column(
                  children: [
                    _QrCard(
                      title: '小红书',
                      semanticsIdentifier: 'profile.contact.rednote',
                      imageSource: info.rednoteQr,
                      fallbackAsset: _rednoteQrFallback,
                      logTag: 'rednoteQR',
                    ),
                    const SizedBox(height: 24),
                    _QrCard(
                      title: '企业微信',
                      semanticsIdentifier: 'profile.contact.wechat',
                      imageSource: info.wxQr,
                      fallbackAsset: _wxQrFallback,
                      logTag: 'wxQR',
                    ),
                  ],
                ),
            loading:
                () => const Column(
                  children: [
                    _QrCard(
                      title: '小红书',
                      semanticsIdentifier: 'profile.contact.rednote',
                      fallbackAsset: _rednoteQrFallback,
                      logTag: 'rednoteQR',
                    ),
                    SizedBox(height: 24),
                    _QrCard(
                      title: '企业微信',
                      semanticsIdentifier: 'profile.contact.wechat',
                      fallbackAsset: _wxQrFallback,
                      logTag: 'wxQR',
                    ),
                  ],
                ),
            error:
                (_, __) => const Column(
                  children: [
                    _QrCard(
                      title: '小红书',
                      semanticsIdentifier: 'profile.contact.rednote',
                      fallbackAsset: _rednoteQrFallback,
                      logTag: 'rednoteQR',
                    ),
                    SizedBox(height: 24),
                    _QrCard(
                      title: '企业微信',
                      semanticsIdentifier: 'profile.contact.wechat',
                      fallbackAsset: _wxQrFallback,
                      logTag: 'wxQR',
                    ),
                  ],
                ),
          ),
        ),
      ),
    );
  }
}

class _QrCard extends StatelessWidget {
  const _QrCard({
    required this.title,
    this.imageSource,
    this.fallbackAsset,
    this.logTag,
    this.semanticsIdentifier,
  });

  final String title;
  final String? imageSource;
  final String? fallbackAsset;
  final String? logTag;
  final String? semanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      identifier: semanticsIdentifier,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: AppColors.cardBg,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          children: [
            Container(
              width: 160,
              height: 160,
              decoration: BoxDecoration(
                color: const Color(0xFFF5F5F5),
                borderRadius: BorderRadius.circular(8),
              ),
              clipBehavior: Clip.antiAlias,
              child: OmaoResourceImage(
                source: imageSource,
                width: 160,
                height: 160,
                fit: BoxFit.contain,
                fallbackAsset: fallbackAsset,
                logTag: logTag,
                placeholder: Icon(
                  Icons.qr_code,
                  size: 120,
                  color: AppColors.textPrimary.withValues(alpha: 0.6),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                color: AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
