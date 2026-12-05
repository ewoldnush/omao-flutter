import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/devices/models/device_channel.dart';
import '../../../../core/devices/models/omao_product_id.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../../core/session/session_task_registry.dart';
import '../../../../core/storage/file_manager.dart';
import '../../../controller/application/providers/controller_providers.dart';
import '../../../device/application/control/device_control_actions.dart';
import '../../../device/application/control/device_output_contract.dart';
import '../../../device/application/control/device_control_target.dart';
import '../../domain/models/signal_timeline.dart';
import '../services/resonance_output_coordinator.dart';
import '../services/signal_sync_service.dart';
import 'audio_analysis_providers.dart';
import 'player_providers.dart';
import 'resonance_runtime_projection.dart';
import 'resonance_providers.dart';

part 'signal_providers.g.dart';

/// 音频信号分析状态，用于 UI 显示进度反馈。
enum SignalAnalysisStatus { idle, analyzing }

/// 全局信号分析状态 provider，UI 监听此状态显示/隐藏进度弹窗。
final signalAnalysisStatusProvider = StateProvider<SignalAnalysisStatus>(
  (ref) => SignalAnalysisStatus.idle,
);

/// The global Resonance presentation mode.
///
/// This is Resonance UI intent, not a projection of one selected Device's
/// output owner. Device grants remain per-device and will be coordinated by
/// Resonance separately.
enum ResonanceControlMode { off, resonance, preset, story }

final resonanceControlModeProvider = StateProvider<ResonanceControlMode>(
  (ref) => ResonanceControlMode.off,
);

/// Feature-owned sink for all grants currently issued to Resonance. Device
/// gives this feature only [DeviceSignalOutput], never a port or BLE lease.
final resonanceSignalOutputProvider = Provider<ResonanceSignalOutputRouter>(
  (ref) => ResonanceSignalOutputRouter(),
);

/// App-scope, feature-owned coordinator for the per-runtime Resonance grants.
final resonanceOutputCoordinatorProvider = Provider<ResonanceOutputCoordinator>(
  (ref) {
    final coordinator = ResonanceOutputCoordinator(
      actions: ref.read(deviceControlActionsProvider),
      router: ref.read(resonanceSignalOutputProvider),
    );
    ref.onDispose(() => unawaited(coordinator.dispose()));
    return coordinator;
  },
);

final resonanceOutputActiveProvider = Provider<bool>((ref) {
  return ref.watch(resonanceControlModeProvider) ==
      ResonanceControlMode.resonance;
});

/// Entering the synchronous panel does not itself resume output. Resonance
/// reacquires its per-session grants only after a user has set at least one
/// synchronous strength above zero.
final resonanceOutputRequestedProvider = Provider<bool>((ref) {
  if (!ref.watch(resonanceOutputActiveProvider)) return false;
  final intensity = ref.watch(resonanceIntensityNotifierProvider);
  return intensity.swing > 0 ||
      intensity.vibration > 0 ||
      intensity.mioSuction > 0;
});

/// Products for which Resonance currently owns an output grant.
///
/// Slider changes are output intent, not merely local UI state.  This stream
/// therefore lets the panel reject interaction until Device has actually
/// granted the corresponding product (and disables it again on revocation).
final resonanceGrantedProductsProvider =
    StreamProvider.autoDispose<Set<OmaoProductId>>((ref) {
      final coordinator = ref.watch(resonanceOutputCoordinatorProvider);
      late final StreamController<Set<OmaoProductId>> controller;

      void emit(ResonanceSyncState state) {
        controller.add({
          for (final product in OmaoProductId.values)
            if (state.isGrantedFor(product)) product,
        });
      }

      controller = StreamController<Set<OmaoProductId>>(
        onListen: () {
          emit(coordinator.state);
        },
      );
      final subscription = coordinator.states.listen(emit);
      ref.onDispose(() {
        unawaited(subscription.cancel());
        unawaited(controller.close());
      });
      return controller.stream;
    });

/// Keeps Resonance presentation mode aligned when Controller starts a preset.
///
/// Controller owns preset state. This bridge can reconcile the panel on entry
/// without constructing the audio and output lifecycle.
final resonanceControllerPresetReconciliationProvider = Provider<void>((ref) {
  void leaveSynchronousModeWhenControllerStartsPreset() {
    final mode = ref.read(resonanceControlModeProvider);
    if (mode == ResonanceControlMode.story ||
        mode == ResonanceControlMode.preset) {
      return;
    }
    final one = ref.read(oneControllerStateNotifierProvider);
    final mio = ref.read(mioControllerStateNotifierProvider);
    if (one.swingIntensity == 0 &&
        one.vibrationIntensity == 0 &&
        mio.intensity == 0) {
      return;
    }
    // This provider can be first created while the player is building. Delay
    // the state write one microtask so Riverpod never receives a mutation from
    // within another provider's build.
    scheduleMicrotask(() {
      final latestMode = ref.read(resonanceControlModeProvider);
      if (latestMode != ResonanceControlMode.story &&
          latestMode != ResonanceControlMode.preset) {
        // Controller has taken over output ownership. Its preset state is the
        // only state that may remain visible; retaining a synchronous
        // intensity here would make it reappear and resume output when the
        // user later returns to Resonance without making a new adjustment.
        ref
            .read(resonanceIntensityNotifierProvider.notifier)
            .resetIntensities();
        ref.read(resonanceControlModeProvider.notifier).state =
            ResonanceControlMode.preset;
      }
    });
  }

  ref.listen(oneControllerStateNotifierProvider, (_, __) {
    leaveSynchronousModeWhenControllerStartsPreset();
  });
  ref.listen(mioControllerStateNotifierProvider, (_, __) {
    leaveSynchronousModeWhenControllerStartsPreset();
  });
  leaveSynchronousModeWhenControllerStartsPreset();
});

/// Resonance-owned bridge between Device mode intent and playback lifecycle.
/// Device never reads this provider; UI composition activates it together with
/// the Resonance output coordinator.
final resonanceOutputLifecycleProvider = Provider<void>((ref) {
  ref.read(resonanceControllerPresetReconciliationProvider);
  // Construct the service so it owns the sole player-state listener below.
  // This lifecycle bridge only reconciles Device output intent and targets.
  ref.read(signalSyncServiceProvider);
  final coordinator = ref.read(resonanceOutputCoordinatorProvider);

  ref.listen<ResonanceControlMode>(resonanceControlModeProvider, (_, __) {
    final outputRequested = ref.read(resonanceOutputRequestedProvider);
    final targets = ref
        .read(resonanceReadyProductRuntimesProvider)
        .expand((group) => group.runtimes)
        .map(ResonanceOutputTarget.fromRuntime);
    unawaited(
      coordinator.synchronize(
        outputRequested: outputRequested,
        targets: targets,
      ),
    );
  }, fireImmediately: true);
  ref.listen(resonanceReadyProductRuntimesProvider, (_, groups) {
    final outputRequested = ref.read(resonanceOutputRequestedProvider);
    final targets = groups
        .expand((group) => group.runtimes)
        .map(ResonanceOutputTarget.fromRuntime);
    unawaited(
      coordinator.synchronize(
        outputRequested: outputRequested,
        targets: targets,
      ),
    );
  });
  ref.listen<bool>(resonanceOutputRequestedProvider, (_, requested) {
    final targets = ref
        .read(resonanceReadyProductRuntimesProvider)
        .expand((group) => group.runtimes)
        .map(ResonanceOutputTarget.fromRuntime);
    unawaited(
      coordinator.synchronize(outputRequested: requested, targets: targets),
    );
  });
});

@Riverpod(keepAlive: true)
SignalSyncService signalSyncService(Ref ref) {
  final router = ref.read(resonanceSignalOutputProvider);
  final output = ref.read(resonanceOutputCoordinatorProvider);
  final service = SignalSyncService(
    output: output,
    // Keep this lazy: entering Resonance while audio is paused should be able
    // to cache its timeline without constructing the platform player. The
    // position is needed only when an active synchronization tick starts.
    getPosition: () => ref.read(audioPlayerServiceProvider).player.position,
  );
  var timelineLoadGeneration = 0;
  var disposed = false;

  void invalidateTimelineLoad() {
    // The generation, rather than entry ID alone, distinguishes A → B → A:
    // the first A load must never commit into the second A playback stage.
    timelineLoadGeneration++;
  }

  Future<void> startForCurrentEntry(int entryId) async {
    final loadGeneration = ++timelineLoadGeneration;
    final lease = ref.read(sessionLifecycleProvider).activeLease;
    if (lease == null || !ref.read(resonanceOutputActiveProvider)) {
      return;
    }
    final registration = ref
        .read(sessionTaskRegistryProvider)
        .register(lease, label: 'resonance-signal-sync');
    final repository = ref.read(resonanceRepositoryProvider);
    bool canCommit() {
      final currentEntry = ref.read(playerStateNotifierProvider).currentEntry;
      return !disposed &&
          loadGeneration == timelineLoadGeneration &&
          lease.isCurrent &&
          ref.read(resonanceOutputActiveProvider) &&
          currentEntry?.id == entryId;
    }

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
          if (canCommit()) {
            ref.read(signalAnalysisStatusProvider.notifier).state =
                SignalAnalysisStatus.idle;
          }
        }
      }
      final timeline = SignalTimeline.fromJson(
        json.decode(await File(path).readAsString()) as Map<String, dynamic>,
      );
      final player = ref.read(playerStateNotifierProvider);
      if (canCommit() && player.currentEntry?.id == entryId) {
        // A paused entry may pre-load its timeline so resume does not need a
        // second file/analysis round-trip. Re-read both player and Resonance
        // intent at commit time: an entry may have changed playback state
        // while its signal file was loading. Without an explicit non-zero
        // Resonance request, retain only the cached timeline and never start
        // a synchronization timer.
        service.start(
          timeline,
          isPlaybackActive:
              player.isPlaying && ref.read(resonanceOutputRequestedProvider),
        );
      }
    } catch (_) {
      // Missing or malformed optional signal files never break audio playback.
    } finally {
      registration.complete();
    }
  }

  ref.listen<bool>(resonanceOutputRequestedProvider, (previous, requested) {
    if (!requested) {
      invalidateTimelineLoad();
      service.stop();
      return;
    }
    final player = ref.read(playerStateNotifierProvider);
    if (player.currentEntry != null) {
      unawaited(startForCurrentEntry(player.currentEntry!.id));
    }
  });
  ref.listen<bool>(resonanceOutputActiveProvider, (_, active) {
    if (!active) {
      invalidateTimelineLoad();
      service.stop();
      return;
    }
    final player = ref.read(playerStateNotifierProvider);
    // Keep the existing paused-entry preload optimization, but never start a
    // playing sync loop until a user has requested non-zero strength.
    if (!ref.read(resonanceOutputRequestedProvider) &&
        !player.isPlaying &&
        player.currentEntry != null) {
      unawaited(startForCurrentEntry(player.currentEntry!.id));
    }
  });
  ref.listen(playerStateNotifierProvider, (previous, next) {
    final previousEntryId = previous?.currentEntry?.id;
    final nextEntryId = next.currentEntry?.id;
    final entryChanged = previousEntryId != nextEntryId;
    final playbackChanged = previous?.isPlaying != next.isPlaying;

    // Position, duration, playlist title and other presentation-only player
    // updates must not restart the synchronization timer.
    if (!entryChanged && !playbackChanged) return;

    // A simultaneous entry and playback update belongs to the new entry. Do
    // not resume the previous timeline while the new one is loading.
    if (entryChanged) {
      invalidateTimelineLoad();
      // Stop the previous content synchronously before loading the next one.
      // [SignalSyncService.stop] only clears its timer/timeline and asks the
      // existing output capability for idle; it neither releases a Resonance
      // grant nor changes output intent, so Device arbitration is untouched.
      service.stop();
      if (!ref.read(resonanceOutputActiveProvider)) return;
      if (nextEntryId != null) {
        unawaited(startForCurrentEntry(nextEntryId));
      }
      return;
    }

    if (!ref.read(resonanceOutputRequestedProvider)) return;

    if (!next.isPlaying) {
      service.pause();
    } else if (nextEntryId != null) {
      if (service.hasTimeline) {
        service.resume();
      } else {
        unawaited(startForCurrentEntry(nextEntryId));
      }
    }
  });
  ref.listen(resonanceIntensityNotifierProvider, (_, intensity) {
    service.setIntensity(
      swingPercent: intensity.swing,
      vibrationPercent: intensity.vibration,
      mioSuctionPercent: intensity.mioSuction,
    );
  });
  ref.onDispose(() {
    // A ProviderContainer disposes its elements in an implementation-defined
    // order. Do not resolve another provider while this output is shutting
    // down: the Device providers may already be gone. Device lifecycle owns
    // the corresponding safety stop for the target/session.
    disposed = true;
    invalidateTimelineLoad();
    router.deactivate();
    service.dispose();
  });
  return service;
}

class ResonanceSignalOutputRouter {
  ResonanceSignalOutputRouter();

  var _active = true;
  Map<String, ResonanceRoutedOutputGrant> _grants =
      const <String, ResonanceRoutedOutputGrant>{};
  final Set<void Function(DeviceSignalControlTarget)> _rejectedGrantListeners =
      <void Function(DeviceSignalControlTarget)>{};

  void addRejectedGrantListener(
    void Function(DeviceSignalControlTarget) listener,
  ) => _rejectedGrantListeners.add(listener);

  void removeRejectedGrantListener(
    void Function(DeviceSignalControlTarget) listener,
  ) => _rejectedGrantListeners.remove(listener);

  void deactivate() {
    _active = false;
    _grants = const <String, ResonanceRoutedOutputGrant>{};
  }

  void replaceGrants(Iterable<ResonanceRoutedOutputGrant> grants) {
    if (!_active) return;
    _grants = Map<String, ResonanceRoutedOutputGrant>.unmodifiable({
      for (final routed in grants) routed.grant.target.key: routed,
    });
  }

  void _notifyRejectedGrant(DeviceSignalControlTarget target) {
    for (final listener in List<void Function(DeviceSignalControlTarget)>.of(
      _rejectedGrantListeners,
    )) {
      listener(target);
    }
  }

  Iterable<ResonanceRoutedOutputGrant> get _routedGrants =>
      _active ? _grants.values : const <ResonanceRoutedOutputGrant>[];

  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) =>
      _submit(frame);

  Future<DeviceOutputSubmissionResult> submitIdle() =>
      _submit(DeviceSignalFrame(levels: const {}));

  Future<DeviceOutputSubmissionResult> submitForProduct(
    OmaoProductId product,
    DeviceSignalFrame frame,
  ) => _submit(frame, product: product);

  Future<DeviceOutputSubmissionResult> submitForGrant(
    ResonanceRoutedOutputGrant routed,
    DeviceSignalFrame frame,
  ) async {
    if (!_active ||
        _grants[routed.grant.target.key]?.grant.id != routed.grant.id) {
      return DeviceOutputSubmissionResult.rejected(
        DeviceOutputSubmissionStatus.notAuthorized,
      );
    }
    final result = await routed.grant.output.submit(_frameFor(routed, frame));
    if (!result.isAccepted) _notifyRejectedGrant(routed.grant.target);
    return result;
  }

  Future<DeviceOutputSubmissionResult> _submit(
    DeviceSignalFrame frame, {
    OmaoProductId? product,
  }) async {
    final grants = _routedGrants
        .where((routed) => product == null || routed.product == product)
        .toList(growable: false);
    if (grants.isEmpty) {
      return DeviceOutputSubmissionResult.rejected(
        DeviceOutputSubmissionStatus.notAuthorized,
      );
    }
    final results = await Future.wait(
      grants.map(
        (routed) => routed.grant.output.submit(_frameFor(routed, frame)),
      ),
    );
    for (var index = 0; index < results.length; index++) {
      if (results[index].status != DeviceOutputSubmissionStatus.accepted) {
        _notifyRejectedGrant(grants[index].grant.target);
      }
    }
    return results.any(
          (result) => result.status == DeviceOutputSubmissionStatus.accepted,
        )
        ? const DeviceOutputSubmissionResult.accepted()
        : results.first;
  }

  DeviceSignalFrame _frameFor(
    ResonanceRoutedOutputGrant routed,
    DeviceSignalFrame frame,
  ) => switch (routed.product) {
    // MIO has one physical motor. A non-zero swing level must never be sent
    // to its single-motor profile; it consumes the vibration/suction level.
    OmaoProductId.omaoMio => DeviceSignalFrame(
      levels: <WaveformChannel, int>{
        WaveformChannel.vibration: frame.levelOf(WaveformChannel.vibration),
      },
      durationMs: frame.durationMs,
      delayMs: frame.delayMs,
    ),
    // Device output rejects empty frames.  A one-motor MIO idle frame is
    // already materialized above as `{vibration: 0}`; make the two-motor ONE
    // idle frame explicit as well so both motors are instructed to stop.
    OmaoProductId.omaoOne when frame.levels.isEmpty => DeviceSignalFrame(
      levels: const <WaveformChannel, int>{
        WaveformChannel.swing: 0,
        WaveformChannel.vibration: 0,
      },
      durationMs: frame.durationMs,
      delayMs: frame.delayMs,
    ),
    OmaoProductId.omaoOne => frame,
  };
}

/// A granted output annotated with the product-specific frame encoder that
/// must be used before a shared Resonance frame reaches it.
class ResonanceRoutedOutputGrant {
  const ResonanceRoutedOutputGrant({
    required this.product,
    required this.grant,
  });

  final OmaoProductId product;
  final DeviceOutputGrant grant;
}

/// 共鸣模式专用的强度状态，与控制器页面的预设强度独立。
@Riverpod(keepAlive: true)
class ResonanceIntensityNotifier extends _$ResonanceIntensityNotifier {
  @override
  ({int swing, int vibration, int mioSuction}) build() => (
    swing: 0,
    vibration: 0,
    mioSuction: 0,
  );

  void setSwingIntensity(int value) {
    state = (
      swing: value,
      vibration: state.vibration,
      mioSuction: state.mioSuction,
    );
  }

  void setVibrationIntensity(int value) {
    state = (
      swing: state.swing,
      vibration: value,
      mioSuction: state.mioSuction,
    );
  }

  void setMioSuctionIntensity(int value) {
    state = (swing: state.swing, vibration: state.vibration, mioSuction: value);
  }

  void resetIntensities() {
    state = (swing: 0, vibration: 0, mioSuction: 0);
  }
}
