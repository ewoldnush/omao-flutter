import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/services/audio_player_service.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:riverpod/riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'resonance.player.stale-initialize-cannot-load-or-play-after-relogin',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final audioPlayer = _DeferredAudioPlayerService();
      final resources = TestResources();
      final container = resources.providerContainer(
        overrides: [audioPlayerServiceProvider.overrideWithValue(audioPlayer)],
      );
      addTearDown(resources.dispose);

      final lifecycle = container.read(sessionLifecycleProvider);
      lifecycle.beginSession('user-a');
      final player = container.read(playerStateNotifierProvider.notifier);
      player.activateSessionPlayback();
      final pendingPlay = player.playAllEntry(
        const AudioEntry(id: 1, title: 'A audio', filePath: '/a.mp3'),
        playlistTitle: '全部音频',
      );
      await audioPlayer.initializeStarted.future;

      final termination = lifecycle.beginTermination(
        SessionTerminationReason.userLogout,
      );
      await player.terminateSessionPlayback();
      lifecycle.completeTermination(termination);
      lifecycle.beginSession('user-b');
      player.activateSessionPlayback();

      audioPlayer.completeInitialize();
      await pendingPlay;

      expect(audioPlayer.setSourceCalls, 0);
      expect(audioPlayer.playCalls, 0);
      expect(container.read(playerStateNotifierProvider).currentEntry, isNull);
    },
  );
}

class _DeferredAudioPlayerService extends AudioPlayerService {
  final initializeStarted = Completer<void>();
  final _initializeCompleter = Completer<void>();
  var setSourceCalls = 0;
  var playCalls = 0;

  @override
  Future<void> initialize() {
    initializeStarted.complete();
    return _initializeCompleter.future;
  }

  void completeInitialize() => _initializeCompleter.complete();

  @override
  void activateSessionPlayback({int? sessionGeneration}) {}

  @override
  Future<void> terminateSessionPlayback() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<Duration?> setSource(
    AudioEntry entry, {
    bool skipValidation = false,
  }) async {
    setSourceCalls++;
    return Duration.zero;
  }

  @override
  Future<void> setSingleTrackLooping(bool enabled) async {}

  @override
  Future<void> play() async {
    playCalls++;
  }
}
