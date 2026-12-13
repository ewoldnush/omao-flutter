import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../../../bridges/unity_device/story_unity_device_bridge.dart';
import '../../../../bridges/unity_device/unity_host_visit_lifecycle.dart';
import '../../../../core/platform/native_bridge.dart';
import '../../../../core/session/session_lifecycle.dart';
import 'story_control_lease_coordinator.dart';
import 'story_entry_coordinator.dart';
import 'story_scene_coordinator.dart';

final class StorySceneFault {
  StorySceneFault({required this.sessionGeneration, required this.visitToken,
    required this.attemptId, required this.entryOperationId, required this.target,
    required this.failure, required this.initialEntry, this.lastRelayedTarget});
  final int sessionGeneration;
  final int visitToken;
  final int attemptId;
  final String entryOperationId;
  final StoryEntryTarget target;
  final StoryEntryTarget? lastRelayedTarget;
  final StorySceneFailure failure;
  final bool initialEntry;
  bool hostEnded = false;
  bool admissionReady = false;
  bool presented = false;
}

/// Owns a single fault return independently of a route or a data binding.
final class StorySceneFaultCoordinator extends ChangeNotifier with WidgetsBindingObserver {
  StorySceneFaultCoordinator({required this.scenes, required this.leases,
      required this.entries, required this.host, required this.native,
      required this.sessions, required this.bindings}) {
    scenes.setFailureHandler(_handleFailure);
    host.setTerminationObserver(_hostEnded);
    _stopSceneObserver = scenes.observeRegistrationSlot(_availabilityChanged);
    _stopTerminalObserver = host.observeTerminalSlot(_availabilityChanged);
    _stopAdmissionObserver = NativeBridge.observeAdmissionSlot(() {
      if (!_probeInFlight) _availabilityChanged();
    });
    _sessionSubscription = sessions.changes.listen((snapshot) {
      final fault = _fault;
      if (fault != null && (!snapshot.isActive || snapshot.generation != fault.sessionGeneration)) clear();
    });
    WidgetsBinding.instance.addObserver(this);
  }
  final StorySceneCoordinator scenes;
  final StoryControlLeaseCoordinator leases;
  final StoryEntryCoordinator entries;
  final UnityHostVisitLifecycle host;
  final NativeBridge native;
  final SessionLifecycle sessions;
  final StoryDataBindingRegistry bindings;
  late final void Function() _stopSceneObserver;
  late final void Function() _stopTerminalObserver;
  late final void Function() _stopAdmissionObserver;
  late final StreamSubscription<SessionSnapshot> _sessionSubscription;
  StorySceneFault? _fault;
  bool _disposed = false;
  bool _probeInFlight = false;
  bool _retrying = false;
  int _probeEpoch = 0;
  StorySceneFault? get fault => _fault;
  bool get _foreground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }
  bool get canPresentError => _fault?.hostEnded == true && _foreground;
  bool get errorVisible => canPresentError && _fault!.presented;
  void markPresented(StorySceneFault fault) {
    if (_disposed || !identical(_fault, fault) || !canPresentError || fault.presented) return;
    fault.presented = true;
    notifyListeners();
  }
  bool get canRetry => errorVisible && _fault!.admissionReady &&
      !scenes.registrationBusy && !host.terminalBusy && !_probeInFlight && !_retrying;
  bool beginRetry(StorySceneFault fault) {
    if (!identical(_fault, fault) || !canRetry) return false;
    _retrying = true;
    fault.admissionReady = false;
    notifyListeners();
    return true;
  }
  void cancelRetry() {
    if (!_retrying) return;
    _retrying = false;
    _availabilityChanged();
  }

  void _handleFailure(StorySceneTask task, StorySceneFailure failure) {
    if (_disposed || _fault != null) return;
    final lease = leases.currentLease;
    final attempt = entries.current;
    final entry = task.entryOperationId ?? scenes.entryForVisit(task.visit) ?? host.entryForVisit(
      UnityDeviceVisit(sessionGeneration: task.visit.sessionGeneration, token: task.visit.visitToken));
    if (lease == null || attempt == null || !entries.owns(attempt) || entry == null ||
        lease.token != task.visit.visitToken || lease.sessionGeneration != task.visit.sessionGeneration ||
        attempt.session.generation != task.visit.sessionGeneration) return;
    _fault = StorySceneFault(sessionGeneration: lease.sessionGeneration, visitToken: lease.token,
      attemptId: attempt.id, entryOperationId: entry, target: task.target, failure: failure,
      initialEntry: !task.entryCompleted,
      lastRelayedTarget: scenes.lastRelayedTargetFor(task.visit));
    if (!task.entryCompleted) entries.markFailed(attempt);
    bindings.current?.service.invalidateUserProgressPublishing(reason: 'scene-change-failed');
    notifyListeners();
    unawaited(leases.release(lease.token, reason: 'sceneChangeFailed',
      sessionGeneration: lease.sessionGeneration).then<void>((_) {}, onError: (Object _, StackTrace __) {}));
    final visit = UnityDeviceVisit(sessionGeneration: lease.sessionGeneration, token: lease.token);
    if (host.wasVisitEnded(visit, entry)) _hostEnded(visit, entry);
  }

  void _hostEnded(UnityDeviceVisit visit, String entry) {
    final fault = _fault;
    if (_disposed || fault == null || fault.entryOperationId != entry ||
        fault.sessionGeneration != visit.sessionGeneration || fault.visitToken != visit.token) return;
    fault.hostEnded = true;
    notifyListeners();
    _availabilityChanged();
  }

  void _availabilityChanged() {
    if (_disposed || _fault == null) return;
    _probeEpoch++;
    _fault!.admissionReady = false;
    notifyListeners();
    _probe();
  }
  void refreshEligibility() => _availabilityChanged();

  void _probe() {
    final fault = _fault;
    if (_disposed || fault == null || !fault.hostEnded || scenes.registrationBusy ||
        host.terminalBusy || _probeInFlight || _retrying || !_foreground) return;
    final epoch = _probeEpoch;
    _probeInFlight = true;
    notifyListeners();
    unawaited(native.queryUnityHostAdmission().then<void>((_) {
      if (!_disposed && identical(_fault, fault) && epoch == _probeEpoch &&
          !scenes.registrationBusy && !host.terminalBusy) fault.admissionReady = true;
    }, onError: (Object _, StackTrace __) {}).whenComplete(() {
      _probeInFlight = false;
      if (_disposed) return;
      notifyListeners();
      if (!identical(_fault, fault) || epoch != _probeEpoch) _probe();
    }));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_fault == null || _disposed) return;
    _availabilityChanged();
  }

  void clear() {
    if (_fault == null) return;
    _fault = null;
    _retrying = false;
    _probeEpoch++;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _stopSceneObserver(); _stopTerminalObserver(); _stopAdmissionObserver();
    scenes.setFailureHandler(null); host.setTerminationObserver(null);
    unawaited(_sessionSubscription.cancel());
    super.dispose();
  }
}
