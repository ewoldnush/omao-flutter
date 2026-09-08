import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/providers/signal_providers.dart';
import 'package:omao_app/features/resonance/domain/models/player_state.dart';
import 'package:omao_app/features/resonance/presentation/widgets/signal_mode_toggle.dart';

void main() {
  testWidgets('resonance.signal-mode.story-lock-disables-all-segments', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          signalModeNotifierProvider.overrideWith(_StorySignalModeNotifier.new),
        ],
        child: const MaterialApp(home: Scaffold(body: SignalModeToggle())),
      ),
    );

    for (final identifier in const [
      'resonance.signal-mode.off',
      'resonance.signal-mode.resonance',
      'resonance.signal-mode.preset',
    ]) {
      final node = tester.getSemantics(find.bySemanticsIdentifier(identifier));
      expect(node.hasFlag(SemanticsFlag.isEnabled), isFalse);
    }
    expect(find.bySemanticsLabel('剧情进行中，信号模式已锁定'), findsOneWidget);
    semantics.dispose();
  });
}

class _StorySignalModeNotifier extends SignalModeNotifier {
  @override
  SignalMode build() => SignalMode.story;
}
