import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/presentation/screens/edit_waveforms_main_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('controller.waveform.custom.displays-as-custom', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const custom = Waveform(
      id: 91,
      name: '雨夜脉冲',
      channel: WaveformChannel.vibration,
      isBuiltIn: false,
      keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
    );
    const official = Waveform(
      id: 92,
      name: '官方波形',
      channel: WaveformChannel.vibration,
      isBuiltIn: true,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          waveformsProvider.overrideWith((ref) async => [custom, official]),
          favoriteSlotsProvider.overrideWith(
            (ref) async => const [
              FavoriteSlot(
                channel: WaveformChannel.vibration,
                page: 0,
                index: 0,
                waveformId: 91,
              ),
            ],
          ),
        ],
        child: const MaterialApp(
          home: EditWaveformsMainScreen(
            initialChannel: WaveformChannel.vibration,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('自定义预设'), findsOneWidget);
    // 一处在已配置的常用槽位，另一处在“自定义预设”列表。
    expect(find.text('雨夜脉冲'), findsNWidgets(2));
    expect(find.text('官方波形'), findsOneWidget);
  });
}
