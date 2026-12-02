import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/device/application/control/device_output_contract.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/providers/resonance_providers.dart';
import 'package:omao_app/features/resonance/application/providers/signal_providers.dart';
import 'package:omao_app/features/resonance/application/services/signal_sync_service.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/domain/models/player_state.dart';
import 'package:omao_app/features/resonance/domain/models/signal_timeline.dart';
import 'package:omao_app/features/resonance/domain/repositories/resonance_repository.dart';
import 'package:riverpod/riverpod.dart';

void main() {
  test('resonance.signal.sync-writes-payload', () {
    fakeAsync((async) {
      final output = _RecordingProductOutput();
      final service = SignalSyncService(
        output: output,
        getPosition: () => Duration.zero,
      );
      addTearDown(service.dispose);

      service.setIntensity(
        swingPercent: 33,
        vibrationPercent: 66,
        mioSuctionPercent: 100,
      );
      service.start(_timeline());
      async.elapse(const Duration(milliseconds: 200));

      expect(output.framesFor(OmaoProductId.omaoOne).single.levels, {
        WaveformChannel.swing: 33,
        WaveformChannel.vibration: 66,
      });
      expect(output.framesFor(OmaoProductId.omaoMio).single.levels, {
        WaveformChannel.vibration: 100,
      });
    });
  });

  test('resonance.signal.pause-with-output-lease-writes-idle-and-resumes', () {
    fakeAsync((async) {
      final output = _RecordingProductOutput();
      final service = SignalSyncService(
        output: output,
        getPosition: () => Duration.zero,
      );
      addTearDown(service.dispose);

      service.setIntensity(
        swingPercent: 100,
        vibrationPercent: 100,
        mioSuctionPercent: 100,
      );
      service.start(_timeline());
      async.elapse(const Duration(milliseconds: 200));
      service.pause();
      async.elapse(const Duration(milliseconds: 400));

      expect(output.idleCount, 1);
      expect(output.framesFor(OmaoProductId.omaoOne), hasLength(1));
      expect(output.framesFor(OmaoProductId.omaoMio), hasLength(1));

      service.resume();
      async.elapse(const Duration(milliseconds: 200));

      expect(output.framesFor(OmaoProductId.omaoOne), hasLength(2));
      expect(output.framesFor(OmaoProductId.omaoMio), hasLength(2));
    });
  });

  test('resonance.signal.paused-start-keeps-output-idle-until-resume', () {
    fakeAsync((async) {
      final output = _RecordingProductOutput();
      final service = SignalSyncService(
        output: output,
        getPosition: () => Duration.zero,
      );
      addTearDown(service.dispose);

      service.setIntensity(
        swingPercent: 100,
        vibrationPercent: 100,
        mioSuctionPercent: 100,
      );
      service.start(_timeline(), isPlaybackActive: false);
      async.elapse(const Duration(seconds: 1));

      expect(output.idleCount, 1);
      expect(output.frames, isEmpty);

      service.resume();
      async.elapse(const Duration(milliseconds: 200));

      expect(output.framesFor(OmaoProductId.omaoOne), hasLength(1));
      expect(output.framesFor(OmaoProductId.omaoMio), hasLength(1));
    });
  });

  test(
    'resonance.signal.paused-entry.preloads-timeline-and-stays-idle',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'omao-signal-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final signalFile = File('${directory.path}/entry.signal.json');
      await signalFile.writeAsString(
        '{"keyframes":[{"timestampMs":0,"swing":100,"vibration":100}]}',
      );
      const entry = AudioEntry(
        id: 17,
        title: 'paused',
        filePath: '/paused.mp3',
      );
      final container = ProviderContainer(
        overrides: [
          resonanceRepositoryProvider.overrideWithValue(
            _PausedEntryRepository(entry: entry, signalPath: signalFile.path),
          ),
          playerStateNotifierProvider.overrideWith(
            () => _FixedPlayerStateNotifier(entry),
          ),
          // The output lifecycle owns two independent bridges. This test
          // exercises its signal/playback bridge; the controller-preset
          // reconciliation bridge is covered in controller tests and would
          // otherwise construct persistent user storage.
          resonanceControllerPresetReconciliationProvider.overrideWith(
            (ref) {},
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(sessionLifecycleProvider).beginSession('test-user');
      // This bridge is normally activated by the Resonance page composition.
      // Read it explicitly so the test covers its production listeners.
      container.read(resonanceOutputLifecycleProvider);
      final service = container.read(signalSyncServiceProvider);

      container.read(resonanceControlModeProvider.notifier).state =
          ResonanceControlMode.resonance;
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(service.hasTimeline, isTrue);
      expect(service.isActive, isFalse);
    },
  );
}

SignalTimeline _timeline() => const SignalTimeline(
  keyframes: [SignalKeyframe(timestampMs: 0, swing: 100, vibration: 100)],
);

class _RecordingProductOutput implements ResonanceProductSignalOutput {
  final frames = <({OmaoProductId product, DeviceSignalFrame frame})>[];
  var idleCount = 0;

  List<DeviceSignalFrame> framesFor(OmaoProductId product) => frames
      .where((entry) => entry.product == product)
      .map((entry) => entry.frame)
      .toList(growable: false);

  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async {
    throw StateError('Product-aware output must use submitForProduct.');
  }

  @override
  Future<DeviceOutputSubmissionResult> submitForProduct(
    OmaoProductId product,
    DeviceSignalFrame frame,
  ) async {
    frames.add((product: product, frame: frame));
    return const DeviceOutputSubmissionResult.accepted();
  }

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async {
    idleCount += 1;
    return const DeviceOutputSubmissionResult.accepted();
  }
}

class _FixedPlayerStateNotifier extends PlayerStateNotifier {
  _FixedPlayerStateNotifier(this.entry);

  final AudioEntry entry;

  @override
  PlayerState build() => PlayerState(currentEntry: entry);
}

class _PausedEntryRepository implements ResonanceRepository {
  const _PausedEntryRepository({required this.entry, required this.signalPath});

  final AudioEntry entry;
  final String signalPath;

  @override
  Future<AudioEntry?> getEntry(int id) async => id == entry.id ? entry : null;

  @override
  Future<String?> getSignalFilePathForEntry(int entryId) async =>
      entryId == entry.id ? signalPath : null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
