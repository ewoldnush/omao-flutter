import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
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
  TestWidgetsFlutterBinding.ensureInitialized();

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

      expect(output.frames.single, isA<ResonancePlaybackFrame>());
      expect(output.frames.single.swing, 33);
      expect(output.frames.single.vibration, 66);
      expect(output.frames.single.mioSuction, 100);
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
      expect(output.frames, hasLength(1));

      service.resume();
      async.elapse(const Duration(milliseconds: 200));

      expect(output.frames, hasLength(2));
    });
  });

  test('resonance.signal.repeated-pause-submits-one-idle', () {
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
      service.pause();
      async.elapse(const Duration(milliseconds: 400));

      expect(output.idleCount, 1);
      expect(output.frames, hasLength(1));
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

      expect(output.frames, hasLength(1));
    });
  });

  test('resonance.signal.repeated-resume-keeps-the-existing-timer', () {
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
      async.elapse(const Duration(milliseconds: 250));
      expect(output.frames, hasLength(1));

      service.resume();
      async.elapse(const Duration(milliseconds: 150));

      expect(output.frames, hasLength(2));
    });
  });

  test(
    'resonance.signal.player-position-update-does-not-restart-sync-timer',
    () {
      fakeAsync((async) {
        const entry = AudioEntry(
          id: 31,
          title: 'playing',
          filePath: '/playing',
        );
        final router = _RecordingRouter();
        final container = ProviderContainer(
          overrides: [
            resonanceSignalOutputProvider.overrideWithValue(router),
            resonanceRepositoryProvider.overrideWithValue(
              const _NoSignalRepository(),
            ),
            playerStateNotifierProvider.overrideWith(
              () => _MutablePlayerStateNotifier(
                const PlayerState(currentEntry: entry),
              ),
            ),
            resonanceControllerPresetReconciliationProvider.overrideWith(
              (ref) {},
            ),
          ],
        );
        addTearDown(container.dispose);
        container.read(sessionLifecycleProvider).beginSession('test-user');
        container.read(resonanceOutputLifecycleProvider);
        final service = container.read(signalSyncServiceProvider);
        final player =
            container.read(playerStateNotifierProvider.notifier)
                as _MutablePlayerStateNotifier;

        service.start(_timeline(), isPlaybackActive: false);
        container.read(resonanceControlModeProvider.notifier).state =
            ResonanceControlMode.resonance;
        container
            .read(resonanceIntensityNotifierProvider.notifier)
            .setSwingIntensity(100);
        container
            .read(resonanceIntensityNotifierProvider.notifier)
            .setVibrationIntensity(100);
        container
            .read(resonanceIntensityNotifierProvider.notifier)
            .setMioSuctionIntensity(100);

        player.emit(const PlayerState(currentEntry: entry, isPlaying: true));
        async.elapse(const Duration(milliseconds: 100));
        player.emit(
          const PlayerState(
            currentEntry: entry,
            isPlaying: true,
            position: Duration(milliseconds: 100),
          ),
        );
        async.elapse(const Duration(milliseconds: 100));

        expect(service.isActive, isTrue);
      });
    },
  );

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

  test(
    'resonance.signal.entry-change-idles-old-output-and-preloads-new-entry',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'omao-signal-switch-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final firstSignal = File('${directory.path}/first.signal.json');
      final secondSignal = File('${directory.path}/second.signal.json');
      const signal =
          '{"keyframes":[{"timestampMs":0,"swing":100,"vibration":100}]}';
      await firstSignal.writeAsString(signal);
      await secondSignal.writeAsString(signal);
      const first = AudioEntry(id: 41, title: 'first', filePath: '/first.mp3');
      const second = AudioEntry(
        id: 42,
        title: 'second',
        filePath: '/second.mp3',
      );
      final router = _RecordingRouter();
      final container = ProviderContainer(
        overrides: [
          resonanceSignalOutputProvider.overrideWithValue(router),
          resonanceRepositoryProvider.overrideWithValue(
            _SignalFileRepository({
              first.id: firstSignal.path,
              second.id: secondSignal.path,
            }),
          ),
          playerStateNotifierProvider.overrideWith(
            () => _MutablePlayerStateNotifier(
              const PlayerState(currentEntry: first),
            ),
          ),
          resonanceControllerPresetReconciliationProvider.overrideWith(
            (ref) {},
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(sessionLifecycleProvider).beginSession('test-user');
      container.read(resonanceOutputLifecycleProvider);
      final service = container.read(signalSyncServiceProvider);
      final player =
          container.read(playerStateNotifierProvider.notifier)
              as _MutablePlayerStateNotifier;

      container.read(resonanceControlModeProvider.notifier).state =
          ResonanceControlMode.resonance;
      container
          .read(resonanceIntensityNotifierProvider.notifier)
          .setSwingIntensity(100);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(service.hasTimeline, isTrue);
      expect(service.isActive, isFalse);

      player.emit(const PlayerState(currentEntry: first, isPlaying: true));
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(service.isActive, isTrue);

      player.emit(const PlayerState(currentEntry: second));
      expect(service.hasTimeline, isFalse);
      expect(service.isActive, isFalse);

      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(service.hasTimeline, isTrue);
      expect(service.isActive, isFalse);

      player.emit(const PlayerState());

      expect(service.hasTimeline, isFalse);
      expect(service.isActive, isFalse);
    },
  );

  test('resonance.signal.ignores-stale-A-to-B-to-A-timeline-load', () async {
    final directory = await Directory.systemTemp.createTemp(
      'omao-signal-load-generation-test-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final signalFile = File('${directory.path}/entry.signal.json');
    await signalFile.writeAsString(
      '{"keyframes":[{"timestampMs":0,"swing":100,"vibration":100}]}',
    );
    const firstA = AudioEntry(id: 51, title: 'A', filePath: '/a-first.mp3');
    const b = AudioEntry(id: 52, title: 'B', filePath: '/b.mp3');
    const secondA = AudioEntry(id: 51, title: 'A', filePath: '/a-second.mp3');
    final firstLoad = Completer<String?>();
    final secondLoad = Completer<String?>();
    final repository = _QueuedSignalRepository({
      firstA.id: [firstLoad, secondLoad],
    });
    final container = ProviderContainer(
      overrides: [
        resonanceRepositoryProvider.overrideWithValue(repository),
        playerStateNotifierProvider.overrideWith(
          () => _MutablePlayerStateNotifier(
            const PlayerState(currentEntry: firstA),
          ),
        ),
        resonanceControllerPresetReconciliationProvider.overrideWith((ref) {}),
      ],
    );
    addTearDown(container.dispose);
    container.read(sessionLifecycleProvider).beginSession('test-user');
    container.read(resonanceOutputLifecycleProvider);
    final service = container.read(signalSyncServiceProvider);
    final player =
        container.read(playerStateNotifierProvider.notifier)
            as _MutablePlayerStateNotifier;

    container.read(resonanceControlModeProvider.notifier).state =
        ResonanceControlMode.resonance;
    await Future<void>.delayed(Duration.zero);
    player.emit(const PlayerState(currentEntry: b));
    await Future<void>.delayed(Duration.zero);
    player.emit(const PlayerState(currentEntry: secondA));
    await Future<void>.delayed(Duration.zero);
    expect(repository.requestedEntryIds, [firstA.id, b.id, secondA.id]);

    firstLoad.complete(signalFile.path);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(service.hasTimeline, isFalse);

    secondLoad.complete(signalFile.path);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(service.hasTimeline, isTrue);
    expect(service.isActive, isFalse);
  });

  test(
    'resonance.signal.session-termination-invalidates-pending-timeline-load',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'omao-signal-session-load-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final signalFile = File('${directory.path}/entry.signal.json');
      await signalFile.writeAsString(
        '{"keyframes":[{"timestampMs":0,"swing":100,"vibration":100}]}',
      );
      const entry = AudioEntry(id: 61, title: 'session', filePath: '/session');
      final pendingLoad = Completer<String?>();
      final repository = _QueuedSignalRepository({
        entry.id: [pendingLoad],
      });
      final container = ProviderContainer(
        overrides: [
          resonanceRepositoryProvider.overrideWithValue(repository),
          playerStateNotifierProvider.overrideWith(
            () => _FixedPlayerStateNotifier(entry),
          ),
          resonanceControllerPresetReconciliationProvider.overrideWith(
            (ref) {},
          ),
        ],
      );
      addTearDown(container.dispose);
      final lifecycle = container.read(sessionLifecycleProvider);
      lifecycle.beginSession('test-user');
      container.read(resonanceOutputLifecycleProvider);
      final service = container.read(signalSyncServiceProvider);

      container.read(resonanceControlModeProvider.notifier).state =
          ResonanceControlMode.resonance;
      await Future<void>.delayed(Duration.zero);
      final termination = lifecycle.beginTermination(
        SessionTerminationReason.userLogout,
      );
      pendingLoad.complete(signalFile.path);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      lifecycle.completeTermination(termination);

      expect(service.hasTimeline, isFalse);
      expect(service.isActive, isFalse);
    },
  );

  test(
    'resonance.signal.output-intent-cancellation-invalidates-pending-timeline-load',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'omao-signal-output-cancel-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final signalFile = File('${directory.path}/entry.signal.json');
      await signalFile.writeAsString(
        '{"keyframes":[{"timestampMs":0,"swing":100,"vibration":100}]}',
      );
      const entry = AudioEntry(id: 62, title: 'cancel', filePath: '/cancel');
      final pendingLoad = Completer<String?>();
      final repository = _QueuedSignalRepository({
        entry.id: [pendingLoad],
      });
      final container = ProviderContainer(
        overrides: [
          resonanceRepositoryProvider.overrideWithValue(repository),
          playerStateNotifierProvider.overrideWith(
            () => _MutablePlayerStateNotifier(
              const PlayerState(currentEntry: entry, isPlaying: true),
            ),
          ),
          resonanceControllerPresetReconciliationProvider.overrideWith(
            (ref) {},
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(sessionLifecycleProvider).beginSession('test-user');
      container.read(resonanceOutputLifecycleProvider);
      final service = container.read(signalSyncServiceProvider);

      container.read(resonanceControlModeProvider.notifier).state =
          ResonanceControlMode.resonance;
      container
          .read(resonanceIntensityNotifierProvider.notifier)
          .setSwingIntensity(100);
      await Future<void>.delayed(Duration.zero);
      expect(repository.requestedEntryIds, [entry.id]);

      container
          .read(resonanceIntensityNotifierProvider.notifier)
          .setSwingIntensity(0);
      pendingLoad.complete(signalFile.path);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(service.hasTimeline, isFalse);
      expect(service.isActive, isFalse);
    },
  );

  test(
    'resonance.signal.mode-exit-invalidates-pending-timeline-load',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'omao-signal-mode-exit-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final signalFile = File('${directory.path}/entry.signal.json');
      await signalFile.writeAsString(
        '{"keyframes":[{"timestampMs":0,"swing":100,"vibration":100}]}',
      );
      const entry = AudioEntry(id: 63, title: 'mode exit', filePath: '/mode');
      final pendingLoad = Completer<String?>();
      final repository = _QueuedSignalRepository({
        entry.id: [pendingLoad],
      });
      final container = ProviderContainer(
        overrides: [
          resonanceRepositoryProvider.overrideWithValue(repository),
          playerStateNotifierProvider.overrideWith(
            () => _MutablePlayerStateNotifier(
              const PlayerState(currentEntry: entry, isPlaying: true),
            ),
          ),
          resonanceControllerPresetReconciliationProvider.overrideWith(
            (ref) {},
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(sessionLifecycleProvider).beginSession('test-user');
      container.read(resonanceOutputLifecycleProvider);
      final service = container.read(signalSyncServiceProvider);

      container.read(resonanceControlModeProvider.notifier).state =
          ResonanceControlMode.resonance;
      container
          .read(resonanceIntensityNotifierProvider.notifier)
          .setSwingIntensity(100);
      await Future<void>.delayed(Duration.zero);
      expect(repository.requestedEntryIds, [entry.id]);

      container.read(resonanceControlModeProvider.notifier).state =
          ResonanceControlMode.off;
      pendingLoad.complete(signalFile.path);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(service.hasTimeline, isFalse);
      expect(service.isActive, isFalse);
    },
  );

  test('resonance.signal.dispose-invalidates-pending-timeline-load', () async {
    final directory = await Directory.systemTemp.createTemp(
      'omao-signal-dispose-test-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final signalFile = File('${directory.path}/entry.signal.json');
    await signalFile.writeAsString(
      '{"keyframes":[{"timestampMs":0,"swing":100,"vibration":100}]}',
    );
    const entry = AudioEntry(id: 64, title: 'dispose', filePath: '/dispose');
    final pendingLoad = Completer<String?>();
    final repository = _QueuedSignalRepository({
      entry.id: [pendingLoad],
    });
    final container = ProviderContainer(
      overrides: [
        resonanceRepositoryProvider.overrideWithValue(repository),
        playerStateNotifierProvider.overrideWith(
          () => _MutablePlayerStateNotifier(
            const PlayerState(currentEntry: entry, isPlaying: true),
          ),
        ),
        resonanceControllerPresetReconciliationProvider.overrideWith((ref) {}),
      ],
    );
    container.read(sessionLifecycleProvider).beginSession('test-user');
    container.read(resonanceOutputLifecycleProvider);
    final service = container.read(signalSyncServiceProvider);

    container.read(resonanceControlModeProvider.notifier).state =
        ResonanceControlMode.resonance;
    container
        .read(resonanceIntensityNotifierProvider.notifier)
        .setSwingIntensity(100);
    await Future<void>.delayed(Duration.zero);
    expect(repository.requestedEntryIds, [entry.id]);

    container.dispose();
    pendingLoad.complete(signalFile.path);
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(service.hasTimeline, isFalse);
    expect(service.isActive, isFalse);
  });
}

SignalTimeline _timeline() => const SignalTimeline(
  keyframes: [SignalKeyframe(timestampMs: 0, swing: 100, vibration: 100)],
);

class _RecordingProductOutput implements ResonancePlaybackOutput {
  final frames = <ResonancePlaybackFrame>[];
  var idleCount = 0;

  @override
  Future<void> submitFrame({
    required int lifecycleId,
    required int contentGeneration,
    required ResonancePlaybackFrame frame,
  }) async {
    frames.add(frame);
  }

  @override
  Future<void> requestIdle({
    required int lifecycleId,
    required int contentGeneration,
  }) async {
    idleCount += 1;
  }
}

class _RecordingRouter extends ResonanceSignalOutputRouter {
  var productFrameCount = 0;
  var idleCount = 0;

  @override
  Future<DeviceOutputSubmissionResult> submitForProduct(
    OmaoProductId product,
    DeviceSignalFrame frame,
  ) async {
    productFrameCount++;
    return const DeviceOutputSubmissionResult.accepted();
  }

  @override
  Future<DeviceOutputSubmissionResult> submitForGrant(
    ResonanceRoutedOutputGrant routed,
    DeviceSignalFrame frame,
  ) async {
    productFrameCount++;
    return const DeviceOutputSubmissionResult.accepted();
  }

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async {
    idleCount++;
    return const DeviceOutputSubmissionResult.accepted();
  }
}

class _FixedPlayerStateNotifier extends PlayerStateNotifier {
  _FixedPlayerStateNotifier(this.entry);

  final AudioEntry entry;

  @override
  PlayerState build() => PlayerState(currentEntry: entry);
}

class _MutablePlayerStateNotifier extends PlayerStateNotifier {
  _MutablePlayerStateNotifier(this.initialState);

  final PlayerState initialState;

  @override
  PlayerState build() => initialState;

  void emit(PlayerState next) => state = next;
}

class _NoSignalRepository implements ResonanceRepository {
  const _NoSignalRepository();

  @override
  Future<String?> getSignalFilePathForEntry(int entryId) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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

class _SignalFileRepository implements ResonanceRepository {
  const _SignalFileRepository(this.signalPaths);

  final Map<int, String> signalPaths;

  @override
  Future<String?> getSignalFilePathForEntry(int entryId) async =>
      signalPaths[entryId];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _QueuedSignalRepository implements ResonanceRepository {
  _QueuedSignalRepository(this.signalPaths);

  final Map<int, List<Completer<String?>>> signalPaths;
  final requestedEntryIds = <int>[];

  @override
  Future<String?> getSignalFilePathForEntry(int entryId) {
    requestedEntryIds.add(entryId);
    final queue = signalPaths[entryId];
    if (queue == null || queue.isEmpty) return Future.value(null);
    return queue.removeAt(0).future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
