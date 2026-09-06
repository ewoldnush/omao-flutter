import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/presentation/screens/edit_waveforms_main_screen.dart';
import 'package:omao_app/features/controller/presentation/screens/new_waveform_screen.dart';
import 'package:omao_app/core/router/route_names.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/test_database.dart';

void main() {
  for (final channel in WaveformChannel.values) {
    testWidgets(
      'controller.favorite-slot.save-persists-config-changes.${channel.name}',
      (tester) async {
        final harness = await _createHarness();
        final first = await harness.saveCustom('原常用', channel);
        final second = await harness.saveCustom('新增常用', channel);
        const originalSlot = FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 0,
          waveformId: 1,
        );
        final initialSlot = originalSlot.copyWith(waveformId: first.id);
        final channelInitialSlot = initialSlot.copyWith(channel: channel);
        await harness.repository.replaceFavoriteSlotsForChannel(channel, [
          channelInitialSlot,
        ]);

        await _pumpConfiguration(
          tester,
          repository: harness.repository,
          waveforms: [first, second],
          slots: [channelInitialSlot],
          apiClient: _SuccessfulApiClient(),
          initialChannel: channel,
        );
        await tester.tap(find.bySemanticsLabel('常用波形第2页'));
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('添加预设${second.name}'));
        await tester.pump();
        await tester.tap(find.bySemanticsLabel('保存'));
        await tester.pump(const Duration(milliseconds: 100));

        expect(await harness.repository.getFavoriteSlotsByChannel(channel), [
          channelInitialSlot,
          FavoriteSlot(
            channel: channel,
            page: 1,
            index: 0,
            waveformId: second.id,
          ),
        ]);
        await tester.pump(const Duration(seconds: 2));
      },
    );

    testWidgets(
      'controller.favorite-slot.cancel-keeps-original-config.${channel.name}',
      (tester) async {
        final harness = await _createHarness();
        final first = await harness.saveCustom('原常用', channel);
        final second = await harness.saveCustom('取消新增', channel);
        final initialSlot = FavoriteSlot(
          channel: channel,
          page: 0,
          index: 0,
          waveformId: first.id,
        );
        await harness.repository.replaceFavoriteSlotsForChannel(channel, [
          initialSlot,
        ]);

        await _pumpConfiguration(
          tester,
          repository: harness.repository,
          waveforms: [first, second],
          slots: [initialSlot],
          apiClient: _SuccessfulApiClient(),
          initialChannel: channel,
        );
        await tester.tap(find.bySemanticsLabel('常用波形第2页'));
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('添加预设${second.name}'));
        await tester.pump();
        await tester.tap(find.bySemanticsLabel('取消'));
        await tester.pump();

        expect(await harness.repository.getFavoriteSlotsByChannel(channel), [
          initialSlot,
        ]);
      },
    );

    testWidgets(
      'controller.favorite-slot.cancel-keeps-custom-waveform-create-and-edit.${channel.name}',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final harness = await _createHarness();
        final configured = await harness.saveCustom('原常用', channel);
        final editable = await harness.saveCustom('待编辑', channel);
        final initialSlot = FavoriteSlot(
          channel: channel,
          page: 0,
          index: 0,
          waveformId: configured.id,
        );
        await harness.repository.replaceFavoriteSlotsForChannel(channel, [
          initialSlot,
        ]);
        final router = _configurationRouter(channel);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              controllerRepositoryProvider.overrideWithValue(
                harness.repository,
              ),
              waveformsProvider.overrideWith(
                (ref) async => [configured, editable],
              ),
              favoriteSlotsProvider.overrideWith((ref) async => [initialSlot]),
            ],
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.bySemanticsLabel('添加预设${editable.name}'));
        await tester.pump();
        await tester.tap(find.bySemanticsLabel('编辑预设${editable.name}'));
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('清除名称'));
        await tester.enterText(find.byType(TextField), '已编辑');
        await tester.tap(find.bySemanticsLabel('保存波形', skipOffstage: false));
        await tester.pumpAndSettle();

        await tester.tap(find.bySemanticsLabel('新建波形'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '新建项');
        await tester.pump();
        await tester.tap(find.bySemanticsLabel('确定'));
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('保存波形', skipOffstage: false));
        await tester.pumpAndSettle();

        await tester.tap(find.bySemanticsLabel('取消'));
        await tester.pump();

        final stored = await harness.repository.getWaveformsByChannel(channel);
        expect(
          stored.map((waveform) => waveform.name),
          containsAll(['已编辑', '新建项']),
        );
        expect(await harness.repository.getFavoriteSlotsByChannel(channel), [
          initialSlot,
        ]);
      },
    );

  }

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

class _ConfigurationHarness {
  _ConfigurationHarness(this.database, this.repository);

  final TestDatabase database;
  final ControllerRepositoryImpl repository;

  Future<Waveform> saveCustom(String name, WaveformChannel channel) async {
    final id = await repository.saveWaveform(
      Waveform(
        id: 0,
        name: name,
        channel: channel,
        kind: WaveformKind.custom,
        isBuiltIn: false,
      ),
    );
    return (await repository.getWaveformById(id))!;
  }
}

Future<_ConfigurationHarness> _createHarness() async {
  SharedPreferences.setMockInitialValues({});
  final database = TestDatabase();
  addTearDown(database.close);
  return _ConfigurationHarness(
    database,
    ControllerRepositoryImpl(database.db.controllerDao, database.db.userDao),
  );
}

Future<void> _pumpConfiguration(
  WidgetTester tester, {
  required ControllerRepositoryImpl repository,
  required List<Waveform> waveforms,
  required List<FavoriteSlot> slots,
  required ApiClient apiClient,
  required WaveformChannel initialChannel,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        controllerRepositoryProvider.overrideWithValue(repository),
        waveformsProvider.overrideWith((ref) async => waveforms),
        favoriteSlotsProvider.overrideWith((ref) async => slots),
        apiClientProvider.overrideWithValue(apiClient),
      ],
      child: MaterialApp(
        home: EditWaveformsMainScreen(initialChannel: initialChannel),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

GoRouter _configurationRouter(WaveformChannel initialChannel) => GoRouter(
  initialLocation: '/edit-waveforms',
  routes: [
    GoRoute(
      path: '/edit-waveforms',
      builder:
          (_, _) => EditWaveformsMainScreen(initialChannel: initialChannel),
    ),
    GoRoute(
      path: '/new-waveform',
      name: RouteNames.newWaveform,
      builder: (_, state) {
        final extra = state.extra! as Map<String, dynamic>;
        final existing = extra['existingWaveform'] as Waveform?;
        return NewWaveformScreen(
          initialName: extra['initialName'] as String,
          channel: WaveformChannel.values.byName(extra['channel'] as String),
          existingWaveform: existing,
        );
      },
    ),
  ],
);

class _SuccessfulApiClient extends ApiClient {
  _SuccessfulApiClient() : super(Dio());

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async => const {'code': 200};
}
