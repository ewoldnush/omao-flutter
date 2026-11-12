import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omao_app/features/controller/domain/models/controller_preset_candidates.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_strength_slider.dart';
import 'package:omao_app/features/controller/presentation/widgets/one_motor_preset_card.dart';

void main() {
  const first = Waveform(id: 1, name: '第一个', channel: WaveformChannel.swing);
  const second = Waveform(id: 2, name: '第二个', channel: WaveformChannel.swing);
  final presets = [
    ResolvedFavoriteSlotPreset(
      slot: FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: first.id,
      ),
      waveform: first,
    ),
    ResolvedFavoriteSlotPreset(
      slot: FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 1,
        index: 2,
        waveformId: second.id,
      ),
      waveform: second,
    ),
  ];

  testWidgets('controller.one-card.selects-waveform-model', (tester) async {
    Waveform? selected;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: OneMotorPresetCard(
              channel: WaveformChannel.swing,
              presets: presets,
              selectedWaveform: first,
              strengthIndex: 1,
              onWaveformSelected: (waveform) => selected = waveform,
            ),
          ),
        ),
      ),
    );

    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
    await tester.pumpAndSettle();
    await tester.tap(find.text('第二个'));
    expect(selected?.id, second.id);
  });

  testWidgets('controller.one-card.forwards-strength', (tester) async {
    int? strength;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: OneMotorPresetCard(
              channel: WaveformChannel.vibration,
              presets: const [],
              selectedWaveform: null,
              strengthIndex: 1,
              onStrengthChanged: (value) => strength = value,
            ),
          ),
        ),
      ),
    );

    await tester.drag(
      find.byType(ControllerStrengthSlider),
      const Offset(100, 0),
    );
    expect(strength, isNotNull);
  });

  testWidgets(
    'controller.one-card.strength-disabled-keeps-waveform-selection',
    (tester) async {
      Waveform? selected;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: OneMotorPresetCard(
                channel: WaveformChannel.swing,
                presets: presets,
                selectedWaveform: first,
                strengthIndex: 1,
                onWaveformSelected: (waveform) => selected = waveform,
                isStrengthEnabled: false,
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('第一个'));
      expect(selected, isNotNull);
    },
  );
}
