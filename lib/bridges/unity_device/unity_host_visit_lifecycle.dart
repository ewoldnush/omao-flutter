import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/logging/app_logger.dart';
import '../../core/platform/native_bridge.dart';
import '../../core/platform/unity_host_protocol.dart';
import '../../core/session/session_lifecycle.dart';
import 'story_unity_device_bridge.dart';
import 'unity_communication_coordinator.dart';
import 'unity_device_bridge.dart';

typedef UnityHostHandshakeCall =
    Future<UnityHostHandshake> Function(String entryOperationId);
typedef UnityHostAdmittedHandshakeCall = Future<UnityHostHandshake> Function(
    String entryOperationId, UnityHostAdmissionEvidence evidence);
typedef UnityHostEntryCall = Future<void> Function(String entryOperationId);
typedef UnityHostFinishCall =
    Future<UnityHostTerminalResult> Function(
      String entryOperationId, {
      required bool notifyUnity,
      required String reason,
    });

final class _HostEntry {
  _HostEntry(this.operation, this.entryId, [this.admission]);
  UnityDeviceOperationIdentity operation;
  final String entryId;
  final UnityHostAdmissionEvidence? admission;
  late Future<bool> handshake;
  final Completer<void> stopped = Completer<void>();
  bool cancelled = false;
  bool shown = false;
  bool terminalIssued = false;
  int? hostToken;
}

/// Shared across provider rebuilds. A pending native Future owns this slot
/// until it actually settles, even after its lifecycle is disposed.
final class UnityTerminalSlot {
  bool _reserved = false;
  Object? _holder;
  _HostEntry? _owner;
  Future<void>? _inFlight;
  _HostEntry? _awaitingReturn;
  (UnityDeviceVisit, String)? _lastEnded;
  void Function(UnityDeviceVisit, String)? _terminationObserver;
  final _listeners = <void Function()>{};
  void notify() {
    for (final listener in List.of(_listeners)) { try { listener(); } catch (_) {} }
  }
}

final _appUnityTerminalSlot = UnityTerminalSlot();

/// Owns one native handshake. Cancellation is sent immediately with its
/// original ID; a late handshake/show completion can only cancel that ID.
final class UnityHostVisitLifecycle {
  UnityHostVisitLifecycle({
    required this.bridge,
    required this.communication,
    required this.handshake,
    this.handshakeAdmitted,
    required this.show,
    required this.cancel,
    this.finish,
    UnityTerminalSlot? terminalSlot,
  }) : _terminalSlot = terminalSlot ?? UnityTerminalSlot() {
    communication.setHostLifecycleFaultHandler(_onCommunicationFault);
    communication.setHostRecoveryHandler(_recoverCurrent);
    communication.setHostPresentationHandler(_onHostPresentation);
    communication.setHostEndedHandler(_onHostEnded);
    communication.setRuntimeLostHandler(_onRuntimeLost);
    bridge.setResyncRequestHandler(_requestResync);
  }

  final UnityDeviceBridge bridge;
  final UnityCommunicationCoordinator communication;
  final UnityHostHandshakeCall handshake;
  final UnityHostAdmittedHandshakeCall? handshakeAdmitted;
  final UnityHostEntryCall show;
  final UnityHostEntryCall cancel;
  final UnityHostFinishCall? finish;
  _HostEntry? _entry;
  final Map<int, UnityHostEvent> _earlyRuntimeLost = {};
  void Function(UnityDeviceVisit)? _runtimeLostObserver;
  void setRuntimeLostObserver(void Function(UnityDeviceVisit)? observer) => _runtimeLostObserver = observer;

  void _onRuntimeLost(UnityHostEvent event) {
    final entry = _entry;
    if (entry == null || entry.cancelled || entry.entryId != event.entryOperationId ||
        entry.admission == null || entry.admission!.nativeIncarnation != event.nativeIncarnation) return;
    if (entry.hostToken == null) {
      if (!_earlyRuntimeLost.containsKey(event.hostVisitToken) && _earlyRuntimeLost.length == 4) return;
      _earlyRuntimeLost[event.hostVisitToken] = event;
      return;
    }
    if (entry.hostToken != event.hostVisitToken) return;
    _earlyRuntimeLost.clear();
    _runtimeLostObserver?.call(entry.operation.visit);
  }
  _HostEntry? get _awaitingReturn => _terminalSlot._awaitingReturn;
  set _awaitingReturn(_HostEntry? value) => _terminalSlot._awaitingReturn = value;
  final UnityTerminalSlot _terminalSlot;
  bool get _terminalReserved => _terminalSlot._reserved;
  set _terminalReserved(bool value) => _terminalSlot._reserved = value;
  _HostEntry? get _terminalOwner => _terminalSlot._owner;
  set _terminalOwner(_HostEntry? value) => _terminalSlot._owner = value;
  Future<void>? get _terminalInFlight => _terminalSlot._inFlight;
  set _terminalInFlight(Future<void>? value) => _terminalSlot._inFlight = value;
  UnityHostTerminalResult? lastTerminalResult;
  bool get terminalRequestPending => _terminalInFlight != null;
  bool get terminalBusy => _terminalReserved || _terminalInFlight != null;
  String? entryForVisit(UnityDeviceVisit visit) {
    final entry = _entry;
    return entry != null && _sameVisit(entry.operation.visit, visit) ? entry.entryId : null;
  }
  bool wasVisitEnded(UnityDeviceVisit visit, String entryId) {
    final ended = _terminalSlot._lastEnded;
    return ended != null && _sameVisit(ended.$1, visit) && ended.$2 == entryId;
  }
  void Function() observeTerminalSlot(void Function() observer) {
    _terminalSlot._listeners.add(observer);
    return () => _terminalSlot._listeners.remove(observer);
  }
  void setTerminationObserver(void Function(UnityDeviceVisit, String)? observer) {
    _terminalSlot._terminationObserver = observer;
  }
  void _onHostEnded(UnityHostEvent event) {
    final entry = _awaitingReturn;
    if (entry == null || event.entryOperationId != entry.entryId ||
        event.hostVisitToken != entry.hostToken || entry.admission == null ||
        event.nativeIncarnation != entry.admission!.nativeIncarnation) return;
    _publishEnded(entry);
  }
  void _publishEnded(_HostEntry entry) {
    if (!identical(_awaitingReturn, entry)) return;
    _awaitingReturn = null;
    _terminalSlot._lastEnded = (entry.operation.visit, entry.entryId);
    _terminalSlot._terminationObserver?.call(entry.operation.visit, entry.entryId);
  }

  bool reserveTerminal() {
    if (_terminalReserved || _terminalInFlight != null) return false;
    _terminalReserved = true;
    _terminalSlot._holder = this;
    _terminalSlot.notify();
    return true;
  }

  void releaseUnusedTerminal() {
    if (identical(_terminalSlot._holder, this) &&
        _terminalOwner == null &&
        _terminalInFlight == null) {
      _terminalReserved = false;
      _terminalSlot._holder = null;
      _terminalSlot.notify();
    }
  }

  void Function(UnityDeviceVisit, bool)? _presentationObserver;
  void Function(UnityDeviceVisit, String)? _handshakeObserver;

  void setHandshakeObserver(void Function(UnityDeviceVisit, String)? observer) {
    _handshakeObserver = observer;
  }

  void setPresentationObserver(
    void Function(UnityDeviceVisit, bool)? observer,
  ) {
    _presentationObserver = observer;
  }

  void _onHostPresentation(
    UnityDeviceOperationIdentity operation,
    bool presented,
  ) {
    final entry = _entry;
    if (entry == null ||
        !_current(entry) ||
        !identical(entry.operation, operation)) {
      return;
    }
    if (presented && !entry.shown) {
      if (!bridge.confirmShown(operation.visit)) return;
      entry.shown = true;
      communication.deviceReadyChanged();
    }
    _presentationObserver?.call(operation.visit, presented);
  }

  bool _sameVisit(UnityDeviceVisit left, UnityDeviceVisit right) =>
      left.sessionGeneration == right.sessionGeneration &&
      left.token == right.token;
  bool _current(_HostEntry entry) =>
      identical(_entry, entry) &&
      !entry.cancelled &&
      bridge.isCurrentOperation(entry.operation);

  /// Registers the startup deadline before starting any platform Future.
  bool begin(UnityDeviceVisit visit, {UnityHostAdmissionEvidence? admission}) =>
      _reduce(() => _begin(visit, admission));

  bool _begin(UnityDeviceVisit visit, UnityHostAdmissionEvidence? admission) {
    final operation = bridge.currentOperation;
    if (operation == null || !_sameVisit(operation.visit, visit)) return false;
    final previous = _entry;
    if (previous != null &&
        !previous.cancelled &&
        _sameVisit(previous.operation.visit, visit))
      return true;
    if (previous != null) _cancel(previous);
    if (!_terminalReserved && !reserveTerminal()) return false;
    if (!identical(_terminalSlot._holder, this)) return false;
    if (_terminalOwner != null || _terminalInFlight != null) return false;
    if (!communication.begin(operation)) return false;
    final entryId = communication.entryOperationId;
    if (entryId == null) return false;
    if (admission != null && handshakeAdmitted == null) return false;
    final entry = _HostEntry(operation, entryId, admission);
    _earlyRuntimeLost.clear();
    _terminalOwner = entry;
    _entry = entry;
    AppLogger().unityEntry(
      'host begin entry=$entryId deadlineMs=${bridge.startupDeadlineMs}',
    );
    entry.handshake = _handshake(entry);
    return true;
  }

  Future<bool> _handshake(_HostEntry entry) async {
    try {
      AppLogger().unityEntry('handshake start entry=${entry.entryId}');
      final admission = entry.admission;
      final result = admission == null
          ? await handshake(entry.entryId)
          : await handshakeAdmitted!(entry.entryId, admission);
      var accepted = false;
      bridge.dispatchAsyncEvent(() {
        if (!_current(entry)) return;
        accepted = communication.bindHandshake(entry.operation, result);
        if (accepted) entry.hostToken = result.hostVisitToken;
        if (accepted) _handshakeObserver?.call(entry.operation.visit, entry.entryId);
        if (accepted) {
          final event = _earlyRuntimeLost[result.hostVisitToken];
          _earlyRuntimeLost.clear();
          if (event != null) _onRuntimeLost(event);
        }
        if (!accepted) communication.startupFailed(entry.operation);
      });
      AppLogger().unityEntry(
        'handshake returned entry=${entry.entryId} hostToken=${result.hostVisitToken} canRelay=${result.canRelay} accepted=$accepted',
      );
      if (!accepted) {
        _finishNative(entry);
        return false;
      }
      return true;
    } catch (error) {
      AppLogger().unityEntry(
        'handshake failed entry=${entry.entryId} errorType=${error.runtimeType}',
      );
      bridge.dispatchAsyncEvent(() {
        if (_current(entry)) communication.startupFailed(entry.operation);
      });
      _finishNative(entry);
      return false;
    }
  }

  Future<bool> showVisit(UnityDeviceVisit visit) async {
    final entry = _entry;
    AppLogger().unityEntry(
      'show visit requested generation=${visit.sessionGeneration} visit=${visit.token} entry=${entry?.entryId}',
    );
    if (entry == null ||
        !_sameVisit(entry.operation.visit, visit) ||
        !_current(entry))
      return false;
    if (!await Future.any<bool>([
          entry.handshake,
          entry.stopped.future.then((_) => false),
        ]) ||
        !_current(entry) ||
        entry.stopped.isCompleted)
      return false;
    var mayShow = false;
    bridge.dispatchAsyncEvent(() {
      mayShow =
          _current(entry) && communication.isStartupCurrent(entry.operation);
    });
    if (!mayShow) return false;
    if (entry.shown) {
      return Future.any<bool>([
        _showNative(entry, visit, null),
        entry.stopped.future.then((_) => false),
      ]);
    }
    final deadline = bridge.startupDeadlineMs;
    if (deadline == null) return false;
    final remaining = deadline - bridge.clock.elapsedMilliseconds;
    if (remaining <= 0) {
      bridge.dispatchAsyncEvent(() {
        if (_current(entry)) communication.startupFailed(entry.operation);
      });
      return false;
    }
    late Timer timer;
    void armDisplayDeadline() {
      final delay = deadline - bridge.clock.elapsedMilliseconds;
      timer = Timer(
        Duration(milliseconds: delay > 0 ? delay : 0),
        () => bridge.dispatchAsyncEvent(() {
          if (!_current(entry) || entry.stopped.isCompleted) return;
          if (bridge.clock.elapsedMilliseconds < deadline) {
            armDisplayDeadline();
          } else {
            communication.startupFailed(entry.operation);
            _stopWaiting(entry);
          }
        }),
      );
    }

    armDisplayDeadline();
    try {
      return await Future.any<bool>([
        _showNative(entry, visit, deadline),
        entry.stopped.future.then((_) => false),
      ]);
    } finally {
      timer.cancel();
    }
  }

  Future<bool> _showNative(
    _HostEntry entry,
    UnityDeviceVisit visit,
    int? deadline,
  ) async {
    try {
      AppLogger().unityEntry(
        'show native start entry=${entry.entryId} deadlineMs=$deadline',
      );
      await show(entry.entryId);
      var accepted = false;
      bridge.dispatchAsyncEvent(() {
        if (!_current(entry) || entry.stopped.isCompleted) return;
        if (deadline != null && bridge.clock.elapsedMilliseconds >= deadline) {
          communication.startupFailed(entry.operation);
          return;
        }
        if (!communication.isStartupCurrent(entry.operation)) return;
        // The platform reply only acknowledges the launch request.
        // It is not evidence that the host reached the foreground.
        accepted = true;
      });
      AppLogger().unityEntry(
        'show native returned entry=${entry.entryId} accepted=$accepted',
      );
      if (!accepted) {
        _finishNative(entry);
        return false;
      }
      return true;
    } catch (error) {
      AppLogger().unityEntry(
        'show native failed entry=${entry.entryId} errorType=${error.runtimeType}',
      );
      bridge.dispatchAsyncEvent(() {
        if (_current(entry)) communication.startupFailed(entry.operation);
      });
      _finishNative(entry);
      return false;
    }
  }

  bool continueEntry(UnityDeviceVisit visit) =>
      _reduce(() => _continueEntry(visit));

  /// Accepts a next-story identity and its communication context together.
  bool nextStory(UnityDeviceVisit visit) {
    final entry = _entry;
    if (entry == null || !_sameVisit(entry.operation.visit, visit)) {
      final operation = bridge.currentOperation;
      if (operation != null && _sameVisit(operation.visit, visit)) {
        bridge.forceClose(
          operation,
          receivedAtMs: bridge.clock.elapsedMilliseconds,
        );
      }
      return false;
    }
    final accepted = bridge.nextStoryTransaction(
      visit,
      before: () {
        if (!_current(entry) || !communication.canAdvance(entry.operation))
          return false;
        communication.settleDueBeforeEntry();
        return _current(entry) && communication.canAdvance(entry.operation);
      },
      commit: (operation) {
        entry.operation = operation;
        return communication.continueEntry(operation);
      },
    );
    if (!accepted) return false;
    if (communication.fault != null && !communication.isRecovering) {
      if (!recover(visit)) {
        final operation = bridge.currentOperation;
        if (operation != null && _sameVisit(operation.visit, visit)) {
          bridge.forceClose(
            operation,
            receivedAtMs: bridge.clock.elapsedMilliseconds,
          );
        }
      }
    } else {
      communication.deviceReadyChanged();
    }
    return true;
  }

  bool _continueEntry(UnityDeviceVisit visit) {
    final entry = _entry;
    final operation = bridge.currentOperation;
    if (entry == null ||
        entry.cancelled ||
        operation == null ||
        !_sameVisit(entry.operation.visit, visit) ||
        !_sameVisit(operation.visit, visit) ||
        !communication.continueEntry(operation))
      return false;
    entry.operation = operation;
    return true;
  }

  /// Explicit recovery may require a new native reservation when no token was
  /// issued for the old attempt. The old Future keeps its original identity.
  bool recover(UnityDeviceVisit visit) => _reduce(() => _recover(visit));

  bool _recoverCurrent() {
    final entry = _entry;
    return entry != null && recover(entry.operation.visit);
  }

  bool _requestResync(UnityDeviceVisit visit) {
    final entry = _entry;
    if (entry == null ||
        !_sameVisit(entry.operation.visit, visit) ||
        !_current(entry))
      return false;
    if (communication.fault != null || communication.isRecovering)
      return recover(visit);
    return bridge.recordResync(visit);
  }

  bool _recover(UnityDeviceVisit visit) {
    final previous = _entry;
    if (previous == null ||
        !_sameVisit(previous.operation.visit, visit) ||
        !_current(previous) ||
        !communication.recover(previous.operation))
      return false;
    final entryId = communication.entryOperationId;
    if (entryId == null) return false;
    if (entryId != previous.entryId) {
      previous.cancelled = true;
      _stopWaiting(previous);
      _finishNative(previous);
      if (_terminalInFlight != null || _terminalReserved) return false;
      if (!reserveTerminal()) return false;
      final replacement = _HostEntry(previous.operation, entryId);
      _terminalOwner = replacement;
      _entry = replacement;
      replacement.handshake = _handshake(replacement);
    }
    return true;
  }

  bool end(UnityDeviceVisit visit, {String reason = 'unknown'}) =>
      _reduce(() => _end(visit, reason));

  bool _end(UnityDeviceVisit visit, String reason) {
    final entry = _entry;
    if (entry == null || !_sameVisit(entry.operation.visit, visit))
      return false;
    _cancel(
      entry,
      reason: reason,
      notifyUnity:
          entry.shown &&
          (reason == 'flutter-story-route-exit' ||
              reason == 'sceneChangeFailed'),
    );
    return true;
  }

  bool _reduce(bool Function() action) {
    var result = false;
    bridge.dispatchAsyncEvent(() {
      result = action();
    });
    return result;
  }

  void _cancel(
    _HostEntry entry, {
    bool notifyUnity = false,
    String reason = 'startup-or-session-end',
  }) {
    if (entry.cancelled) return;
    entry.cancelled = true;
    _stopWaiting(entry);
    if (identical(_entry, entry)) {
      _entry = null;
      communication.end();
    }
    _finishNative(entry, notifyUnity: notifyUnity, reason: reason);
  }

  void _stopWaiting(_HostEntry entry) {
    if (!entry.stopped.isCompleted) entry.stopped.complete();
  }

  void _finishNative(
    _HostEntry entry, {
    bool notifyUnity = false,
    String reason = 'startup-failure',
  }) {
    if (entry.terminalIssued || !identical(_terminalOwner, entry)) return;
    entry.terminalIssued = true;
    _awaitingReturn = entry;
    lastTerminalResult = null;
    final call = finish;
    late final Future<void> operation;
    operation = Future<void>.sync(() async {
          if (call == null) {
            await cancel(entry.entryId);
          } else {
            final result = await call(
              entry.entryId,
              notifyUnity: notifyUnity,
              reason: reason,
            );
            lastTerminalResult = result;
            if (result.hostState == 'ended') _publishEnded(entry);
          }
        })
        .then<void>(
          (_) {},
          onError: (Object error, StackTrace stack) {
            lastTerminalResult = const UnityHostTerminalResult(
              notification: 'unknown',
              hostState: 'unknown',
            );
            AppLogger().unityEntry(
              'terminal failed entry=${entry.entryId} errorType=${error.runtimeType}',
            );
          },
        )
        .whenComplete(() {
          if (identical(_terminalInFlight, operation)) _terminalInFlight = null;
          if (identical(_terminalOwner, entry)) {
            _terminalOwner = null;
            _terminalReserved = false;
            _terminalSlot._holder = null;
          }
          _terminalSlot.notify();
        });
    _terminalInFlight = operation;
    _terminalSlot.notify();
    // Observation expiry never releases the underlying platform request slot.
    unawaited(
      operation.timeout(
        const Duration(seconds: 2),
        onTimeout: () {
          lastTerminalResult = const UnityHostTerminalResult(
            notification: 'unknown',
            hostState: 'unknown',
          );
          AppLogger().unityEntry(
            'terminal observation unknown entry=${entry.entryId}',
          );
        },
      ),
    );
  }

  void _onCommunicationFault(UnityCommunicationFault fault) {
    final entry = _entry;
    AppLogger().unityEntry(
      'communication fault=${fault.name} entry=${entry?.entryId} shown=${entry?.shown}',
    );
    if (entry != null &&
        !entry.cancelled &&
        !communication.entryCompleted &&
        (fault == UnityCommunicationFault.startupUnknown || !entry.shown)) {
      _stopWaiting(entry);
      communication.hostReservationCancelled(entry.operation);
      _finishNative(entry);
    }
  }

  void observeSession(SessionSnapshot snapshot) {
    final entry = _entry;
    if (entry != null &&
        (!snapshot.isActive ||
            snapshot.generation != entry.operation.visit.sessionGeneration)) {
      _cancel(entry, reason: 'session-terminating');
    }
  }

  void dispose() {
    final entry = _entry;
    if (entry != null) _cancel(entry);
    releaseUnusedTerminal();
    communication.setHostLifecycleFaultHandler(null);
    communication.setHostRecoveryHandler(null);
    communication.setHostPresentationHandler(null);
    communication.setHostEndedHandler(null);
    communication.setRuntimeLostHandler(null);
    _runtimeLostObserver = null;
    _earlyRuntimeLost.clear();
    _presentationObserver = null;
    bridge.setResyncRequestHandler(null);
  }
}

final unityHostNativeBridgeProvider = Provider<NativeBridge>(
  (ref) => NativeBridge(),
);

/// Application-owned host identities survive Story data and route rebuilds.
final unityHostVisitLifecycleProvider = Provider<UnityHostVisitLifecycle>((
  ref,
) {
  final bridge = ref.read(unityDeviceBridgeProvider);
  final communication = ref.read(unityDeviceCommunicationProvider);
  final native = ref.read(unityHostNativeBridgeProvider);
  final lifecycle = UnityHostVisitLifecycle(
    bridge: bridge,
    communication: communication,
    handshake: native.beginUnityVisit,
    handshakeAdmitted: native.beginUnityVisitWithAdmission,
    show: native.showUnityVisit,
    cancel: native.cancelUnityVisit,
    finish: native.finishUnityVisit,
    terminalSlot: _appUnityTerminalSlot,
  );
  final subscription = ref
      .read(sessionLifecycleProvider)
      .changes
      .listen(
        (snapshot) =>
            bridge.dispatchAsyncEvent(() => lifecycle.observeSession(snapshot)),
      );
  ref.onDispose(() {
    unawaited(subscription.cancel());
    lifecycle.dispose();
  });
  return lifecycle;
});
