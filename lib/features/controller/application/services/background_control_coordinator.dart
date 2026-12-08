import 'dart:async';

import '../models/background_control_models.dart';
import 'background_control_bridge.dart';
import 'background_control_window_session.dart';

/// Coordinates one global overlay. UI and account lifecycle own this object;
/// the Android host remains responsible for window and visibility facts.
class BackgroundControlCoordinator {
  BackgroundControlCoordinator({
    required BackgroundControlBridge bridge,
    required BackgroundControlWindowSession Function(int activation)
    createSession,
    required bool Function() isLeaseCurrent,
    required void Function(BackgroundDeviceControlUiState state) onState,
    this.onFailure,
  }) : _bridge = bridge,
       _createSession = createSession,
       _isLeaseCurrent = isLeaseCurrent,
       _onState = onState {
    _bridge.installHandler(_onNativeAction);
  }

  final BackgroundControlBridge _bridge;
  final BackgroundControlWindowSession Function(int activation) _createSession;
  final bool Function() _isLeaseCurrent;
  final void Function(BackgroundDeviceControlUiState state) _onState;
  final void Function(BackgroundControlFailure failure)? onFailure;
  BackgroundDeviceControlUiState _state =
      const BackgroundDeviceControlUiState();
  BackgroundControlWindowSession? _window;
  Future<void>? _showInFlight;
  Future<void>? _cleanupInFlight;
  int _activationCounter = 0;
  int? _activeActivation;
  bool _attached = false;
  bool _backgroundSeen = false;
  bool _disposed = false;
  bool _checkingPermission = false;
  bool _cancelIfPermissionDenied = false;
  int? _permissionCheckActivation;
  bool _deferredPermissionCheck = false;
  bool _deferredCancelIfDenied = false;
  int? _failedInvalidationGeneration;
  bool Function()? _pendingEntryIsCurrent;

  BackgroundDeviceControlUiState get state => _state;
  int? get activationGeneration => _activeActivation;

  void _setPhase(BackgroundControlPhase phase) {
    if (_disposed) return;
    _state = BackgroundDeviceControlUiState(phase: phase);
    _onState(_state);
  }

  bool _current(int activation) =>
      !_disposed && _isLeaseCurrent() && _activeActivation == activation;

  Future<void> requestEnable({bool Function()? entryIsCurrent}) async {
    if (_disposed ||
        !_isLeaseCurrent() ||
        _state.phase != BackgroundControlPhase.off) {
      return;
    }
    final activation = ++_activationCounter;
    _activeActivation = activation;
    _pendingEntryIsCurrent = entryIsCurrent;
    _setPhase(BackgroundControlPhase.activating);
    try {
      final granted = await _bridge.isOverlayPermissionGranted();
      if (!_current(activation)) return;
      if (!granted) {
        _setPhase(BackgroundControlPhase.awaitingPermissionConfirmation);
        return;
      }
      await _activate(activation);
    } catch (_) {
      if (_current(activation)) {
        onFailure?.call(BackgroundControlFailure.activation);
        await close();
      }
    }
  }

  Future<void> confirmPermission() async {
    if (_state.phase != BackgroundControlPhase.awaitingPermissionConfirmation ||
        !_isLeaseCurrent()) {
      return;
    }
    final activation = _activeActivation;
    if (activation == null) return;
    _setPhase(BackgroundControlPhase.awaitingSystemPermission);
    var activating = false;
    try {
      final granted = await _bridge.isOverlayPermissionGranted();
      if (!_current(activation) ||
          _state.phase != BackgroundControlPhase.awaitingSystemPermission) {
        return;
      }
      if (granted) {
        activating = true;
        await _activate(activation);
        return;
      }
      await _bridge.openOverlayPermissionSettings();
    } catch (_) {
      if (_current(activation)) {
        onFailure?.call(
          activating
              ? BackgroundControlFailure.activation
              : BackgroundControlFailure.permissionSettings,
        );
        await close();
      }
    }
  }

  Future<void> permissionHostDestroyed() async {
    if (_state.phase == BackgroundControlPhase.awaitingPermissionConfirmation ||
        _state.phase == BackgroundControlPhase.awaitingSystemPermission) {
      await close();
    }
  }

  Future<void> _activate(int activation) async {
    if (!_current(activation)) return;
    if (_pendingEntryIsCurrent?.call() == false) {
      await close();
      return;
    }
    _setPhase(BackgroundControlPhase.activating);
    final window = _createSession(activation);
    _window = window;
    _pendingEntryIsCurrent = null;
    _attached = false;
    _backgroundSeen = false;
    final showDone = Completer<void>();
    _showInFlight = showDone.future;
    bool shown;
    try {
      shown = await _bridge.show(window.snapshot());
    } finally {
      showDone.complete();
      _showInFlight = null;
    }
    if (!_current(activation)) return;
    if (!shown) throw StateError('Floating window was not attached');
    _attached = true;
    try {
      await _bridge.sync(window.snapshot);
    } catch (_) {
      if (_current(activation)) {
        onFailure?.call(BackgroundControlFailure.synchronization);
        await close();
      }
      return;
    }
    if (!_current(activation)) return;
    await _bridge.moveToBackground(
      window.sessionGeneration,
      window.activationGeneration,
    );
    if (!_current(activation)) return;
    if (!_backgroundSeen) {
      throw StateError('Application did not enter background');
    }
    _setPhase(BackgroundControlPhase.on);
  }

  /// Projection updates are read again when the queued sync actually runs.
  void productsChanged() {
    if (_window == null && _pendingEntryIsCurrent?.call() == false) {
      unawaited(close());
      return;
    }
    final window = _window;
    if (window == null || !window.isCurrent) return;
    window.observeProducts();
    if (!_attached) return;
    final activation = _activeActivation;
    if (activation == null) return;
    unawaited(_syncProjection(window, activation));
  }

  Future<void> _syncProjection(
    BackgroundControlWindowSession window,
    int activation,
  ) async {
    try {
      await _bridge.sync(window.snapshot);
    } catch (_) {
      if (_current(activation)) {
        onFailure?.call(BackgroundControlFailure.synchronization);
        await close();
      }
    }
  }

  Future<bool> _onNativeAction(BackgroundControlNativeAction action) async {
    if (_disposed || !_isLeaseCurrent()) return false;
    if (action is BackgroundControlOverlayPermissionGranted) {
      return _checkSystemPermission(cancelWhenDenied: false);
    }
    final window = _window;
    if (window == null || !window.isCurrent) return false;
    switch (action) {
      case BackgroundControlChannelLevel():
        if (!_attached) return false;
        if (_state.phase != BackgroundControlPhase.on) {
          return window.rejectChannelLevel(action);
        }
        return window.handleChannelLevel(action);
      case BackgroundControlOpenApp(
        :final sessionGeneration,
        :final activationGeneration,
      ):
        if (!_matches(window, sessionGeneration, activationGeneration)) {
          return false;
        }
        await close();
        return true;
      case BackgroundControlWindowInvalidated(
        :final sessionGeneration,
        :final activationGeneration,
        :final reason,
      ):
        if (!_matches(window, sessionGeneration, activationGeneration)) {
          return false;
        }
        onFailure?.call(switch (reason) {
          BackgroundControlWindowInvalidationReason.permissionRevoked =>
            BackgroundControlFailure.permissionRevoked,
          BackgroundControlWindowInvalidationReason.windowDetached =>
            BackgroundControlFailure.windowUnavailable,
          BackgroundControlWindowInvalidationReason.windowOperationFailed =>
            BackgroundControlFailure.synchronization,
        });
        await close();
        return true;
      case BackgroundControlHostVisibilityChanged(
        :final sessionGeneration,
        :final activationGeneration,
        :final visibility,
      ):
        if (!_matches(window, sessionGeneration, activationGeneration)) {
          return false;
        }
        if (visibility == BackgroundControlHostVisibility.background) {
          _backgroundSeen = true;
        } else if (_backgroundSeen) {
          await close();
        }
        return true;
      case BackgroundControlOverlayPermissionGranted():
        return false;
    }
  }

  bool _matches(
    BackgroundControlWindowSession window,
    int session,
    int activation,
  ) =>
      window.sessionGeneration == session &&
      window.activationGeneration == activation;

  /// Record a hidden app even if the native window is still attaching.
  void applicationBackgrounded() {
    if (_window != null &&
        (_state.phase == BackgroundControlPhase.activating ||
            _state.phase == BackgroundControlPhase.on)) {
      _backgroundSeen = true;
    }
  }

  /// Permission settings and the first activation remain distinct from return.
  Future<void> applicationResumed() async {
    if (_state.phase == BackgroundControlPhase.awaitingSystemPermission) {
      await _checkSystemPermission(cancelWhenDenied: true);
      return;
    }
    if (_backgroundSeen &&
        (_state.phase == BackgroundControlPhase.activating ||
            _state.phase == BackgroundControlPhase.on)) {
      await close();
    }
  }

  Future<bool> _checkSystemPermission({required bool cancelWhenDenied}) async {
    if (_state.phase != BackgroundControlPhase.awaitingSystemPermission) {
      return false;
    }
    if (_checkingPermission) {
      if (_permissionCheckActivation == _activeActivation) {
        _cancelIfPermissionDenied |= cancelWhenDenied;
      } else {
        _deferredPermissionCheck = true;
        _deferredCancelIfDenied |= cancelWhenDenied;
      }
      return false;
    }
    _checkingPermission = true;
    _cancelIfPermissionDenied = cancelWhenDenied;
    final activation = _activeActivation;
    if (activation == null) {
      _checkingPermission = false;
      return false;
    }
    _permissionCheckActivation = activation;
    try {
      final granted = await _bridge.isOverlayPermissionGranted();
      if (!_current(activation) ||
          _state.phase != BackgroundControlPhase.awaitingSystemPermission) {
        return false;
      }
      if (!granted) {
        if (_cancelIfPermissionDenied) await close();
        return false;
      }
      await _activate(activation);
      return _current(activation);
    } catch (_) {
      if (_current(activation)) {
        onFailure?.call(BackgroundControlFailure.activation);
        await close();
      }
      return false;
    } finally {
      _checkingPermission = false;
      _cancelIfPermissionDenied = false;
      _permissionCheckActivation = null;
      final runDeferred = _deferredPermissionCheck;
      final deferredCancel = _deferredCancelIfDenied;
      _deferredPermissionCheck = false;
      _deferredCancelIfDenied = false;
      if (runDeferred &&
          !_disposed &&
          _state.phase == BackgroundControlPhase.awaitingSystemPermission) {
        unawaited(_checkSystemPermission(cancelWhenDenied: deferredCancel));
      }
    }
  }

  /// Revoke the native account generation even if normal window cleanup fails.
  Future<void> terminateSession(int sessionGeneration) async {
    _activeActivation = null;
    _pendingEntryIsCurrent = null;
    final window = _window;
    window?.close();
    _attached = false;
    _setPhase(BackgroundControlPhase.closing);
    final operation = _bridge.beginInvalidation(sessionGeneration);
    var succeeded = false;
    void acceptLateSuccess() {
      if (_disposed || _failedInvalidationGeneration != sessionGeneration ||
          !identical(_window, window)) return;
      _failedInvalidationGeneration = null;
      _window = null;
      _setPhase(BackgroundControlPhase.off);
    }
    unawaited(operation.then<void>((_) {
      succeeded = true;
      acceptLateSuccess();
    }, onError: (Object _, StackTrace __) {}));
    Object? invalidateError;
    try {
      await operation.timeout(_bridge.operationTimeout);
      _failedInvalidationGeneration = null;
    } on TimeoutException {
      _failedInvalidationGeneration = sessionGeneration;
      _setPhase(BackgroundControlPhase.cleanupFailed);
      if (succeeded) acceptLateSuccess();
      return;
    } catch (error) {
      invalidateError = error;
    }
    await close();
    if (invalidateError != null) {
      _failedInvalidationGeneration = sessionGeneration;
      _setPhase(BackgroundControlPhase.cleanupFailed);
    }
  }

  Future<void> close() {
    if (_failedInvalidationGeneration != null) return Future.value();
    final pending = _cleanupInFlight;
    if (pending != null) return pending;
    _activeActivation = null;
    _pendingEntryIsCurrent = null;
    final window = _window;
    window?.close();
    _attached = false;
    if (window == null) {
      _setPhase(BackgroundControlPhase.off);
      return Future.value();
    }
    _setPhase(BackgroundControlPhase.closing);
    final completion = Completer<void>();
    _cleanupInFlight = completion.future;
    unawaited(() async {
      try {
        await _showInFlight;
        await _bridge.waitForSync();
        final operation = _bridge.beginHide(
          window.sessionGeneration,
          window.activationGeneration,
        );
        var succeeded = false;
        void acceptLateSuccess() {
          if (_disposed || !identical(_window, window) ||
              _failedInvalidationGeneration != null) return;
          _window = null;
          _setPhase(BackgroundControlPhase.off);
        }
        unawaited(operation.then<void>((_) {
          succeeded = true;
          if (_state.phase == BackgroundControlPhase.cleanupFailed) acceptLateSuccess();
        }, onError: (Object _, StackTrace __) {}));
        try {
          await operation.timeout(_bridge.operationTimeout);
          acceptLateSuccess();
        } catch (_) {
          _setPhase(BackgroundControlPhase.cleanupFailed);
          if (succeeded) acceptLateSuccess();
        }
      } catch (_) {
        _setPhase(BackgroundControlPhase.cleanupFailed);
      } finally {
        _cleanupInFlight = null;
        completion.complete();
      }
    }());
    return completion.future;
  }

  Future<void> dispose() async {
    if (_state.phase == BackgroundControlPhase.cleanupFailed) return;
    await close();
    if (_state.phase == BackgroundControlPhase.cleanupFailed) return;
    _bridge.dispose();
    _disposed = true;
  }
}
