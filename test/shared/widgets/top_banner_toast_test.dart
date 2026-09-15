import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/shared/widgets/top_banner_toast.dart';

void main() {
  testWidgets('shared.top-banner-toast.replaces-active-banner', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (buildContext) {
            context = buildContext;
            return const SizedBox();
          },
        ),
      ),
    );

    TopBannerToast.show(
      context,
      message: '旧提示',
      duration: const Duration(milliseconds: 1),
    );
    await tester.pump();
    expect(find.text('旧提示'), findsOneWidget);

    TopBannerToast.show(
      context,
      message: '新提示',
      duration: const Duration(milliseconds: 1),
    );
    await tester.pump();

    expect(find.text('旧提示'), findsNothing);
    expect(find.text('新提示'), findsOneWidget);

    // 消耗两个横幅的延迟退场计时器，保持 widget 测试环境无残留 timer。
    await tester.pump(const Duration(milliseconds: 2));
    await tester.pump(const Duration(milliseconds: 300));
  });
}
