import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/omao_product_id.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../domain/models/device_connection_status.dart';
import '../models/background_control_models.dart';
import '../services/background_control_coordinator.dart';
import 'background_control_products_provider.dart';
import 'background_control_window_session_provider.dart';

class BackgroundControlUiEvent {
  const BackgroundControlUiEvent.failure(this.failure, this.generation)
    : recoveryRequested = false;
  const BackgroundControlUiEvent.recovery()
    : failure = null,
      generation = null,
      recoveryRequested = true;
  final BackgroundControlFailure? failure;
  final int? generation;
  final bool recoveryRequested;
}

/// App-wide owner for the new protocol; it is activated by the entry migration.
final backgroundControlCoordinatorProvider = NotifierProvider<
  BackgroundControlCoordinatorOwner,
  BackgroundDeviceControlUiState
>(BackgroundControlCoordinatorOwner.new);

class BackgroundControlCoordinatorOwner
    extends Notifier<BackgroundDeviceControlUiState> {
  BackgroundControlCoordinator? _coordinator;
  int? _generation;
  int? _retirementAttemptedGeneration;
  Future<void>? _retiring;
  bool _disposed = false;
  bool _cleanupPromptPending = false;
  final _events = StreamController<BackgroundControlUiEvent>.broadcast(
    sync: true,
  );
  Stream<BackgroundControlUiEvent> get events => _events.stream;

  (int, int)? get permissionToken {
    final coordinator = _coordinator;
    final generation = _generation;
    final activation = coordinator?.activationGeneration;
    if (generation == null || activation == null) return null;
    return (generation, activation);
  }

  @override
  BackgroundDeviceControlUiState build() {
    ref.listen(backgroundControlProductsProvider, (_, __) {
      _coordinator?.productsChanged();
    });
    final lifecycle = ref.read(sessionLifecycleProvider);
    final subscription = lifecycle.changes.listen((snapshot) {
      final generation = _generation;
      if (generation != null &&
          (!snapshot.isActive || snapshot.generation != generation)) {
        unawaited(_retire());
      }
    });
    final listener = AppLifecycleListener(
      onStateChange: (next) {
        final coordinator = _coordinator;
        if (coordinator != null) {
          if (next == AppLifecycleState.hidden) {
            coordinator.applicationBackgrounded();
          } else if (next == AppLifecycleState.resumed) {
            unawaited(coordinator.applicationResumed());
          }
        }
      },
    );
    ref.onDispose(() {
      _disposed = true;
      listener.dispose();
      unawaited(subscription.cancel());
      unawaited(_events.close());
      final coordinator = _coordinator;
      if (coordinator != null) unawaited(coordinator.dispose());
    });
    return const BackgroundDeviceControlUiState();
  }

  Future<void> requestEnable(OmaoProductId productId) async {
    final pending = _retiring;
    if (pending != null) await pending;
    if (_disposed || state.phase == BackgroundControlPhase.cleanupFailed) {
      return;
    }
    final lease = ref.read(sessionLifecycleProvider).activeLease;
    if (lease == null) return;
    final initial =
        ref
            .read(backgroundControlProductsProvider)
            .where((product) => product.productId == productId)
            .firstOrNull;
    if (initial == null ||
        initial.connectionStatus != DeviceConnectionStatus.connected ||
        !initial.canControl ||
        initial.logicalDeviceId == null ||
        initial.connectionSessionId == null) {
      return;
    }
    bool entryIsCurrent() {
      final current =
          ref
              .read(backgroundControlProductsProvider)
              .where((product) => product.productId == productId)
              .firstOrNull;
      return current != null &&
          current.connectionStatus == DeviceConnectionStatus.connected &&
          current.canControl &&
          current.logicalDeviceId == initial.logicalDeviceId &&
          current.connectionSessionId == initial.connectionSessionId;
    }

    if (_coordinator != null && _generation != lease.generation) {
      await _retire();
      if (_disposed || state.phase == BackgroundControlPhase.cleanupFailed) {
        return;
      }
    }
    if (_coordinator == null) {
      final make = ref.read(backgroundCoordinatorFactoryProvider);
      _generation = lease.generation;
      _coordinator = make(
        lease,
        (next) {
          if (!_disposed) {
            if (next.phase == BackgroundControlPhase.cleanupFailed &&
                state.phase != BackgroundControlPhase.cleanupFailed) {
              _cleanupPromptPending = true;
            }
            state = next;
          }
        },
        (failure) {
          if (!_disposed &&
              lease.isCurrent &&
              _generation == lease.generation) {
            _events.add(
              BackgroundControlUiEvent.failure(failure, lease.generation),
            );
          }
        },
      );
    }
    await _coordinator?.requestEnable(entryIsCurrent: entryIsCurrent);
  }

  Future<void> confirmPermission() async {
    final coordinator = _coordinator;
    if (coordinator != null) await coordinator.confirmPermission();
  }

  Future<void> permissionHostDestroyed((int, int)? token) async {
    if (token == null || token != permissionToken) return;
    final coordinator = _coordinator;
    if (coordinator != null) await coordinator.permissionHostDestroyed();
  }

  Future<void> close() async {
    final coordinator = _coordinator;
    if (coordinator != null) await coordinator.close();
  }

  Future<void> retryCleanup() async {
    final generation = _generation;
    final coordinator = _coordinator;
    if (generation == null || coordinator == null) return;
    if (!ref.read(sessionLifecycleProvider).isActiveGeneration(generation)) {
      await _retire(retry: true);
    } else {
      await coordinator.close();
    }
  }

  void showCleanupRecovery() {
    if (!_disposed && state.phase == BackgroundControlPhase.cleanupFailed) {
      _events.add(const BackgroundControlUiEvent.recovery());
    }
  }

  bool takeCleanupPrompt() {
    if (!_cleanupPromptPending ||
        state.phase != BackgroundControlPhase.cleanupFailed) {
      return false;
    }
    _cleanupPromptPending = false;
    return true;
  }

  /// Called by the account shutdown participant before Device safety cleanup.
  Future<void> terminateSessionControl() => _retire();

  Future<void> _retire({bool retry = false}) {
    final pending = _retiring;
    if (pending != null) return pending;
    final coordinator = _coordinator;
    final generation = _generation;
    if (coordinator == null || generation == null) return Future.value();
    if (!retry &&
        _retirementAttemptedGeneration == generation &&
        coordinator.state.phase == BackgroundControlPhase.cleanupFailed) {
      return Future.value();
    }
    _retirementAttemptedGeneration = generation;
    final completed = Completer<void>();
    _retiring = completed.future;
    unawaited(() async {
      try {
        await coordinator.terminateSession(generation);
        if (coordinator.state.phase != BackgroundControlPhase.cleanupFailed) {
          await coordinator.dispose();
          _coordinator = null;
          _generation = null;
          _retirementAttemptedGeneration = null;
        }
      } finally {
        _retiring = null;
        completed.complete();
      }
    }());
    return completed.future;
  }
}
