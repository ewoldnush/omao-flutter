import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/storage/file_manager.dart';
import 'package:omao_app/core/storage/media_path_resolver.dart';
import 'package:omao_app/features/device/application/control/device_control_providers.dart';
import 'package:omao_app/features/device/application/control/device_output_participant_registry.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:omao_app/features/device/application/control/device_signal_output_port.dart';
import 'package:omao_app/features/resonance/application/providers/audio_analysis_providers.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/providers/resonance_providers.dart';
import 'package:omao_app/features/resonance/application/providers/signal_providers.dart';
import 'package:omao_app/features/resonance/application/services/audio_analysis_service.dart';
import 'package:omao_app/features/resonance/application/services/audio_player_service.dart';
import 'package:omao_app/features/resonance/data/resonance_repository_impl.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/domain/models/player_state.dart';
import 'package:omao_app/features/resonance/domain/models/signal_timeline.dart';
import 'package:riverpod/riverpod.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'resonance.signal-output.grant-broadcasts-to-every-authorized-target',
    () async {
      final harness = await _PipelineHarness.create();
      addTearDown(harness.dispose);
      final service = harness.container.read(signalSyncServiceProvider);
      const first = DeviceSignalControlTarget(
        logicalDeviceId: 'one-a',
        connectionSessionId: 1,
      );
      const second = DeviceSignalControlTarget(
        logicalDeviceId: 'mio-b',
        connectionSessionId: 1,
      );
      final firstPort = _RecordingOutputPort(first);
      final secondPort = _RecordingOutputPort(second);

      harness.participants
        ..attachTarget(first, outputPort: firstPort)
        ..attachTarget(second, outputPort: secondPort)
        ..grantTarget(first, DeviceOutputParticipantSource.resonance)
        ..grantTarget(second, DeviceOutputParticipantSource.resonance);

      service
        ..setIntensity(swingPercent: 100, vibrationPercent: 100)
        ..start(_timeline);
      await _waitFor(() => firstPort.hasNonIdleFrame);
      await _waitFor(() => secondPort.hasNonIdleFrame);

      // Revoking one exact session removes only that output. The other
      // authorized device continues to receive the shared audio timeline.
      final firstFramesBeforeRevocation = firstPort.frames.length;
      final framesBeforeFirstRevocation = secondPort.frames.length;
      harness.participants.revokeTarget(first);
      await _waitFor(
        () => secondPort.frames.length > framesBeforeFirstRevocation,
      );
      expect(service.isActive, isTrue);
      expect(firstPort.frames.length, firstFramesBeforeRevocation);

      harness.participants.revokeTarget(second);
      expect(service.isActive, isFalse);

      harness.container.dispose();
      expect(
        harness.participants.participantOf(
          first,
          DeviceOutputParticipantSource.resonance,
        ),
        isNull,
      );
    },
  );

  test(
    'resonance.signal-analysis.session-revoked-skips-persistence-and-start',
    () async {
      final analysis = _DeferredAnalysisService();
      final harness = await _PipelineHarness.create(analysis: analysis);
      addTearDown(harness.dispose);
      final service = harness.container.read(signalSyncServiceProvider);
      const target = DeviceSignalControlTarget(
        logicalDeviceId: 'one-a',
        connectionSessionId: 1,
      );
      harness.participants
        ..attachTarget(target, outputPort: _RecordingOutputPort(target))
        ..grantTarget(target, DeviceOutputParticipantSource.resonance);

      final entry = await harness.insertEntry();
      harness.player
        ..setCurrentEntry(entry)
        ..setPlaying(true);
      harness.mode.setForTest(SignalMode.resonance);
      await analysis.started.future;

      final lifecycle = harness.container.read(sessionLifecycleProvider);
      final termination = lifecycle.beginTermination(
        SessionTerminationReason.userLogout,
      );
      analysis.complete(harness.signalFilePathFor(entry.id));
      await _flush();
      await _flush();

      expect(
        await harness.repository.getSignalFilePathForEntry(entry.id),
        isNull,
      );
      expect(service.hasTimeline, isFalse);
      lifecycle.completeTermination(termination);
    },
  );

  test(
    'resonance.signal-analysis.generates-persists-and-starts-for-active-session',
    () async {
      final analysis = _WritingAnalysisService();
      final harness = await _PipelineHarness.create(analysis: analysis);
      addTearDown(harness.dispose);
      final service = harness.container.read(signalSyncServiceProvider);
      const target = DeviceSignalControlTarget(
        logicalDeviceId: 'one-a',
        connectionSessionId: 1,
      );
      harness.participants
        ..attachTarget(target, outputPort: _RecordingOutputPort(target))
        ..grantTarget(target, DeviceOutputParticipantSource.resonance);

      final entry = await harness.insertEntry();
      harness.player
        ..setCurrentEntry(entry)
        ..setPlaying(true);
      harness.mode.setForTest(SignalMode.resonance);

      await _waitFor(() => service.hasTimeline);
      expect(analysis.calls, 1);
      expect(
        await harness.repository.getSignalFilePathForEntry(entry.id),
        analysis.generatedPath,
      );
      expect(
        harness.container.read(signalAnalysisStatusProvider),
        SignalAnalysisStatus.idle,
      );
    },
  );
}

const _timeline = SignalTimeline(
  keyframes: [SignalKeyframe(timestampMs: 0, swing: 60, vibration: 40)],
);

Future<void> _waitFor(bool Function() condition) async {
  for (var attempt = 0; attempt < 12; attempt++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  fail('Timed out waiting for the expected Resonance production result.');
}

Future<void> _flush() async {
  await Future<void>.delayed(Duration.zero);
}

class _PipelineHarness {
  _PipelineHarness._({
    required this.resources,
    required this.container,
    required this.repository,
    required this.participants,
    required this.directory,
  });

  final TestResources resources;
  final ProviderContainer container;
  final ResonanceRepositoryImpl repository;
  final DeviceOutputParticipantRegistry participants;
  final Directory directory;

  _TestPlayerStateNotifier get player =>
      container.read(playerStateNotifierProvider.notifier)
          as _TestPlayerStateNotifier;

  _TestSignalModeNotifier get mode =>
      container.read(signalModeNotifierProvider.notifier)
          as _TestSignalModeNotifier;

  static Future<_PipelineHarness> create({
    AudioAnalysisService? analysis,
  }) async {
    final resources = TestResources();
    final database = resources.own(
      TestDatabase(),
      (database) => database.close(),
    );
    final directory = await resources.temporaryDirectory('resonance_pipeline_');
    final repository = ResonanceRepositoryImpl(
      database.db.resonanceDao,
      MediaPathResolver(
        importDirectory: directory.path,
        userRoot: directory.path,
      ),
    );
    final participants = DeviceOutputParticipantRegistry();
    final audio = resources.own(
      AudioPlayerService(),
      (audio) => audio.dispose(),
    );
    final container = resources.providerContainer(
      overrides: [
        deviceOutputParticipantRegistryProvider.overrideWithValue(participants),
        audioPlayerServiceProvider.overrideWithValue(audio),
        playerStateNotifierProvider.overrideWith(_TestPlayerStateNotifier.new),
        signalModeNotifierProvider.overrideWith(_TestSignalModeNotifier.new),
        resonanceIntensityNotifierProvider.overrideWith(
          _TestResonanceIntensityNotifier.new,
        ),
        resonanceRepositoryProvider.overrideWithValue(repository),
        audioAnalysisServiceProvider.overrideWithValue(
          analysis ?? _WritingAnalysisService(),
        ),
        fileManagerProvider.overrideWithValue(FileManager(directory.path)),
      ],
    );
    container.read(sessionLifecycleProvider).beginSession('test-user');
    return _PipelineHarness._(
      resources: resources,
      container: container,
      repository: repository,
      participants: participants,
      directory: directory,
    );
  }

  Future<AudioEntry> insertEntry() async {
    final entry = AudioEntry(
      id: 0,
      title: '生产链路测试',
      filePath: '${directory.path}/audio.mp3',
    );
    final id = await repository.insertEntry(entry);
    return entry.copyWith(id: id);
  }

  String signalFilePathFor(int entryId) =>
      '${directory.path}/signal_$entryId.json';

  Future<void> dispose() => resources.dispose();
}

class _TestSignalModeNotifier extends SignalModeNotifier {
  @override
  SignalMode build() => SignalMode.off;

  void setForTest(SignalMode mode) => state = mode;
}

class _TestResonanceIntensityNotifier extends ResonanceIntensityNotifier {
  @override
  ({int swing, int vibration}) build() => (swing: 0, vibration: 0);
}

class _TestPlayerStateNotifier extends PlayerStateNotifier {
  @override
  PlayerState build() => const PlayerState();

  void setCurrentEntry(AudioEntry entry) =>
      state = state.copyWith(currentEntry: entry);

  void setPlaying(bool value) => state = state.copyWith(isPlaying: value);
}

class _RecordingOutputPort implements DeviceSignalOutputPort {
  _RecordingOutputPort(this.target);

  @override
  final DeviceSignalControlTarget target;
  final frames = <DeviceSignalFrame>[];

  bool get hasNonIdleFrame => frames.any((frame) => !frame.isIdle);

  @override
  DeviceOutputHandle? handleFor(DeviceOutputProducerId producer) =>
      DeviceOutputHandle(
        producer: producer,
        logicalDeviceId: target.logicalDeviceId,
        connectionSessionId: target.connectionSessionId,
      );

  @override
  Future<DeviceOutputSubmissionResult> submit({
    required DeviceOutputHandle handle,
    required DeviceSignalFrame frame,
  }) async {
    frames.add(frame);
    return const DeviceOutputSubmissionResult.accepted();
  }

  @override
  Future<DeviceOutputSubmissionResult> stop({
    required DeviceOutputHandle handle,
  }) async {
    frames.add(DeviceSignalFrame(levels: const {}));
    return const DeviceOutputSubmissionResult.accepted();
  }
}

class _WritingAnalysisService extends AudioAnalysisService {
  var calls = 0;
  String? generatedPath;

  @override
  Future<String> analyzeAndSave({
    required String audioFilePath,
    required int entryId,
    required String importDir,
  }) async {
    calls++;
    final path = '$importDir/signal_$entryId.json';
    await File(path).writeAsString(
      '{"keyframes":[{"timestampMs":0,"swing":60,"vibration":40}]}',
    );
    generatedPath = path;
    return path;
  }
}

class _DeferredAnalysisService extends AudioAnalysisService {
  final started = Completer<void>();
  final _result = Completer<String>();

  @override
  Future<String> analyzeAndSave({
    required String audioFilePath,
    required int entryId,
    required String importDir,
  }) {
    started.complete();
    return _result.future;
  }

  void complete(String path) {
    File(path)
        .writeAsString(
          '{"keyframes":[{"timestampMs":0,"swing":60,"vibration":40}]}',
        )
        .then((_) => _result.complete(path));
  }
}
