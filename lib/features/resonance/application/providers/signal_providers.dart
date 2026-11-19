import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../../core/session/session_task_registry.dart';
import '../../../../core/storage/file_manager.dart';
import '../../../device/application/control/device_output_participant_registry.dart';
import '../../../device/application/control/device_control_providers.dart'
    show
        deviceOutputParticipantRegistryProvider,
        deviceResonanceIntensityIntentProvider,
        signalModeNotifierProvider;
import '../../../device/application/control/device_feature_signal_output.dart';
import '../../../device/application/control/device_output_mode.dart';
import '../../../device/application/control/device_signal_control_registry.dart';
import '../../../device/application/control/device_signal_output_port.dart';
import '../../../device/application/control/device_target_provider.dart';
import '../control/resonance_device_target.dart';
import '../../domain/models/signal_timeline.dart';
import '../services/signal_sync_service.dart';
import 'audio_analysis_providers.dart';
import 'player_providers.dart';
import 'resonance_providers.dart';

part 'signal_providers.g.dart';

/// 音频信号分析状态，用于 UI 显示进度反馈。
enum SignalAnalysisStatus { idle, analyzing }

/// 全局信号分析状态 provider，UI 监听此状态显示/隐藏进度弹窗。
final signalAnalysisStatusProvider = StateProvider<SignalAnalysisStatus>(
  (ref) => SignalAnalysisStatus.idle,
);

/// Resonance-owned bridge between Device mode intent and playback lifecycle.
/// Device never reads this provider; UI composition activates it together with
/// [DeviceResonanceControl].
final resonanceOutputLifecycleProvider = Provider<void>((ref) {
  final service = ref.read(signalSyncServiceProvider);
  ref.listen<SignalMode>(signalModeNotifierProvider, (_, mode) {
    if (mode != SignalMode.resonance) service.stop();
  });
  ref.listen(deviceResonanceIntensityIntentProvider, (_, intent) {
    ref.read(resonanceIntensityNotifierProvider.notifier)
      ..setSwingIntensity(intent.swing)
      ..setVibrationIntensity(intent.vibration);
  });
  ref.listen(playerStateNotifierProvider, (previous, next) {
    if (ref.read(signalModeNotifierProvider) != SignalMode.resonance) return;
    if (next.isPlaying) {
      service.resume();
    } else {
      service.pause();
    }
  });
});

@Riverpod(keepAlive: true)
SignalSyncService signalSyncService(Ref ref) {
  final audioPlayer = ref.read(audioPlayerServiceProvider);
  final output = _ResonanceOutputRouter();
  final service = SignalSyncService(
    output: output,
    getPosition: () => audioPlayer.player.position,
  );
  final participants = ref.read(deviceOutputParticipantRegistryProvider);
  participants.registerFactory(
    source: DeviceOutputParticipantSource.resonance,
    factory:
        (context) => _ResonanceOutputParticipant(
          service: service,
          output: output,
          context: context,
        ),
  );
  Future<void> startForCurrentEntry(int entryId) async {
    final lease = ref.read(sessionLifecycleProvider).activeLease;
    if (lease == null ||
        ref.read(signalModeNotifierProvider) != SignalMode.resonance) {
      return;
    }
    final registration = ref
        .read(sessionTaskRegistryProvider)
        .register(lease, label: 'resonance-signal-sync');
    final repository = ref.read(resonanceRepositoryProvider);
    bool canCommit() =>
        lease.isCurrent &&
        ref.read(signalModeNotifierProvider) == SignalMode.resonance;

    try {
      var path = await repository.getSignalFilePathForEntry(entryId);
      if (!canCommit()) return;

      // Analysis belongs to Resonance because its generated timeline is a
      // Resonance asset, not a Device concern.
      if (path == null) {
        final entry = await repository.getEntry(entryId);
        if (!canCommit() || entry == null) return;
        ref.read(signalAnalysisStatusProvider.notifier).state =
            SignalAnalysisStatus.analyzing;
        try {
          path = await ref
              .read(audioAnalysisServiceProvider)
              .analyzeAndSave(
                audioFilePath: entry.filePath,
                entryId: entryId,
                importDir: ref.read(fileManagerProvider).getImportDirectory(),
              );
          if (!canCommit()) return;
          await repository.insertSignalFile(entryId, path);
          if (!canCommit()) return;
        } catch (error) {
          AppLogger().warning(
            '[Signal] Analysis failed for entry $entryId: $error',
          );
          return;
        } finally {
          if (lease.isCurrent) {
            ref.read(signalAnalysisStatusProvider.notifier).state =
                SignalAnalysisStatus.idle;
          }
        }
      }
      final timeline = SignalTimeline.fromJson(
        json.decode(await File(path).readAsString()) as Map<String, dynamic>,
      );
      final player = ref.read(playerStateNotifierProvider);
      if (canCommit() &&
          player.isPlaying &&
          player.currentEntry?.id == entryId) {
        service.start(timeline, isPlaybackActive: true);
      }
    } catch (_) {
      // Missing or malformed optional signal files never break audio playback.
    } finally {
      registration.complete();
    }
  }

  ref.listen<SignalMode>(signalModeNotifierProvider, (previous, next) {
    if (next != SignalMode.resonance) {
      service.stop();
      return;
    }
    final player = ref.read(playerStateNotifierProvider);
    if (player.isPlaying && player.currentEntry != null) {
      unawaited(startForCurrentEntry(player.currentEntry!.id));
    }
  });
  ref.listen(playerStateNotifierProvider, (previous, next) {
    if (ref.read(signalModeNotifierProvider) != SignalMode.resonance) return;
    if (!next.isPlaying) {
      service.pause();
    } else if (next.currentEntry != null) {
      if (previous?.currentEntry?.id == next.currentEntry?.id &&
          service.hasTimeline) {
        service.resume();
      } else {
        unawaited(startForCurrentEntry(next.currentEntry!.id));
      }
    }
  });
  ref.listen(resonanceIntensityNotifierProvider, (_, intensity) {
    service.setIntensity(
      swingPercent: intensity.swing,
      vibrationPercent: intensity.vibration,
    );
  });
  ref.listen(deviceResonanceIntensityIntentProvider, (_, intent) {
    ref.read(resonanceIntensityNotifierProvider.notifier)
      ..setSwingIntensity(intent.swing)
      ..setVibrationIntensity(intent.vibration);
  });
  ref.onDispose(() {
    // A ProviderContainer disposes its elements in an implementation-defined
    // order. Do not resolve another provider while this output is shutting
    // down: the Device providers may already be gone. Device lifecycle owns
    // the corresponding safety stop for the target/session.
    output.deactivate();
    participants.unregisterFactory(DeviceOutputParticipantSource.resonance);
    service.dispose();
  });
  return service;
}

class _ResonanceOutputParticipant implements DeviceOutputParticipant {
  _ResonanceOutputParticipant({
    required SignalSyncService service,
    required _ResonanceOutputRouter output,
    required DeviceOutputParticipantContext context,
  }) : _service = service,
       _output = output,
       _context = context {
    _output.attach(_context);
  }

  final SignalSyncService _service;
  final _ResonanceOutputRouter _output;
  final DeviceOutputParticipantContext _context;

  @override
  void clearIntent() {
    // Device invokes this after revocation. The shared audio service stops in
    // [onOutputRevoked] only once no authorized target remains.
  }

  @override
  void dispose() {
    _output.detach(_context.target);
    if (!_output.hasActiveTargets) _service.stop();
  }

  @override
  void onOutputGranted() => _output.activate(_context);

  @override
  void onOutputRevoked() {
    _output.deactivateTarget(_context.target);
    if (!_output.hasActiveTargets) _service.stop();
  }

  @override
  void stop() {
    if (_output.isActiveFor(_context.target)) _service.stop();
  }
}

class _ResonanceOutputRouter implements DeviceFeatureSignalOutput {
  _ResonanceOutputRouter();

  var _active = true;
  final Map<String, DeviceOutputParticipantContext> _contexts = {};
  final Map<String, DeviceOutputParticipantContext> _activeContexts = {};

  @override
  DeviceOutputProducerId get producer =>
      _activeContexts.values.firstOrNull?.output.producer ??
      (throw StateError('No Device participant has granted Resonance output.'));

  @override
  DeviceSignalControlTarget get target {
    final context = _activeContexts.values.firstOrNull;
    if (context == null) {
      throw StateError('No Device participant has granted Resonance output.');
    }
    return context.target;
  }

  void deactivate() => _active = false;

  void attach(DeviceOutputParticipantContext context) {
    if (!_active) return;
    _contexts[context.target.key] = context;
  }

  /// Device grants one exact target/session to this producer. The router does
  /// not resolve a target from UI selection or look up a Device control domain.
  void activate(DeviceOutputParticipantContext context) {
    if (!_active || _contexts[context.target.key] != context) return;
    _activeContexts[context.target.key] = context;
  }

  void deactivateTarget(DeviceSignalControlTarget target) {
    _activeContexts.remove(target.key);
  }

  bool get hasActiveTargets => _activeContexts.isNotEmpty;

  bool isActiveFor(DeviceSignalControlTarget target) =>
      _activeContexts.containsKey(target.key);

  void detach(DeviceSignalControlTarget target) {
    _contexts.remove(target.key);
    deactivateTarget(target);
  }

  Iterable<DeviceFeatureSignalOutput> get _outputs {
    if (!_active) return const <DeviceFeatureSignalOutput>[];
    return _activeContexts.values.map((context) => context.output);
  }

  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) =>
      _submit(frame);

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() =>
      _submit(DeviceSignalFrame(levels: const {}));

  Future<DeviceOutputSubmissionResult> _submit(DeviceSignalFrame frame) async {
    final outputs = _outputs.toList(growable: false);
    if (outputs.isEmpty) {
      return DeviceOutputSubmissionResult.rejected(
        DeviceOutputSubmissionStatus.notAuthorized,
      );
    }
    final results = await Future.wait(
      outputs.map((output) => output.submit(frame)),
    );
    return results.any(
          (result) => result.status == DeviceOutputSubmissionStatus.accepted,
        )
        ? const DeviceOutputSubmissionResult.accepted()
        : results.first;
  }
}

/// 共鸣模式专用的强度状态，与控制器页面的预设强度独立。
@Riverpod(keepAlive: true)
class ResonanceIntensityNotifier extends _$ResonanceIntensityNotifier {
  @override
  ({int swing, int vibration}) build() {
    ref.listen(deviceResonanceIntensityIntentProvider, (_, intent) {
      state = intent;
      _applyToSyncService();
    });
    ref.listen<DeviceTargetAvailability>(resonanceDeviceTargetProvider, (
      prev,
      next,
    ) {
      if (next is! DeviceTargetAvailable &&
          (state.swing != 0 || state.vibration != 0)) {
        state = (swing: 0, vibration: 0);
      }
    });
    return (swing: 0, vibration: 0);
  }

  void setSwingIntensity(int value) {
    state = (swing: value, vibration: state.vibration);
    _applyToSyncService();
  }

  void setVibrationIntensity(int value) {
    state = (swing: state.swing, vibration: value);
    _applyToSyncService();
  }

  void resetIntensities() {
    state = (swing: 0, vibration: 0);
    _applyToSyncService();
  }

  void _applyToSyncService() {
    ref
        .read(signalSyncServiceProvider)
        .setIntensity(
          swingPercent: state.swing,
          vibrationPercent: state.vibration,
        );
  }
}
