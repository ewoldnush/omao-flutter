import 'dart:async';
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/device/application/connection/device_connection_store.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/providers/subtitle_providers.dart';
import 'package:omao_app/features/resonance/application/services/audio_player_service.dart';
import 'package:omao_app/features/resonance/application/services/playlist_service.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/domain/models/playlist.dart';
import 'package:omao_app/features/resonance/presentation/screens/player_screen.dart';
import 'package:omao_app/features/resonance/presentation/widgets/player_bottom_device_panel.dart';
import 'package:omao_app/shared/widgets/marquee_text.dart';
import 'package:omao_app/shared/widgets/omao_back_button.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('resonance.player.fullscreen.empty-state', (tester) async {
    final harness = await _pumpPlayer(tester);
    addTearDown(harness.dispose);

    expect(find.text('无播放'), findsOneWidget);
    for (final label in ['播放', '上一首', '下一首', '播放列表']) {
      expect(
        tester
                .getSemantics(find.bySemanticsLabel(label))
                .flagsCollection
                .isEnabled ==
            Tristate.isTrue,
        isFalse,
        reason: '$label should be disabled without a current entry',
      );
    }
  });

  testWidgets('resonance.player.fullscreen.metadata', (tester) async {
    final harness = await _pumpPlayer(tester);
    addTearDown(harness.dispose);
    await harness.startPlaying();
    await tester.pump();

    expect(find.text('测试条目'), findsOneWidget);
    expect(find.text('测试歌手'), findsOneWidget);
    expect(find.text('测试播放列表'), findsOneWidget);
    expect(find.byType(RotationTransition), findsWidgets);
  });

  testWidgets('resonance.player.top-title.preserves-toolbar-and-spacer', (
    tester,
  ) async {
    final harness = await _pumpPlayer(tester);
    addTearDown(harness.dispose);
    await harness.startPlaying();
    await tester.pump();

    expect(tester.getSize(find.byType(AppBar)).height, 56);
    expect(tester.getSize(find.byType(OmaoBackButton)), const Size(40, 40));
    expect(
      tester.getSize(find.byKey(const Key('player.app-bar.trailing-spacer'))),
      const Size(40, 40),
    );
    expect(
      tester
          .getTopLeft(find.byKey(const Key('player.app-bar.trailing-spacer')))
          .dx,
      740,
    );
    expect(
      tester.widget<AppBar>(find.byType(AppBar)).backgroundColor,
      Colors.transparent,
    );
    expect(find.byKey(const Key('player.top-title')), findsOneWidget);
    final backRect = tester.getRect(find.byType(OmaoBackButton));
    final titleRect = tester.getRect(find.byKey(const Key('player.top-title')));
    final spacerRect = tester.getRect(
      find.byKey(const Key('player.app-bar.trailing-spacer')),
    );
    expect(titleRect.center.dx, 400);
    expect(titleRect.left, greaterThanOrEqualTo(backRect.right));
    expect(titleRect.right, lessThanOrEqualTo(spacerRect.left));
  });

  testWidgets('resonance.player.cover-title.displays-and-marquees', (
    tester,
  ) async {
    final harness = await _pumpPlayer(
      tester,
      surfaceSize: const Size(320, 1000),
    );
    addTearDown(harness.dispose);
    await harness.startPlaying(playlistTitle: '这是一段足够长的合集标题用于验证封面模式滚动显示');
    await tester.pump();

    expect(find.byKey(const Key('player.top-title')), findsOneWidget);
    expect(
      tester.widget(find.byKey(const Key('player.top-title'))),
      isA<MarqueeText>(),
    );

    await tester.pump(const Duration(seconds: 2));
    expect(
      find.descendant(
        of: find.byKey(const Key('player.top-title')),
        matching: find.byType(Transform),
      ),
      findsOneWidget,
    );
  });

  testWidgets('resonance.player.top-title.marquee-keeps-metadata-visible', (
    tester,
  ) async {
    final harness = await _pumpPlayer(
      tester,
      surfaceSize: const Size(320, 1000),
    );
    addTearDown(harness.dispose);
    await harness.startPlaying(
      title: '这是一段足够长的歌曲名称用于验证顶部标题滚动',
      artist: '这是一段足够长的艺术家名称用于验证顶部标题滚动',
    );
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('切换到字幕'));
    await tester.pump();

    expect(find.byKey(const Key('player.top-title')), findsOneWidget);
    expect(find.byKey(const Key('player.top-artist')), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(
      find.descendant(
        of: find.byKey(const Key('player.top-title')),
        matching: find.byType(Transform),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('player.top-artist')),
        matching: find.byType(Transform),
      ),
      findsOneWidget,
    );
  });

  testWidgets('resonance.player.fullscreen.cover-display', (tester) async {
    final harness = await _pumpPlayer(tester);
    addTearDown(harness.dispose);
    final cover = File('assets/figma/player/default_cover.png').absolute;

    await harness.startPlaying(coverPath: cover.path);
    await tester.pump();

    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Image &&
            widget.image is FileImage &&
            (widget.image as FileImage).file.path == cover.path,
      ),
      findsOneWidget,
    );
  });

  testWidgets('resonance.player.fullscreen.imported-cover-refreshes-display', (
    tester,
  ) async {
    final harness = await _pumpPlayer(tester);
    addTearDown(harness.dispose);
    final oldCover = File('assets/figma/player/default_cover.png').absolute;
    final importedCover = File('assets/figma/player/disc.png').absolute;

    await harness.startPlaying(coverPath: oldCover.path);
    await tester.pump();
    expect(_fileImagePath(tester), oldCover.path);

    final player = harness.container.read(playerStateNotifierProvider.notifier);
    final current =
        harness.container.read(playerStateNotifierProvider).currentEntry!;
    await player.refreshCurrentEntry(
      current.copyWith(coverPath: importedCover.path),
    );
    await tester.pump();

    expect(_fileImagePath(tester), importedCover.path);
  });

  testWidgets('resonance.player.fullscreen.repeat-settings', (tester) async {
    final harness = await _pumpPlayer(tester);
    addTearDown(harness.dispose);
    await harness.startPlaying();
    await tester.pump();

    await tester.tap(find.bySemanticsLabel('播放设置'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.bySemanticsLabel('单曲循环'), findsOneWidget);
    await harness.container
        .read(playerStateNotifierProvider.notifier)
        .setRepeatMode(RepeatMode.single);

    expect(
      harness.container
          .read(playlistServiceProvider)
          .currentPlaylist
          .repeatMode,
      RepeatMode.single,
    );
    expect(harness.audio.singleTrackLoopingValues, contains(true));
  });

  testWidgets('resonance.player.fullscreen.playlist-entry', (tester) async {
    final harness = await _pumpPlayer(tester);
    addTearDown(harness.dispose);
    await harness.startPlaying(withTwoEntries: true);
    await tester.pump();

    await tester.tap(find.bySemanticsLabel('播放列表'));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('当前播放 (2)'), findsOneWidget);
    expect(find.text('测试条目'), findsWidgets);
    expect(
      harness.container.read(playerStateNotifierProvider).currentEntry?.id,
      1,
    );
  });

  testWidgets('resonance.player.fullscreen.display-mode-cycle', (tester) async {
    final harness = await _pumpPlayer(tester);
    addTearDown(harness.dispose);
    await harness.startPlaying();
    await tester.pump();

    await tester.tap(find.bySemanticsLabel('切换到字幕'));
    await tester.pump();
    expect(find.bySemanticsLabel('切换到剧本'), findsOneWidget);
    expect(find.text('测试条目'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('切换到剧本'));
    await tester.pump();
    expect(find.bySemanticsLabel('切换到封面'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('切换到封面'));
    await tester.pump();
    expect(find.bySemanticsLabel('切换到字幕'), findsOneWidget);
  });

  testWidgets('resonance.player.fullscreen.subtitle-options', (tester) async {
    final harness = await _pumpPlayer(tester);
    addTearDown(harness.dispose);
    await harness.startPlaying();
    await tester.pump();

    await tester.tap(find.bySemanticsLabel('开启字幕翻译'));
    await tester.pump();
    expect(harness.container.read(subtitleTranslationEnabledProvider), isTrue);

    await tester.tap(find.bySemanticsLabel('字幕选项'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('字幕跟随'), findsOneWidget);
    harness.container.read(subtitleFollowEnabledProvider.notifier).state =
        false;
    await tester.pump();
    expect(harness.container.read(subtitleFollowEnabledProvider), isFalse);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('resonance.subtitle-script.import-entry.more-menu', (
    tester,
  ) async {
    final harness = await _pumpPlayer(tester);
    addTearDown(harness.dispose);
    await harness.startPlaying();
    await tester.pump();

    await tester.tap(find.bySemanticsLabel('字幕选项'));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('导入字幕/封面/台本'), findsOneWidget);
  });

  testWidgets('resonance.player.fullscreen.playback-animation-sync', (
    tester,
  ) async {
    final harness = await _pumpPlayer(tester);
    addTearDown(harness.dispose);
    await harness.startPlaying(withTwoEntries: true);
    await tester.pump();
    final disc = tester.widget<RotationTransition>(
      find.byType(RotationTransition).first,
    );
    final playingValue = disc.turns.value;
    await tester.pump(const Duration(seconds: 1));
    expect(disc.turns.value, isNot(playingValue));

    await harness.container.read(playerStateNotifierProvider.notifier).pause();
    await tester.pump();
    final pausedValue = disc.turns.value;
    await tester.pump(const Duration(seconds: 1));
    expect(disc.turns.value, pausedValue);

    await harness.container.read(playerStateNotifierProvider.notifier).next();
    await tester.pump();
    expect(
      harness.container.read(playerStateNotifierProvider).currentEntry?.id,
      2,
    );
    // 生产规则：手动切歌应保留暂停态，不能因为切到下一首就恢复转盘。
    await tester.pump(const Duration(seconds: 1));
    final nextWhilePaused = tester.widget<RotationTransition>(
      find.byType(RotationTransition).first,
    );
    expect(nextWhilePaused.turns.value, pausedValue);

    await harness.container.read(playerStateNotifierProvider.notifier).play();
    await tester.pump();
    // 切歌会重建唱片区域，不能继续读取切歌前已脱树的 RotationTransition。
    final resumedDisc = tester.widget<RotationTransition>(
      find.byType(RotationTransition).first,
    );
    final resumedValue = resumedDisc.turns.value;
    await tester.pump(const Duration(seconds: 1));
    final advancedDisc = tester.widget<RotationTransition>(
      find.byType(RotationTransition).first,
    );
    expect(advancedDisc.turns.value, isNot(resumedValue));
  });
  testWidgets('resonance.player.fullscreen.short-title-static', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: SizedBox(
          width: 240,
          child: MarqueeText(text: '短歌名', style: TextStyle(fontSize: 20)),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(Transform), findsNothing);
    expect(find.text('短歌名'), findsOneWidget);
  });

  testWidgets('resonance.player.fullscreen.long-title-marquee-loops', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: SizedBox(
            width: 120,
            child: MarqueeText(
              text: '这是一段足够长的歌名用于验证滚动显示',
              style: TextStyle(fontSize: 20),
              startPause: Duration.zero,
              endPause: Duration.zero,
              velocity: 1000,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    final scrolling = tester.widget<Transform>(find.byType(Transform).first);
    expect(scrolling.transform.getTranslation().x, lessThan(0));

    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 1));
    final reset = tester.widget<Transform>(find.byType(Transform).first);
    expect(reset.transform.getTranslation().x, greaterThanOrEqualTo(0));
  });

  testWidgets('resonance.player.fullscreen.bottom-control-panel', (
    tester,
  ) async {
    final harness = await _pumpPlayer(tester);
    addTearDown(harness.dispose);
    await harness.startPlaying();
    await tester.pump();
    expect(find.byType(PlayerBottomDevicePanel), findsOneWidget);
  });

  testWidgets('resonance.player.device.current-target-displays-name', (
    tester,
  ) async {
    const deviceName = '当前 OMAO-ONE';
    final harness = await _pumpPlayer(
      tester,
      overrides: [
        deviceConnectionFactsProvider.overrideWithValue(
          DeviceConnectionFacts(
            DeviceConnectionStoreState(
              devicesByLogicalDeviceId: {
                'one-current': _readyDevice('one-current', deviceName),
              },
              selectedLogicalDeviceId: 'one-current',
            ),
          ),
        ),
      ],
    );
    addTearDown(harness.dispose);
    await harness.startPlaying();
    await tester.pump();

    expect(find.text('打开控制 · $deviceName'), findsOneWidget);
  });

  testWidgets('resonance.player.device.no-target-hides-ready-device', (
    tester,
  ) async {
    const readyButUnselectedName = '未选择的 OMAO-ONE';
    final harness = await _pumpPlayer(
      tester,
      overrides: [
        deviceConnectionFactsProvider.overrideWithValue(
          DeviceConnectionFacts(
            DeviceConnectionStoreState(
              devicesByLogicalDeviceId: {
                'one-ready': _readyDevice('one-ready', readyButUnselectedName),
              },
            ),
          ),
        ),
      ],
    );
    addTearDown(harness.dispose);
    await harness.startPlaying();
    await tester.pump();

    expect(find.text('连接设备'), findsOneWidget);
    expect(find.textContaining(readyButUnselectedName), findsNothing);
  });

  testWidgets('resonance.player.fullscreen.cover-subtitle-horizontal-swipe', (
    tester,
  ) async {
    final harness = await _pumpPlayer(tester);
    addTearDown(harness.dispose);
    await harness.startPlaying();
    await tester.pump();
    final swipeSurface = _enabledSwipeSurface();
    expect(swipeSurface, findsOneWidget);
    final swipeCenter = tester.getCenter(swipeSurface);
    await tester.flingFrom(swipeCenter, const Offset(-400, 0), 1000);
    await tester.pump();
    expect(find.bySemanticsLabel('切换到剧本'), findsOneWidget);

    await tester.flingFrom(swipeCenter, const Offset(400, 0), 1000);
    await tester.pump();
    expect(find.bySemanticsLabel('切换到字幕'), findsOneWidget);
  });

  testWidgets('resonance.player.fullscreen.script-horizontal-swipe-disabled', (
    tester,
  ) async {
    final harness = await _pumpPlayer(tester);
    addTearDown(harness.dispose);
    await harness.startPlaying();
    await tester.pump();
    final swipeCenter = tester.getCenter(_enabledSwipeSurface());
    await tester.tap(find.bySemanticsLabel('切换到字幕'));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('切换到剧本'));
    await tester.pump();
    expect(find.bySemanticsLabel('切换到封面'), findsOneWidget);
    await tester.flingFrom(swipeCenter, const Offset(-400, 0), 1000);
    await tester.pump();
    expect(find.bySemanticsLabel('切换到封面'), findsOneWidget);
  });
}

Finder _enabledSwipeSurface() => find.byWidgetPredicate(
  (widget) => widget is GestureDetector && widget.onHorizontalDragEnd != null,
);

String _fileImagePath(WidgetTester tester) {
  final image = tester
      .widgetList<Image>(find.byType(Image))
      .firstWhere((widget) => widget.image is FileImage);
  return (image.image as FileImage).file.path;
}

Future<_Harness> _pumpPlayer(
  WidgetTester tester, {
  Size surfaceSize = const Size(800, 1000),
  List<Override> overrides = const [],
}) async {
  await tester.binding.setSurfaceSize(surfaceSize);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  SharedPreferences.setMockInitialValues({});
  final audio = _FakeAudioPlayerService();
  final resources = TestResources();
  resources.own(audio, (audio) => audio.dispose());
  final container = resources.providerContainer(
    overrides: [
      audioPlayerServiceProvider.overrideWithValue(audio),
      playlistServiceProvider.overrideWithValue(PlaylistService()),
      ...overrides,
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: PlayerScreen()),
    ),
  );
  container.read(sessionLifecycleProvider).beginSession('test-user');
  container
      .read(playerStateNotifierProvider.notifier)
      .activateSessionPlayback();
  return _Harness(resources, container, audio);
}

DeviceConnectionViewState _readyDevice(String id, String displayName) =>
    DeviceConnectionViewState.fromManagedConnection(
      BleManagedConnection(
        logicalDeviceId: id,
        platformDeviceId: 'platform-$id',
        identityType: BleLogicalDeviceIdentityType.platformDeviceId,
        connectionSessionId: 1,
        state: BleConnectionState.ready,
        displayName: displayName,
        isOutputAvailable: true,
        deviceInfo: const {},
        serialNumber: null,
        connectionRecord: BleConnectionRecordContext(
          profileId: OmaoOneBleProfileConfiguration.profileId,
          connectionSessionId: 1,
          connectedAt: DateTime.utc(2026, 1, 1),
        ),
      ),
    );

class _Harness {
  _Harness(this.resources, this.container, this.audio);
  final TestResources resources;
  final ProviderContainer container;
  final _FakeAudioPlayerService audio;
  Future<void> startPlaying({
    bool withTwoEntries = false,
    String? coverPath,
    String playlistTitle = '测试播放列表',
    String title = '测试条目',
    String artist = '测试歌手',
  }) async {
    final entry = AudioEntry(
      id: 1,
      title: title,
      artist: artist,
      filePath: 'test.mp3',
      coverPath: coverPath,
    );
    if (withTwoEntries) {
      container.read(playlistServiceProvider).playEntryFromCollection(entry, [
        entry,
        const AudioEntry(id: 2, title: '下一首', filePath: 'next.mp3'),
      ]);
    }
    await container
        .read(playerStateNotifierProvider.notifier)
        .playAllEntry(entry, playlistTitle: playlistTitle);
  }

  Future<void> dispose() => resources.dispose();
}

class _FakeAudioPlayerService extends AudioPlayerService {
  final _playingController = StreamController<bool>.broadcast();
  final List<bool> singleTrackLoopingValues = [];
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
  Future<void> play() async => _playingController.add(true);
  @override
  Future<void> pause() async => _playingController.add(false);
  @override
  Future<void> stop() async => _playingController.add(false);
  @override
  Future<void> setSingleTrackLooping(bool enabled) async {
    singleTrackLoopingValues.add(enabled);
  }

  @override
  void setSkipHandlers({
    void Function()? onSkipToNext,
    void Function()? onSkipToPrevious,
  }) {}
  @override
  Future<void> dispose() => _playingController.close();
}
