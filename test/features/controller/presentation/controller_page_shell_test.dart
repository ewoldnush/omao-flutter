import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/theme/appearance/app_appearance_mode.dart';
import 'package:omao_app/core/theme/appearance/app_appearance_provider.dart';
import 'package:omao_app/core/theme/appearance/app_appearance_storage.dart';
import 'package:omao_app/core/theme/appearance/appearance_scope.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_page_background.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_page_shell.dart';
import 'package:omao_app/shared/widgets/omao_app_bar.dart';

void main() {
  testWidgets('controller.page-shell.composes-shared-chrome', (tester) async {
    await _pumpShell(tester);

    expect(find.byType(ControllerPageBackground), findsOneWidget);
    expect(find.byType(OmaoAppBar), findsOneWidget);
    expect(find.text('控制'), findsOneWidget);
    expect(find.text('连接内容'), findsOneWidget);
    expect(
      find.bySemanticsIdentifier('controller.page-shell.back'),
      findsOneWidget,
    );
    expect(find.text('分页指示器'), findsNothing);
    final systemChrome = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
      find.descendant(
        of: find.byType(ControllerPageShell),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is AnnotatedRegion<SystemUiOverlayStyle> &&
              widget.value.statusBarColor == Colors.transparent &&
              widget.value.systemStatusBarContrastEnforced == false,
        ),
      ),
    );
    expect(systemChrome.value.statusBarColor, Colors.transparent);
    expect(systemChrome.value.systemStatusBarContrastEnforced, isFalse);
  });

  testWidgets('controller.page-shell.appearance.uses-current-controller-mode', (
    tester,
  ) async {
    await _pumpShell(
      tester,
      appearanceStorage: _MemoryAppearanceStorage(AppAppearanceMode.dark),
    );
    await tester.pump();

    final scope = tester.widget<AppearanceScope>(find.byType(AppearanceScope));
    expect(scope.mode, AppAppearanceMode.dark);
    expect(scope.controllerTokens, isNotNull);
  });

  testWidgets('controller.page-shell.body.fills-content-region', (
    tester,
  ) async {
    await _pumpShell(tester);

    final appBar = find.byType(AppBar);
    final body = find.byKey(_bodyKey);

    expect(
      tester.getTopLeft(body).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(appBar).dy),
    );
    expect(
      tester.getSize(body).width,
      tester.getSize(find.byType(Scaffold)).width,
    );
    expect(
      tester.getBottomLeft(body).dy,
      lessThanOrEqualTo(tester.getBottomLeft(find.byType(Scaffold)).dy),
    );
  });

  testWidgets('controller.page-shell.customization.applies', (tester) async {
    await _pumpShell(
      tester,
      title: '连接设备',
      backSemanticsIdentifier: 'controller.connect-device.back',
    );

    expect(find.text('控制'), findsNothing);
    expect(find.text('连接设备'), findsOneWidget);
    expect(
      find.bySemanticsIdentifier('controller.page-shell.back'),
      findsNothing,
    );
    expect(
      find.bySemanticsIdentifier('controller.connect-device.back'),
      findsOneWidget,
    );
  });

  testWidgets('controller.page-shell.back.forwards-provided-intent', (
    tester,
  ) async {
    var backInvoked = false;

    await _pumpShell(tester, onBack: () => backInvoked = true);
    await tester.tap(find.bySemanticsIdentifier('controller.page-shell.back'));

    expect(backInvoked, isTrue);
  });

  testWidgets('controller.page-shell.back.pops-current-route-by-default', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder:
              (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed:
                        () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder:
                                (_) => const ProviderScope(
                                  child: ControllerPageShell(
                                    body: SizedBox.expand(),
                                  ),
                                ),
                          ),
                        ),
                    child: const Text('打开控制器'),
                  ),
                ),
              ),
        ),
      ),
    );

    await tester.tap(find.text('打开控制器'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsIdentifier('controller.page-shell.back'));
    await tester.pumpAndSettle();

    expect(find.text('打开控制器'), findsOneWidget);
    expect(find.byType(ControllerPageShell), findsNothing);
  });

  testWidgets('controller.page-shell.overlay.layers-above-body', (
    tester,
  ) async {
    await _pumpShell(
      tester,
      overlay: const Positioned(right: 12, bottom: 12, child: Text('分页指示器')),
    );

    expect(find.text('连接内容'), findsOneWidget);
    expect(find.text('分页指示器'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('分页指示器')).dy,
      greaterThan(tester.getTopLeft(find.text('连接内容')).dy),
    );
  });
}

const _bodyKey = ValueKey('controller.page-shell.body');

Future<void> _pumpShell(
  WidgetTester tester, {
  VoidCallback? onBack,
  Widget? overlay,
  String title = '控制',
  String backSemanticsIdentifier = 'controller.page-shell.back',
  AppAppearanceStorage? appearanceStorage,
}) => tester.pumpWidget(
  ProviderScope(
    overrides: [
      if (appearanceStorage != null)
        appAppearanceStorageProvider.overrideWith((_) => appearanceStorage),
    ],
    child: MaterialApp(
      home: ControllerPageShell(
        onBack: onBack,
        title: title,
        backSemanticsIdentifier: backSemanticsIdentifier,
        body: const SizedBox.expand(
          key: _bodyKey,
          child: Center(child: Text('连接内容')),
        ),
        bodyOverlay: overlay,
      ),
    ),
  ),
);

class _MemoryAppearanceStorage extends AppAppearanceStorage {
  _MemoryAppearanceStorage(this._mode);

  final AppAppearanceMode _mode;

  @override
  Future<AppAppearanceMode> load() async => _mode;
}
