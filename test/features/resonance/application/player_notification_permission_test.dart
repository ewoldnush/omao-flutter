import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/services/audio_player_service.dart';
import 'package:omao_app/features/resonance/application/services/notification_permission_prompt_storage.dart';
import 'package:omao_app/features/resonance/application/services/playlist_service.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.omao/notification_permission');
  const packageInfoChannel = MethodChannel(
    'dev.fluttercommunity.plus/package_info',
  );
  var statusCalls = 0;

  setUp(() {
    statusCalls = 0;
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'getNotificationStatus') {
            statusCalls++;
            return {
              'appNotificationsEnabled': true,
              'notificationPermissionGranted': true,
              'mediaChannelEnabled': true,
              'enabled': true,
            };
          }
          return null;
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(packageInfoChannel, (call) async {
          if (call.method == 'getAll') {
            return {
              'appName': 'OMAO',
              'packageName': 'com.erotouch.omao.staging',
              'version': '1.4.0',
              'buildNumber': '108',
              'buildSignature': 'test',
              'installerStore': null,
            };
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(packageInfoChannel, null);
  });

  test('notification-permission.checks-on-every-playback', () async {
    final storage = NotificationPermissionPromptStorage();
    await storage.suppressForAccount('test-user');

    final audioPlayer = _FakeAudioPlayerService();
    final resources = TestResources();
    addTearDown(resources.dispose);
    final container = resources.providerContainer(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audioPlayer),
        playlistServiceProvider.overrideWithValue(PlaylistService()),
      ],
    );
    container.read(sessionLifecycleProvider).beginSession('test-user');
    final notifier = container.read(playerStateNotifierProvider.notifier);
    notifier.activateSessionPlayback();

    await notifier.play();
    await Future<void>.delayed(Duration.zero);
    await notifier.play();
    await Future<void>.delayed(Duration.zero);

    expect(statusCalls, 2);
    expect(await storage.isSuppressedForAccount('test-user'), isFalse);
  });
}

class _FakeAudioPlayerService extends AudioPlayerService {
  VoidCallback? _onPlaybackStarted;

  @override
  Stream<bool> get playingStream => const Stream.empty();

  @override
  Stream<Duration> get positionStream => const Stream.empty();

  @override
  Stream<Duration?> get durationStream => const Stream.empty();

  @override
  Stream<void> get completionStream => const Stream.empty();

  @override
  Stream<Object> get playbackErrorStream => const Stream.empty();

  @override
  void setPlaybackStartedHandler(VoidCallback? handler) {
    _onPlaybackStarted = handler;
  }

  @override
  Future<void> initialize() async {}

  @override
  Future<void> play() async {
    _onPlaybackStarted?.call();
  }

  @override
  Future<void> pause() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> setSingleTrackLooping(bool enabled) async {}

  @override
  void setSkipHandlers({
    VoidCallback? onSkipToNext,
    VoidCallback? onSkipToPrevious,
  }) {}

  @override
  Future<Duration?> setSource(
    AudioEntry entry, {
    bool skipValidation = false,
  }) async => null;

  @override
  Future<void> dispose() async {}
}
