import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/story/presentation/screens/story_screen.dart';

void main() {
  testWidgets('story.scene.fault-view.retry-follows-eligibility-and-back-remains-available', (tester) async {
    var back = 0;
    var retry = 0;
    Widget view(bool enabled) => MaterialApp(home: Scaffold(body: Center(child: StorySceneFaultView(
      canRetry: enabled, onBack: () => back++, onRetry: () => retry++))));
    await tester.pumpWidget(view(false));
    expect(find.text('切换剧情未完成，请重新进入剧情'), findsOneWidget);
    expect(find.text('剧情服务暂未恢复，请稍后重试'), findsOneWidget);
    expect(tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed, isNull);
    await tester.tap(find.text('返回'));
    expect(back, 1);
    await tester.pumpWidget(view(true));
    expect(find.text('剧情服务暂未恢复，请稍后重试'), findsNothing);
    await tester.tap(find.text('重试'));
    expect(retry, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
