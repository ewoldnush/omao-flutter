import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/services/audio_player_service.dart';
import 'package:omao_app/features/resonance/application/services/playlist_service.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/presentation/screens/player_screen.dart';
import 'package:omao_app/features/resonance/presentation/widgets/mini_player_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('resonance.player.surface-sync.mini-to-full', (tester) async {
    final harness = await _pumpPlayerSurfaces(tester);
    addTearDown(harness.dispose);
    await harness.startPlaying();
    await tester.pump();

    await tester.tap(find.bySemanticsLabel('暂停').first);
    await tester.pump();

    expect(
      harness.container.read(playerStateNotifierProvider).isPlaying,
      isFalse,
    );
    expect(find.bySemanticsLabel('播放').last, findsOneWidget);
    expect(harness.audioPlayer.pauseCalls, 1);
  });

  testWidgets('resonance.player.surface-sync.full-to-mini', (tester) async {
    final harness = await _pumpPlayerSurfaces(tester);
    addTearDown(harness.dispose);
    await harness.startPlaying();
    await harness.container.read(playerStateNotifierProvider.notifier).pause();
    await tester.pump();

    await tester.tap(find.bySemanticsLabel('播放').last);
    await tester.pump();

    expect(
      harness.container.read(playerStateNotifierProvider).isPlaying,
      isTrue,
    );
    expect(find.bySemanticsLabel('暂停').first, findsOneWidget);
    expect(harness.audioPlayer.playCalls, 2);
  });

  testWidgets(
    'resonance.player.ready-runtime.opens-control-without-device-id',
    (tester) async {
      final harness = await _pumpPlayerSurfaces(
        tester,
        readyDevices: const [
          DeviceRuntimeSnapshot(
            logicalDeviceId: 'one',
            connectionSessionId: 1,
            connectionState: DeviceConnectionState.ready,
            displayName: 'ONE',
            isOutputAvailable: true,
            product: OmaoProductId.omaoOne,
          ),
        ],
      );
      addTearDown(harness.dispose);
      await harness.startPlaying();
      await tester.pump();

      expect(find.text('打开控制 · ONE'), findsOneWidget);
    },
  );
}

Future<_PlayerSurfaceHarness> _pumpPlayerSurfaces(
  WidgetTester tester, {
  List<DeviceRuntimeSnapshot> readyDevices = const [],
}) async {
  SharedPreferences.setMockInitialValues({});
  final audioPlayer = _FakeAudioPlayerService();
  final playlist = PlaylistService();
  final resources = TestResources();
  resources.own(audioPlayer, (audioPlayer) => audioPlayer.dispose());
  final container = resources.providerContainer(
    overrides: [
      audioPlayerServiceProvider.overrideWithValue(audioPlayer),
      playlistServiceProvider.overrideWithValue(playlist),
      deviceConnectionRuntimeCatalogProvider.overrideWithValue(
        _FakeRuntimeCatalog(readyDevices),
      ),
    ],
  );
  // 模拟认证完成后的用户会话；播放器默认在匿名状态下关闭。
  container
      .read(playerStateNotifierProvider.notifier)
      .activateSessionPlayback();

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [MiniPlayerBar(), Expanded(child: PlayerScreen())],
          ),
        ),
      ),
    ),
  );
  container.read(sessionLifecycleProvider).beginSession('test-user');
  container
      .read(playerStateNotifierProvider.notifier)
      .activateSessionPlayback();
  return _PlayerSurfaceHarness(resources, container, audioPlayer);
}

class _PlayerSurfaceHarness {
  _PlayerSurfaceHarness(this.resources, this.container, this.audioPlayer);

  final TestResources resources;
  final ProviderContainer container;
  final _FakeAudioPlayerService audioPlayer;

  Future<void> startPlaying() => container
      .read(playerStateNotifierProvider.notifier)
      .playAllEntry(
        const AudioEntry(id: 1, title: '测试条目', filePath: 'test.mp3'),
        context: const [AudioEntry(id: 1, title: '测试条目', filePath: 'test.mp3')],
        playlistTitle: '全部音频',
      );

  Future<void> dispose() => resources.dispose();
}

class _FakeAudioPlayerService extends AudioPlayerService {
  final _playingController = StreamController<bool>.broadcast();
  int playCalls = 0;
  int pauseCalls = 0;

  @override
  Stream<bool> get playingStream => _playingController.stream;

  @override
  Stream<Duration> get positionStream => const Stream.empty();

  @override
  Stream<Duration?> get durationStream => const Stream.empty();

  @override
  Stream<void> get completionStream => const Stream.empty();

  @override
  Stream<Object> get playbackErrorStream => const Stream.empty();

  @override
  Future<void> initialize() async {}

  @override
  Future<Duration?> setSource(
    AudioEntry entry, {
    bool skipValidation = false,
  }) async => null;

  @override
  Future<void> play() async {
    playCalls++;
    _playingController.add(true);
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    _playingController.add(false);
  }

  @override
  Future<void> stop() async {
    _playingController.add(false);
  }

  @override
  Future<void> setSingleTrackLooping(bool enabled) async {}

  @override
  void setSkipHandlers({
    void Function()? onSkipToNext,
    void Function()? onSkipToPrevious,
  }) {}

  @override
  Future<void> dispose() => _playingController.close();
}

class _FakeRuntimeCatalog implements DeviceConnectionRuntimeCatalog {
  const _FakeRuntimeCatalog(this.readyOutputDevices);

  @override
  final List<DeviceRuntimeSnapshot> readyOutputDevices;

  @override
  List<DeviceRuntimeSnapshot> get devices => readyOutputDevices;

  @override
  DeviceConnectionAvailability availabilityOf(String logicalDeviceId) {
    final runtime = deviceOf(logicalDeviceId);
    return runtime == null
        ? const DeviceConnectionUnavailable(
          reason: DeviceConnectionUnavailableReason.unknown,
          connectionSessionId: null,
        )
        : DeviceConnectionAvailable(runtime);
  }

  @override
  DeviceRuntimeSnapshot? deviceOf(String logicalDeviceId) {
    for (final runtime in readyOutputDevices) {
      if (runtime.logicalDeviceId == logicalDeviceId) return runtime;
    }
    return null;
  }
}
