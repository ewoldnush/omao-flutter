import 'dart:async';

import 'package:flutter/services.dart';

import '../../../../core/platform/background_device_control_bridge.dart';
import '../models/background_control_models.dart' as model;
import 'background_control_wire_codec.dart';

/// Typed adapter sharing the existing channel and its single native handler.
/// The coordinator owns the lifetime of the installed action handler.
class BackgroundControlBridge {
  BackgroundControlBridge(
    this._transport, {
    this.operationTimeout = const Duration(seconds: 5),
  }) {
    if (operationTimeout <= Duration.zero) {
      throw ArgumentError.value(operationTimeout, 'operationTimeout');
    }
  }

  final BackgroundDeviceControlBridge _transport;
  final Duration operationTimeout;
  Future<bool> Function(model.BackgroundControlNativeAction action)? _handler;
  Future<void> _responseTail = Future<void>.value();
  final Map<(int, int), Future<void>> _hideOperations = {};
  final Map<int, Future<void>> _invalidationOperations = {};

  void installHandler(
    Future<bool> Function(model.BackgroundControlNativeAction action) handler,
  ) {
    if (_handler != null || _transport.multiProductHandler != null) {
      throw StateError('Background control handler already installed');
    }
    _handler = handler;
    _transport.multiProductHandler = _handleCall;
  }

  Future<Object?> _handleCall(MethodCall call) async {
    model.BackgroundControlNativeAction action;
    try {
      action = BackgroundControlWireCodec.decodeAction(call);
    } on FormatException {
      return false;
    }
    final handler = _handler;
    if (handler == null) return false;
    return handler(action);
  }

  Future<bool> show(model.BackgroundControlSnapshot snapshot) async =>
      await _transport
          .invokeMultiProduct<bool>(
            'showFloatingWindow',
            BackgroundControlWireCodec.snapshot(snapshot),
          )
          .timeout(operationTimeout) ??
      false;

  Future<void> _syncNow(model.BackgroundControlSnapshot snapshot) async {
    final result = await _transport
        .invokeMultiProduct<bool>(
          'syncFloatingUi',
          BackgroundControlWireCodec.snapshot(snapshot),
        )
        .timeout(operationTimeout);
    if (result != true) throw StateError('Floating window sync failed');
  }

  Future<void> sync(
    model.BackgroundControlSnapshot Function() latestSnapshot,
  ) => _enqueue(() => _syncNow(latestSnapshot()));

  /// Drain commands already admitted before removing the matching window.
  Future<void> waitForSync() => _responseTail;

  Future<T> _enqueue<T>(Future<T> Function() operation) {
    final completion = Completer<T>();
    _responseTail = _responseTail.then((_) async {
      try {
        completion.complete(await operation());
      } catch (error, stackTrace) {
        completion.completeError(error, stackTrace);
      }
    });
    return completion.future;
  }

  /// Completes a native click only after its response snapshot is applied.
  /// [latestSnapshot] is read when this task runs, never when it is queued.
  Future<bool> synchronizeAction({
    required int sessionGeneration,
    required int activationGeneration,
    required bool accepted,
    required bool Function() isCurrent,
    required model.BackgroundControlSnapshot Function() latestSnapshot,
  }) {
    _validateIdentity(sessionGeneration, activationGeneration);
    return _enqueue(() async {
      if (!isCurrent()) return false;
      final snapshot = latestSnapshot();
      if (snapshot.sessionGeneration != sessionGeneration ||
          snapshot.activationGeneration != activationGeneration ||
          !isCurrent()) {
        return false;
      }
      await _syncNow(snapshot);
      return isCurrent() && accepted;
    });
  }

  Future<void> hide(int sessionGeneration, int activationGeneration) async {
    await beginHide(sessionGeneration, activationGeneration).timeout(operationTimeout);
  }

  /// Returns the actual platform operation, without discarding it on timeout.
  Future<void> beginHide(int sessionGeneration, int activationGeneration) {
    _validateIdentity(sessionGeneration, activationGeneration);
    final identity = (sessionGeneration, activationGeneration);
    final existing = _hideOperations[identity];
    if (existing != null) return existing;
    late final Future<void> operation;
    operation = _transport
        .invokeMultiProduct<void>('hideFloatingWindow', {
          'sessionGeneration': sessionGeneration,
          'activationGeneration': activationGeneration,
        })
        .then<void>((_) {
          if (identical(_hideOperations[identity], operation)) _hideOperations.remove(identity);
        }, onError: (Object error, StackTrace stack) {
          if (identical(_hideOperations[identity], operation)) _hideOperations.remove(identity);
          Error.throwWithStackTrace(error, stack);
        });
    _hideOperations[identity] = operation;
    return operation;
  }

  Future<void> moveToBackground(
    int sessionGeneration,
    int activationGeneration,
  ) async {
    _validateIdentity(sessionGeneration, activationGeneration);
    await _transport
        .invokeMultiProduct<void>('moveAppToBackground', {
          'sessionGeneration': sessionGeneration,
          'activationGeneration': activationGeneration,
        })
        .timeout(operationTimeout);
  }

  Future<bool> isOverlayPermissionGranted() async {
    final granted = await _transport
        .invokeMultiProduct<bool>('isOverlayPermissionGranted', null)
        .timeout(operationTimeout);
    if (granted == null) throw StateError('Invalid overlay permission result');
    return granted;
  }

  Future<void> openOverlayPermissionSettings() async {
    await _transport
        .invokeMultiProduct<void>('openOverlayPermissionSettings', null)
        .timeout(operationTimeout);
  }

  Future<void> invalidateSession(int sessionGeneration) async {
    await beginInvalidation(sessionGeneration).timeout(operationTimeout);
  }

  /// Account invalidation can itself remove a window and must also be reused.
  Future<void> beginInvalidation(int sessionGeneration) {
    if (sessionGeneration < 0) {
      throw ArgumentError.value(sessionGeneration, 'sessionGeneration');
    }
    final existing = _invalidationOperations[sessionGeneration];
    if (existing != null) return existing;
    late final Future<void> operation;
    operation = _transport
        .invokeMultiProduct<void>('invalidateSession', {
          'sessionGeneration': sessionGeneration,
        })
        .then<void>((_) {
          if (identical(_invalidationOperations[sessionGeneration], operation)) _invalidationOperations.remove(sessionGeneration);
        }, onError: (Object error, StackTrace stack) {
          if (identical(_invalidationOperations[sessionGeneration], operation)) _invalidationOperations.remove(sessionGeneration);
          Error.throwWithStackTrace(error, stack);
        });
    _invalidationOperations[sessionGeneration] = operation;
    return operation;
  }

  void _validateIdentity(int sessionGeneration, int activationGeneration) {
    if (sessionGeneration < 0 || activationGeneration <= 0) {
      throw ArgumentError('Invalid background control identity');
    }
  }

  void dispose() {
    if (_handler == null) return;
    _handler = null;
    _transport.multiProductHandler = null;
  }
}
