import 'dart:async';

import '../../core/platform/unity_host_protocol.dart';
import 'story_unity_device_bridge.dart';
import 'unity_communication_coordinator.dart';
import 'unity_device_bridge.dart';

typedef UnityHostHandshakeCall = Future<UnityHostHandshake> Function(String entryOperationId);
typedef UnityHostEntryCall = Future<void> Function(String entryOperationId);

final class _HostEntry {
  _HostEntry(this.operation, this.entryId);
  UnityDeviceOperationIdentity operation;
  final String entryId;
  late Future<bool> handshake;
  bool cancelled = false;
}

/// Owns one native handshake. Cancellation is sent immediately with its
/// original ID; a late handshake/show completion can only cancel that ID.
final class UnityHostVisitLifecycle {
  UnityHostVisitLifecycle({required this.bridge, required this.communication,
    required this.handshake, required this.show, required this.cancel}) {
    communication.setHostLifecycleFaultHandler(_onCommunicationFault);
  }

  final UnityDeviceBridge bridge;
  final UnityCommunicationCoordinator communication;
  final UnityHostHandshakeCall handshake;
  final UnityHostEntryCall show;
  final UnityHostEntryCall cancel;
  _HostEntry? _entry;

  bool _sameVisit(UnityDeviceVisit left, UnityDeviceVisit right) =>
      left.sessionGeneration == right.sessionGeneration && left.token == right.token;
  bool _current(_HostEntry entry) => identical(_entry, entry) && !entry.cancelled &&
      bridge.isCurrentOperation(entry.operation);

  /// Registers the startup deadline before starting any platform Future.
  bool begin(UnityDeviceVisit visit) {
    final operation = bridge.currentOperation;
    if (operation == null || !_sameVisit(operation.visit, visit)) return false;
    final previous = _entry;
    if (previous != null && !previous.cancelled && _sameVisit(previous.operation.visit, visit)) return true;
    if (previous != null) _cancel(previous);
    if (!communication.begin(operation)) return false;
    final entryId = communication.entryOperationId;
    if (entryId == null) return false;
    final entry = _HostEntry(operation, entryId);
    _entry = entry;
    entry.handshake = _handshake(entry);
    return true;
  }

  Future<bool> _handshake(_HostEntry entry) async {
    try {
      final result = await handshake(entry.entryId);
      var accepted = false;
      bridge.dispatchAsyncEvent(() {
        if (!_current(entry)) return;
        accepted = communication.bindHandshake(entry.operation, result);
        if (!accepted) communication.startupFailed(entry.operation);
      });
      if (!accepted) {
        unawaited(_cancelNative(entry.entryId));
        return false;
      }
      return true;
    } catch (_) {
      bridge.dispatchAsyncEvent(() {
        if (_current(entry)) communication.startupFailed(entry.operation);
      });
      unawaited(_cancelNative(entry.entryId));
      return false;
    }
  }

  Future<bool> showVisit(UnityDeviceVisit visit) async {
    final entry = _entry;
    if (entry == null || !_sameVisit(entry.operation.visit, visit) || !_current(entry)) return false;
    if (!await entry.handshake || !_current(entry)) return false;
    try {
      await show(entry.entryId);
      var confirmed = false;
      bridge.dispatchAsyncEvent(() {
        if (!_current(entry)) return;
        confirmed = bridge.confirmShown(visit);
        if (confirmed) communication.deviceReadyChanged();
      });
      if (!confirmed) {
        unawaited(_cancelNative(entry.entryId));
        return false;
      }
      return true;
    } catch (_) {
      bridge.dispatchAsyncEvent(() {
        if (_current(entry)) communication.startupFailed(entry.operation);
      });
      unawaited(_cancelNative(entry.entryId));
      return false;
    }
  }

  bool continueEntry(UnityDeviceVisit visit) {
    final entry = _entry;
    final operation = bridge.currentOperation;
    if (entry == null || entry.cancelled || operation == null ||
        !_sameVisit(entry.operation.visit, visit) || !_sameVisit(operation.visit, visit) ||
        !communication.continueEntry(operation)) return false;
    entry.operation = operation;
    return true;
  }

  bool end(UnityDeviceVisit visit) {
    final entry = _entry;
    if (entry == null || !_sameVisit(entry.operation.visit, visit)) return false;
    _cancel(entry);
    return true;
  }

  void _cancel(_HostEntry entry) {
    if (entry.cancelled) return;
    entry.cancelled = true;
    if (identical(_entry, entry)) {
      _entry = null;
      communication.end();
    }
    unawaited(_cancelNative(entry.entryId));
  }

  Future<void> _cancelNative(String entryId) async {
    try { await cancel(entryId); } catch (_) { /* Native cancellation is best effort. */ }
  }

  void _onCommunicationFault(UnityCommunicationFault fault) {
    final entry = _entry;
    if (fault == UnityCommunicationFault.startupUnknown && entry != null && !entry.cancelled) {
      unawaited(_cancelNative(entry.entryId));
    }
  }
}
