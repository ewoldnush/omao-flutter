import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../../core/session/session_task_registry.dart';
import '../../../../core/storage/file_manager.dart';
import '../../../device/application/control/device_control_actions.dart';
import '../../../device/application/control/device_output_contract.dart';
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

/// Feature-owned sink for the grant currently issued to Resonance. Device
/// gives this feature only [DeviceSignalOutput], never a port or BLE lease.
final resonanceSignalOutputProvider = Provider<ResonanceSignalOutputRouter>(
  (ref) => ResonanceSignalOutputRouter(),
);

/// Active Device output owner for the explicitly selected Resonance target.
/// A missing/unavailable target deliberately has no owner.
final resonanceSelectedOutputOwnerProvider = Provider<DeviceOutputOwner?>((
  ref,
) {
  final availability = ref.watch(resonanceDeviceTargetProvider);
  if (availability case DeviceTargetAvailable(:final target)) {
    return ref.watch(deviceOutputControlStateProvider(target)).activeOwner;
  }
  return null;
});

/// Whether the explicitly selected Resonance target currently has a
/// Resonance-owned Device grant. This is the Feature's runtime fact; it never
/// reconstructs a global mode from another Feature's UI intent.
final resonanceOutputActiveProvider = Provider<bool>((ref) {
  return ref.watch(resonanceSelectedOutputOwnerProvider) ==
      DeviceOutputOwner.resonance;
});

/// Resonance-owned bridge between Device mode intent and playback lifecycle.
/// Device never reads this provider; UI composition activates it together with
/// [DeviceResonanceControl].
final resonanceOutputLifecycleProvider = Provider<void>((ref) {
  final service = ref.read(signalSyncServiceProvider);
  ref.listen<bool>(resonanceOutputActiveProvider, (_, active) {
    if (!active) service.stop();
  });
  ref.listen(playerStateNotifierProvider, (previous, next) {
    if (!ref.read(resonanceOutputActiveProvider)) return;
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
  final output = ref.read(resonanceSignalOutputProvider);
  final service = SignalSyncService(
    output: output,
    getPosition: () => audioPlayer.player.position,
  );
  Future<void> startForCurrentEntry(int entryId) async {
    final lease = ref.read(sessionLifecycleProvider).activeLease;
    if (lease == null || !ref.read(resonanceOutputActiveProvider)) {
      return;
    }
    final registration = ref
        .read(sessionTaskRegistryProvider)
        .register(lease, label: 'resonance-signal-sync');
    final repository = ref.read(resonanceRepositoryProvider);
    bool canCommit() =>
        lease.isCurrent && ref.read(resonanceOutputActiveProvider);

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

  ref.listen<bool>(resonanceOutputActiveProvider, (previous, active) {
    if (!active) {
      service.stop();
      return;
    }
    final player = ref.read(playerStateNotifierProvider);
    if (player.isPlaying && player.currentEntry != null) {
      unawaited(startForCurrentEntry(player.currentEntry!.id));
    }
  });
  ref.listen(playerStateNotifierProvider, (previous, next) {
    if (!ref.read(resonanceOutputActiveProvider)) return;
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
  ref.onDispose(() {
    // A ProviderContainer disposes its elements in an implementation-defined
    // order. Do not resolve another provider while this output is shutting
    // down: the Device providers may already be gone. Device lifecycle owns
    // the corresponding safety stop for the target/session.
    output.deactivate();
    service.dispose();
  });
  return service;
}

class ResonanceSignalOutputRouter implements DeviceSignalOutput {
  ResonanceSignalOutputRouter();

  var _active = true;
  DeviceOutputGrant? _grant;
  void deactivate() => _active = false;

  void activateGrant(DeviceOutputGrant grant) {
    if (!_active) return;
    _grant = grant;
  }

  Future<void> revokeGrant() async {
    final grant = _grant;
    _grant = null;
    if (grant != null) await grant.output.submitIdle();
  }

  Iterable<DeviceSignalOutput> get _grantOutputs {
    final grant = _grant;
    if (!_active || grant == null) return const <DeviceSignalOutput>[];
    return <DeviceSignalOutput>[grant.output];
  }

  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) =>
      _submit(frame);

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() =>
      _submit(DeviceSignalFrame(levels: const {}));

  Future<DeviceOutputSubmissionResult> _submit(DeviceSignalFrame frame) async {
    final outputs = _grantOutputs.toList(growable: false);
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
