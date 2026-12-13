import 'dart:async';
import 'dart:convert';

import '../../../../core/platform/unity_message.dart';
import '../../../../core/platform/story_data_dispatch.dart';
import 'story_data_bridge_service.dart';
import 'story_entry_coordinator.dart';

typedef StorySceneVisit = ({int sessionGeneration, int visitToken});
typedef StorySceneAdvance = Future<bool> Function(String entryOperationId, int generation);
enum StorySceneFailure { registrationBusy, registrationUnknown, sceneDeadline,
  dataPreparationFailed, dispatchBusy, dispatchRejected, dispatchUnknown, hostStartupFailed }
enum StorySceneTaskPhase { accepted, registering, registered, preparing, prepared, dispatching, completed, failed, cancelled }
enum StoryPlatformSubmission { notStarted, possible, submitted }
enum _BoundWorkState { completed, bindingChanged, ended, failed }
final class _BoundWork<T> {
  const _BoundWork(this.state, [this.value]);
  final _BoundWorkState state;
  final T? value;
}

/// One read-only construction attempt, tied to the original scene and binding.
final class StoryScenePreparation {
  StoryScenePreparation._(this.task, this.bindingIdentity, this.attempt);
  final StorySceneTask task;
  final Object bindingIdentity;
  final int attempt;
}

/// App-owned registration capacity and generation survive coordinator rebuilds.
final class StorySceneRegistrationSlot {
  Object? _inFlight;
  Completer<void>? _dispatchInFlight;
  final Set<void Function()> _dispatchWaiters = {};
  /// Visible for capacity diagnostics; ended tasks detach from a hung slot.
  int get dispatchWaitingCount => _dispatchWaiters.length;
  int _generation = 0;
  StorySceneVisit? _lastRelayedVisit;
  StoryEntryTarget? _lastRelayedTarget;
  final _listeners = <void Function()>{};
  bool get busy => _inFlight != null;
  void Function() observe(void Function() listener) {
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }
  void _notify() {
    for (final listener in List.of(_listeners)) {
      try { listener(); } catch (_) { /* A listener cannot own the slot. */ }
    }
  }
  int nextGeneration() {
    if (_generation >= 0x7fffffffffffffff) throw StateError('Story scene generation exhausted');
    return ++_generation;
  }
  Future<bool>? start(Future<bool> Function() operation) {
    if (busy) return null;
    final owner = Object();
    _inFlight = owner;
    _notify();
    final future = Future<bool>.sync(operation);
    void release() {
      if (identical(_inFlight, owner)) { _inFlight = null; _notify(); }
    }
    unawaited(future.then<void>((_) => release(), onError: (Object _, StackTrace __) => release()));
    return future;
  }

  // One actual platform invocation across coordinator/visit replacement.
  // Waiters retain their own deadline and can withdraw without clearing the
  // original invocation, whose result may still arrive after cancellation.
  Future<Completer<void>?> acquireDispatch(bool Function() valid, Future<void> ended,
      {Future<void>? invalidated}) async {
    var stopped = false;
    Completer<void>? pendingWakeup;
    void stop() {
      stopped = true;
      final pending = pendingWakeup;
      if (pending != null && !pending.isCompleted) pending.complete();
    }
    ended.then((_) => stop());
    invalidated?.then((_) => stop());
    while (!stopped && valid()) {
      final active = _dispatchInFlight;
      if (active == null) {
        final owner = Completer<void>();
        _dispatchInFlight = owner;
        return owner;
      }
      final wakeup = Completer<void>();
      pendingWakeup = wakeup;
      void wake() { if (!wakeup.isCompleted) wakeup.complete(); }
      _dispatchWaiters.add(wake);
      if (stopped || !identical(_dispatchInFlight, active) || !valid()) wake();
      try {
        await wakeup.future;
      } finally {
        _dispatchWaiters.remove(wake);
        if (identical(pendingWakeup, wakeup)) pendingWakeup = null;
      }
    }
    return null;
  }

  void releaseDispatch(Completer<void> owner) {
    if (!identical(_dispatchInFlight, owner)) return;
    _dispatchInFlight = null;
    if (!owner.isCompleted) owner.complete();
    final waiters = List<void Function()>.of(_dispatchWaiters);
    _dispatchWaiters.clear();
    for (final wake in waiters) { wake(); }
  }
}

/// One immutable Story scene request. Its generation belongs to the stable
/// owner, never to a rebuildable data service or Unity's JSON protocol.
final class StorySceneTask {
  StorySceneTask._(this.generation, this.visit, this.target, this.requestKey, this._valid,
      this.sceneDeadlineMs, this.entryCompleted);
  final int generation;
  final StorySceneVisit visit;
  final StoryEntryTarget target;
  final Object requestKey;
  final bool Function() _valid;
  final int? sceneDeadlineMs;
  final bool entryCompleted;
  int? registrationDeadlineMs;
  String? _entryOperationId;
  String? get entryOperationId => _entryOperationId;
  StorySceneFailure? failure;
  Timer? _deadlineTimer;
  Timer? _registrationTimer;
  final Completer<bool> _registration = Completer<bool>();
  final Completer<void> _ended = Completer<void>();
  final Map<String, ({String payload, Future<StoryDataDispatchResult> result})> _submitted = {};
  final Map<String, StoryDataDispatchResult> _results = {};
  final Map<String, StoryDataRelayOutcome> _outcomes = {
    FlutterToUnityMessages.enterScene: StoryDataRelayOutcome.notAttempted,
    FlutterToUnityMessages.userProgress: StoryDataRelayOutcome.notAttempted,
    FlutterToUnityMessages.restoreUnlockProgress: StoryDataRelayOutcome.notAttempted,
  };
  Future<bool>? _bootstrap;
  bool _stopped = false;
  bool _bootstrapComplete = false;
  StorySceneTaskPhase _phase = StorySceneTaskPhase.accepted;
  StoryPlatformSubmission _submission = StoryPlatformSubmission.notStarted;
  Object? _preparationBinding;
  StoryScenePreparation? _preparation;
  int _rebindCount = 0;
  bool _refreshStarted = false;
  StorySceneTaskPhase get phase => _phase;
  StoryPlatformSubmission get platformSubmission => _submission;
  Object? get preparationBinding => _preparationBinding;
  int get rebindCount => _rebindCount;
  Map<String, StoryDataRelayOutcome> get outcomes => Map.unmodifiable(_outcomes);
  Map<String, StoryDataDispatchResult> get dispatchResults => Map.unmodifiable(_results);
  Future<bool> get registration => _registration.future;
  Future<void> get ended => _ended.future;
  void _finish(bool value) { if (!_registration.isCompleted) _registration.complete(value); }
  void _end() { if (!_ended.isCompleted) _ended.complete(); }
}

/// A single bounded catalog progress pair, separate from a scene bootstrap.
final class StoryCatalogTask {
  StoryCatalogTask._(this.visit, this.requestKey, this._valid, this.deadlineMs);
  final StorySceneVisit visit;
  final Object requestKey;
  final bool Function() _valid;
  final int deadlineMs;
  final Completer<void> _ended = Completer<void>();
  Timer? _deadlineTimer;
  StoryDataBinding? _binding;
  int _rebindCount = 0;
  bool _refreshStarted = false;
  StoryPlatformSubmission _submission = StoryPlatformSubmission.notStarted;
  int get rebindCount => _rebindCount;
  StoryPlatformSubmission get platformSubmission => _submission;
  Future<void> get ended => _ended.future;
  void _end() { _deadlineTimer?.cancel(); if (!_ended.isCompleted) _ended.complete(); }
  Future<bool>? _delivery;
  String? _payload;
  final Map<String, StoryDataRelayOutcome> _outcomes = {
    FlutterToUnityMessages.userProgress: StoryDataRelayOutcome.notAttempted,
    FlutterToUnityMessages.restoreUnlockProgress: StoryDataRelayOutcome.notAttempted,
  };
  final Map<String, StoryDataDispatchResult> _results = {};
  Map<String, StoryDataRelayOutcome> get outcomes => Map.unmodifiable(_outcomes);
  Map<String, StoryDataDispatchResult> get dispatchResults => Map.unmodifiable(_results);
}

/// Stable owner of scene ordering and the single native registration slot.
/// Acceptance immediately invalidates the previous Dart task. Native cannot
/// reject an older in-flight relay until it has received the new generation.
final class StorySceneCoordinator {
  StorySceneCoordinator({required this.advance, this.relay, this.catalogRelay, int Function()? nowMs,
      StorySceneRegistrationSlot? registrationSlot,
      this.settleCommunication, this.communicationDeadlineMs,
      this.nextDispatchSequence,
      this.sceneTimeout = const Duration(seconds: 30),
      this.registrationTimeout = const Duration(seconds: 2)})
      : _nowMs = nowMs ?? (() => _defaultClock.elapsedMilliseconds),
        _registrationSlot = registrationSlot ?? StorySceneRegistrationSlot();
  static final Stopwatch _defaultClock = Stopwatch()..start();
  final StorySceneAdvance advance;
  final StoryDataRelay? relay;
  final StoryCatalogDataRelay? catalogRelay;
  final int Function() _nowMs;
  final StorySceneRegistrationSlot _registrationSlot;
  final void Function()? settleCommunication;
  final int? Function()? communicationDeadlineMs;
  final int? Function()? nextDispatchSequence;
  final Duration sceneTimeout;
  final Duration registrationTimeout;
  void Function(StorySceneTask, StorySceneFailure)? _onFailure;
  void setFailureHandler(void Function(StorySceneTask, StorySceneFailure)? handler) => _onFailure = handler;
  int _dispatchSequence = 0;
  StorySceneTask? _current;
  StoryCatalogTask? _catalog;
  static const int maxCheckpointProgressTasks = 32;
  final Set<StoryCatalogTask> _checkpointProgress = {};
  bool get checkpointProgressAvailable {
    final now = _nowMs();
    for (final task in List<StoryCatalogTask>.of(_checkpointProgress)) {
      if (task._ended.isCompleted || now >= task.deadlineMs || !task._valid()) {
        finishCheckpointProgress(task);
      }
    }
    return _checkpointProgress.length < maxCheckpointProgressTasks;
  }
  StorySceneVisit? _hostVisit;
  String? _hostEntry;
  final StreamController<void> _hostChanges = StreamController<void>.broadcast(sync: true);
  bool _disposed = false;

  StorySceneTask? get current => _current;
  String? entryForVisit(StorySceneVisit visit) => _hostVisit == visit ? _hostEntry : null;
  /// Last Bridge relay completion, not evidence that Unity rendered it.
  StoryEntryTarget? lastRelayedTargetFor(StorySceneVisit visit) =>
      _registrationSlot._lastRelayedVisit == visit ? _registrationSlot._lastRelayedTarget : null;
  bool get registrationBusy => _registrationSlot.busy;
  void Function() observeRegistrationSlot(void Function() listener) => _registrationSlot.observe(listener);

  /// Only an unsubmitted task can replace its read-only binding, at most once.
  StoryScenePreparation? beginPreparation(StorySceneTask task, {required Object bindingIdentity}) {
    if (!isCurrent(task) || task._phase == StorySceneTaskPhase.accepted ||
        task._phase == StorySceneTaskPhase.registering ||
        task._submission != StoryPlatformSubmission.notStarted || task._stopped) return null;
    final previous = task._preparation;
    if (previous != null) {
      if (identical(previous.bindingIdentity, bindingIdentity)) return previous;
      if (task._rebindCount >= 1) return null;
      task._rebindCount++;
    }
    task._preparationBinding = bindingIdentity;
    task._phase = StorySceneTaskPhase.preparing;
    return task._preparation = StoryScenePreparation._(task, bindingIdentity, task._rebindCount + 1);
  }

  bool isPreparationCurrent(StoryScenePreparation preparation) =>
      isCurrent(preparation.task) && identical(preparation.task._preparation, preparation);

  bool markPrepared(StoryScenePreparation preparation) {
    if (!isPreparationCurrent(preparation) ||
        preparation.task._submission != StoryPlatformSubmission.notStarted) return false;
    preparation.task._phase = StorySceneTaskPhase.prepared;
    return true;
  }
  int? _allocateDispatchSequence() {
    final sequence = nextDispatchSequence != null ? nextDispatchSequence!()
        : _dispatchSequence >= 0x7fffffffffffffff ? null : ++_dispatchSequence;
    return sequence != null && sequence > 0 && sequence <= 0x7fffffffffffffff ? sequence : null;
  }

  StoryCatalogTask acceptCatalog({required StorySceneVisit visit, required Object requestKey,
      required bool Function() isValid, int? deadlineMs, bool checkpointProgress = false,
      StoryDataBinding? initialBinding}) {
    if (_disposed || visit.sessionGeneration <= 0 || visit.visitToken <= 0) {
      throw StateError('Invalid Story catalog owner');
    }
    final existing = checkpointProgress ? null : _catalog;
    if (checkpointProgress && !checkpointProgressAvailable) {
      throw StateError('Story checkpoint progress capacity exhausted');
    }
    if (existing != null && existing.visit == visit && existing.requestKey == requestKey) return existing;
    existing?._end();
    final task = StoryCatalogTask._(visit, requestKey, isValid, deadlineMs ?? _nowMs() + sceneTimeout.inMilliseconds);
    if (initialBinding != null && initialBinding.session.generation == visit.sessionGeneration) {
      task._binding = initialBinding;
    }
    if (checkpointProgress) {
      _checkpointProgress.add(task);
      task.ended.then((_) => _checkpointProgress.remove(task));
    } else { _catalog = task; }
    void arm() {
      if (!_ownsCatalog(task) || task._ended.isCompleted) return;
      final remaining = task.deadlineMs - _nowMs();
      if (remaining <= 0) { task._end(); return; }
      task._deadlineTimer = Timer(Duration(milliseconds: remaining), arm);
    }
    arm();
    return task;
  }

  bool _ownsCatalog(StoryCatalogTask task) => identical(_catalog, task) || _checkpointProgress.contains(task);
  void finishCheckpointProgress(StoryCatalogTask task) {
    if (_checkpointProgress.remove(task)) task._end();
  }
  bool isCatalogOwned(StoryCatalogTask task) => !_disposed && _ownsCatalog(task) &&
      task._valid() && !task._ended.isCompleted && _nowMs() < task.deadlineMs;
  bool _catalogCurrent(StoryCatalogTask task) => isCatalogOwned(task) &&
      _hostVisit == task.visit && _hostEntry != null;

  Future<bool> waitForCatalogHost(StoryCatalogTask task) async {
    bool owned() => isCatalogOwned(task);
    if (!owned()) return false;
    if (_catalogCurrent(task)) return true;
    final result = Completer<bool>();
    void check() {
      if (result.isCompleted) return;
      if (!owned()) result.complete(false);
      else if (_catalogCurrent(task)) result.complete(true);
    }
    final subscription = _hostChanges.stream.listen((_) => check());
    task.ended.then((_) { if (!result.isCompleted) result.complete(false); });
    check();
    try { return await result.future; } finally { await subscription.cancel(); }
  }

  /// Reusing a task never resends an entered or partially sent progress pair.
  Future<bool> dispatchCatalog(StoryCatalogTask task, List<UnityMessage> messages) {
    if (messages.length != 2 || messages[0].type != FlutterToUnityMessages.userProgress ||
        messages[1].type != FlutterToUnityMessages.restoreUnlockProgress) return Future.value(false);
    final payload = jsonEncode(messages.map((m) => m.toJson()).toList());
    if (task._delivery != null) return task._payload == payload ? task._delivery! : Future.value(false);
    task._payload = payload;
    final copies = (jsonDecode(payload) as List).map((value) =>
      UnityMessage.fromJson(Map<String, dynamic>.from(value as Map))).toList(growable: false);
    return task._delivery = _dispatchCatalog(task, copies);
  }

  Future<bool> _dispatchCatalog(StoryCatalogTask task, List<UnityMessage> messages) async {
    for (final message in messages) {
      if (!_catalogCurrent(task) || catalogRelay == null) return false;
      final slot = await _registrationSlot.acquireDispatch(() => _catalogCurrent(task), task.ended);
      if (slot == null) return false;
      try {
      if (!_catalogCurrent(task)) return false;
      final entry = _hostEntry!;
      final sequence = _allocateDispatchSequence();
      if (sequence == null) return false;
      final operationId = '$entry:$sequence';
      task._outcomes[message.type] = StoryDataRelayOutcome.unknown;
      StoryDataDispatchResult result;
      try {
        result = await catalogRelay!(entry, sequence, message);
      } catch (_) {
        result = StoryDataDispatchResult(entryOperationId: entry, nativeIncarnation: null,
          hostVisitToken: null, sceneGeneration: 0, dispatchSequence: sequence,
          dispatchOperationId: operationId, messageType: message.type,
          outcome: StoryDataRelayOutcome.unknown, scope: StoryDataScope.catalog);
      }
      if (result.entryOperationId != entry || result.sceneGeneration != 0 ||
          result.dispatchSequence != sequence || result.dispatchOperationId != operationId ||
          result.messageType != message.type || result.scope != StoryDataScope.catalog) {
        task._outcomes[message.type] = StoryDataRelayOutcome.unknown;
        return false;
      }
      task._results[message.type] = result;
      task._outcomes[message.type] = result.outcome;
      if (!_catalogCurrent(task) || result.outcome != StoryDataRelayOutcome.relayed) return false;
      } finally {
        _registrationSlot.releaseDispatch(slot);
      }
    }
    return _catalogCurrent(task);
  }

  bool _catalogBindingCurrent(StoryCatalogTask task, StoryDataBindingRegistry registry, StoryDataBinding binding) =>
      _catalogCurrent(task) && binding.isCurrent && identical(registry.current, binding) &&
      binding.session.generation == task.visit.sessionGeneration && binding.dataService != null;

  Future<StoryDataBinding?> _waitForCatalogBinding(StoryCatalogTask task, StoryDataBindingRegistry registry) async {
    if (!_catalogCurrent(task)) return null;
    StoryDataBinding? matching() {
      final binding = registry.current;
      return binding != null && _catalogBindingCurrent(task, registry, binding) ? binding : null;
    }
    final current = matching();
    if (current != null) return current;
    if (registry.failure != null) return null;
    final result = Completer<StoryDataBinding?>();
    void check() {
      if (result.isCompleted) return;
      if (!_catalogCurrent(task) || registry.failure != null) { result.complete(null); return; }
      final binding = matching();
      if (binding != null) result.complete(binding);
    }
    final subscription = registry.changes.listen((_) => check());
    task._ended.future.then((_) { if (!result.isCompleted) result.complete(null); });
    check();
    try { return await result.future; } finally { await subscription.cancel(); }
  }

  Future<_BoundWork<T>> _observeCatalogWork<T>(StoryCatalogTask task, StoryDataBindingRegistry registry,
      StoryDataBinding binding, Future<T> Function() work) async {
    final result = Completer<_BoundWork<T>>();
    void complete(_BoundWork<T> value) { if (!result.isCompleted) result.complete(value); }
    void check() {
      if (!_catalogCurrent(task)) complete(_BoundWork<T>(_BoundWorkState.ended));
      else if (!_catalogBindingCurrent(task, registry, binding)) complete(_BoundWork<T>(_BoundWorkState.bindingChanged));
    }
    final subscription = registry.changes.listen((_) => check());
    task._ended.future.then((_) => complete(_BoundWork<T>(_BoundWorkState.ended)));
    check();
    if (!result.isCompleted) {
      Future<T>.sync(work).then((value) => complete(_BoundWork(_BoundWorkState.completed, value)),
        onError: (Object _, StackTrace __) => complete(_BoundWork<T>(_BoundWorkState.failed)));
    }
    try { return await result.future; } finally { await subscription.cancel(); }
  }

  /// Independent catalog restore from one binding-scoped snapshot.
  Future<bool> prepareAndRelayCatalogWithBinding(StoryCatalogTask task, StoryDataBindingRegistry registry,
      {required String storyId, required String characterId, int? unityStoryId,
      Future<bool> Function()? waitUntilRelayReady, bool Function()? canRelay,
      bool refreshFromServer = true}) {
    final target = jsonEncode([storyId, characterId, unityStoryId]);
    if (task._delivery != null) return task._payload == target ? task._delivery! : Future.value(false);
    task._payload = target;
    return task._delivery = Future.any([
      _prepareAndRelayCatalog(task, registry, storyId, characterId, unityStoryId, waitUntilRelayReady, canRelay, refreshFromServer),
      task._ended.future.then((_) => false),
    ]);
  }

  Future<bool> _prepareAndRelayCatalog(StoryCatalogTask task, StoryDataBindingRegistry registry,
      String storyId, String characterId, int? unityStoryId,
      Future<bool> Function()? waitUntilRelayReady, bool Function()? canRelay, bool refreshFromServer) async {
    while (_catalogCurrent(task)) {
      final binding = await _waitForCatalogBinding(task, registry);
      if (binding == null || !_catalogCurrent(task)) return false;
      if (!identical(task._binding, binding)) {
        if (task._submission != StoryPlatformSubmission.notStarted) return false;
        if (task._binding != null) {
          if (task._rebindCount >= 1) return false;
          task._rebindCount++;
        }
        task._binding = binding;
      }
      bool current() => _catalogBindingCurrent(task, registry, binding) && identical(task._binding, binding);
      final service = binding.dataService!;
      if (refreshFromServer && !task._refreshStarted) {
        final refresh = await _observeCatalogWork(task, registry, binding, () {
          task._refreshStarted = true;
          return service.refreshSceneProgressOnce(storyId, isCurrent: current);
        });
        if (refresh.state == _BoundWorkState.bindingChanged) continue;
        if (refresh.state != _BoundWorkState.completed) return false;
      }
      if (!current()) continue;
      final prepared = await _observeCatalogWork(task, registry, binding, () => service.prepareProgressPair(
        storyId: storyId, characterId: characterId, unityStoryId: unityStoryId, isCurrent: current));
      if (prepared.state == _BoundWorkState.bindingChanged) continue;
      if (prepared.state != _BoundWorkState.completed || prepared.value == null) return false;
      var rebind = false;
      for (final message in prepared.value!) {
        while (true) {
        if (!current()) { rebind = true; break; }
        if (canRelay != null && !canRelay() && task.platformSubmission != StoryPlatformSubmission.notStarted) return false;
        if (waitUntilRelayReady != null) {
          final ready = await _observeCatalogWork(task, registry, binding, waitUntilRelayReady);
          if (ready.state == _BoundWorkState.bindingChanged) { rebind = true; break; }
          if (ready.state != _BoundWorkState.completed || ready.value != true) return false;
        }
        final result = await _observeCatalogWork(task, registry, binding,
          () => _withBindingInvalidation(registry, binding, (invalidated) =>
            _relayBoundCatalogOnce(task, message, () => current() && (canRelay?.call() ?? true), invalidated)));
        if (result.state == _BoundWorkState.bindingChanged) { rebind = true; break; }
        if (result.state != _BoundWorkState.completed || result.value != true) {
          if (result.state == _BoundWorkState.completed && current() &&
              task.platformSubmission == StoryPlatformSubmission.notStarted &&
              waitUntilRelayReady != null && canRelay != null && !canRelay()) continue;
          return false;
        }
        break;
        }
        if (rebind) break;
      }
      if (rebind) {
        if (task._submission != StoryPlatformSubmission.notStarted) return false;
        continue;
      }
      if (!current()) return false;
      task._deadlineTimer?.cancel();
      return true;
    }
    return false;
  }

  Future<T> _withBindingInvalidation<T>(StoryDataBindingRegistry registry, StoryDataBinding binding,
      Future<T> Function(Future<void> invalidated) work) async {
    final invalidated = Completer<void>();
    void check() {
      if ((!binding.isCurrent || !identical(registry.current, binding)) && !invalidated.isCompleted) {
        invalidated.complete();
      }
    }
    final subscription = registry.changes.listen((_) => check());
    check();
    try { return await work(invalidated.future); } finally { await subscription.cancel(); }
  }

  Future<bool> _relayBoundCatalogOnce(StoryCatalogTask task, UnityMessage message,
      bool Function() current, Future<void> invalidated) async {
    if (!current() || catalogRelay == null) return false;
    final slot = await _registrationSlot.acquireDispatch(current, task.ended, invalidated: invalidated);
    if (slot == null) return false;
    try {
    if (!current()) return false;
    final entry = _hostEntry!;
    final sequence = _allocateDispatchSequence();
    if (sequence == null) return false;
    final operationId = '$entry:$sequence';
    final prior = task._submission;
    if (prior == StoryPlatformSubmission.notStarted) task._submission = StoryPlatformSubmission.possible;
    task._outcomes[message.type] = StoryDataRelayOutcome.unknown;
    StoryDataDispatchResult result;
    try {
      result = await catalogRelay!(entry, sequence, message);
    } catch (_) {
      result = StoryDataDispatchResult(entryOperationId: entry, nativeIncarnation: null, hostVisitToken: null,
        sceneGeneration: 0, dispatchSequence: sequence, dispatchOperationId: operationId,
        messageType: message.type, outcome: StoryDataRelayOutcome.unknown, scope: StoryDataScope.catalog);
    }
    if (result.entryOperationId != entry || result.sceneGeneration != 0 || result.dispatchSequence != sequence ||
        result.dispatchOperationId != operationId || result.messageType != message.type ||
        result.scope != StoryDataScope.catalog) return false;
    task._results[message.type] = result;
    task._outcomes[message.type] = result.outcome;
    if (result.platformSubmitted) task._submission = StoryPlatformSubmission.submitted;
    else if (prior == StoryPlatformSubmission.notStarted) task._submission = prior;
    return current() && result.outcome == StoryDataRelayOutcome.relayed;
    } finally {
      _registrationSlot.releaseDispatch(slot);
    }
  }
  bool isCurrent(StorySceneTask task) {
    if (_disposed || !identical(_current, task) || !task._valid() || task.failure != null) return false;
    final registrationDeadline = task.registrationDeadlineMs;
    if (!task._registration.isCompleted && registrationDeadline != null &&
        _nowMs() >= registrationDeadline) {
      _fail(task, StorySceneFailure.registrationUnknown);
      return false;
    }
    final deadline = task.sceneDeadlineMs;
    if (!task._bootstrapComplete && deadline != null && _nowMs() >= deadline) {
      _fail(task, StorySceneFailure.sceneDeadline);
      return false;
    }
    return true;
  }

  StorySceneTask accept({required StorySceneVisit visit, required StoryEntryTarget target,
      required Object requestKey, required bool Function() isValid,
      bool entryCompleted = false, int? entryDeadlineMs}) {
    if (_disposed || visit.sessionGeneration <= 0 || visit.visitToken <= 0) {
      throw StateError('Invalid Story scene owner');
    }
    if (!entryCompleted && entryDeadlineMs == null) {
      throw ArgumentError('A pending entry must retain its original deadline');
    }
    final previous = _current;
    if (previous != null && previous.requestKey == requestKey && previous.visit == visit) {
      final old = previous.target;
      if (old.characterId != target.characterId || old.sceneId != target.sceneId ||
          old.storyId != target.storyId || old.unityStoryId != target.unityStoryId ||
          old.permission != target.permission) {
        throw StateError('Conflicting Story scene request identity');
      }
      return previous;
    }
    settleCommunication?.call();
    if (!isValid()) throw StateError('Story scene is no longer valid');
    final generation = _registrationSlot.nextGeneration();
    _catalog?._end();
    _catalog = null;
    previous?._finish(false);
    previous?._end();
    if (previous != null && previous._phase != StorySceneTaskPhase.completed && previous.failure == null) {
      previous._phase = StorySceneTaskPhase.cancelled;
    }
    previous?._deadlineTimer?.cancel();
    previous?._registrationTimer?.cancel();
    final deadline = entryCompleted ? _nowMs() + sceneTimeout.inMilliseconds : entryDeadlineMs;
    final task = StorySceneTask._(generation, visit, target, requestKey, isValid, deadline, entryCompleted);
    _current = task;
    if (!isCurrent(task)) {
      if (task.failure == null) task._phase = StorySceneTaskPhase.cancelled;
      task._finish(false); task._end(); return task;
    }
    if (deadline != null) _scheduleSceneDeadline(task);
    if (_registrationSlot.busy) {
      _fail(task, StorySceneFailure.registrationBusy);
    } else if (_hostVisit == visit && _hostEntry != null) {
      _start(task, _hostEntry!);
    }
    return task;
  }

  /// A token-less scene remains pending; only the newest scene is registered.
  void bindHost(StorySceneVisit visit, String entryOperationId) {
    if (_disposed || entryOperationId.isEmpty) return;
    final active = _current;
    if (active != null && (active.visit != visit ||
        (active._entryOperationId != null && active._entryOperationId != entryOperationId))) {
      active._deadlineTimer?.cancel();
      active._registrationTimer?.cancel();
      if (active._phase != StorySceneTaskPhase.completed && active.failure == null) {
        active._phase = StorySceneTaskPhase.cancelled;
      }
      active._finish(false); active._end();
      _current = null;
      _catalog?._end(); _catalog = null;
    }
    if (_hostVisit != null && (_hostVisit != visit || _hostEntry != entryOperationId)) { _catalog?._end(); _catalog = null; }
    for (final task in List<StoryCatalogTask>.of(_checkpointProgress)) {
      if (task.visit != visit || (_hostVisit != null && _hostEntry != entryOperationId)) {
        finishCheckpointProgress(task);
      }
    }
    _hostVisit = visit;
    _hostEntry = entryOperationId;
    _hostChanges.add(null);
    final task = _current;
    if (task != null && task.visit == visit && !_registrationDone(task) && !_registrationSlot.busy) {
      _start(task, entryOperationId);
    }
  }

  bool _registrationDone(StorySceneTask task) => task._registration.isCompleted;

  void _scheduleSceneDeadline(StorySceneTask task) {
    final deadline = task.sceneDeadlineMs;
    if (deadline == null || task.failure != null) return;
    final remaining = deadline - _nowMs();
    if (remaining <= 0) {
      final registrationDeadline = task.registrationDeadlineMs;
      _fail(task, !task._registration.isCompleted && registrationDeadline != null &&
          _nowMs() >= registrationDeadline
          ? StorySceneFailure.registrationUnknown : StorySceneFailure.sceneDeadline);
      return;
    }
    task._deadlineTimer = Timer(Duration(milliseconds: remaining), () {
      if (identical(_current, task)) _scheduleSceneDeadline(task);
    });
  }

  void _fail(StorySceneTask task, StorySceneFailure failure) {
    if (task.failure != null || !identical(_current, task)) return;
    task.failure = failure;
    task._phase = StorySceneTaskPhase.failed;
    task._stopped = true;
    task._deadlineTimer?.cancel();
    task._registrationTimer?.cancel();
    task._finish(false);
    task._end();
    _onFailure?.call(task, failure);
  }

  void failTask(StorySceneTask task, StorySceneFailure failure) {
    if (!_disposed && identical(_current, task)) _fail(task, failure);
  }

  void _scheduleRegistrationDeadline(StorySceneTask task) {
    final deadline = task.registrationDeadlineMs;
    if (deadline == null || task._registration.isCompleted || task.failure != null) return;
    final remaining = deadline - _nowMs();
    if (remaining <= 0) { _fail(task, StorySceneFailure.registrationUnknown); return; }
    task._registrationTimer = Timer(Duration(milliseconds: remaining), () {
      if (identical(_current, task)) _scheduleRegistrationDeadline(task);
    });
  }

  void _start(StorySceneTask task, String entry) {
    if (!isCurrent(task)) { task._finish(false); return; }
    task._entryOperationId = entry;
    final limits = <int>[
      if (task.sceneDeadlineMs != null) task.sceneDeadlineMs!,
      if (task.entryCompleted) _nowMs() + registrationTimeout.inMilliseconds,
      if (communicationDeadlineMs?.call() case final int deadline) deadline,
    ];
    task.registrationDeadlineMs = limits.isEmpty ? null : limits.reduce((a, b) => a < b ? a : b);
    if (task.registrationDeadlineMs != null && _nowMs() >= task.registrationDeadlineMs!) {
      _fail(task, StorySceneFailure.registrationUnknown);
      return;
    }
    task._phase = StorySceneTaskPhase.registering;
    final pending = _registrationSlot.start(() => advance(entry, task.generation));
    if (pending == null) { _fail(task, StorySceneFailure.registrationBusy); return; }
    _scheduleRegistrationDeadline(task);
    unawaited(pending.then<void>((accepted) {
      task._registrationTimer?.cancel();
      if (task.registrationDeadlineMs != null && _nowMs() >= task.registrationDeadlineMs!) {
        _fail(task, StorySceneFailure.registrationUnknown);
      }
      if (!accepted && identical(_current, task)) _fail(task, StorySceneFailure.registrationUnknown);
      final current = accepted && isCurrent(task) && _hostVisit == task.visit && _hostEntry == entry;
      if (current) task._phase = StorySceneTaskPhase.registered;
      task._finish(current);
    }, onError: (Object _, StackTrace __) {
      task._registrationTimer?.cancel();
      _fail(task, StorySceneFailure.registrationUnknown);
      task._finish(false);
    }));
  }

  /// Each member of a scene bootstrap may be submitted at most once. Native
  /// rechecks the same host and generation immediately before each relay.
  Future<bool> relayOnce(StorySceneTask task, UnityMessage message,
      {bool Function()? canSubmit, Future<void>? invalidated}) async {
    if (!isCurrent(task) || relay == null || task._stopped ||
        !task._outcomes.containsKey(message.type) || !await task.registration || !isCurrent(task)) return false;
    bool valid() => isCurrent(task) && !task._stopped && (canSubmit?.call() ?? true);
    final slot = await _registrationSlot.acquireDispatch(valid, task.ended, invalidated: invalidated);
    if (slot == null) return false;
    try {
    if (!valid()) return false;
    if (canSubmit != null && !canSubmit()) return false;
    final entry = _hostEntry;
    if (_hostVisit != task.visit || entry == null || task.entryOperationId != entry) return false;
    final payload = jsonEncode(message.toJson());
    final existing = task._submitted[message.type];
    if (existing != null) {
      if (existing.payload != payload) return false;
      return (await existing.result).outcome == StoryDataRelayOutcome.relayed;
    }
    if (message.type == FlutterToUnityMessages.userProgress &&
        task._outcomes[FlutterToUnityMessages.enterScene] != StoryDataRelayOutcome.relayed) return false;
    if (message.type == FlutterToUnityMessages.restoreUnlockProgress &&
        task._outcomes[FlutterToUnityMessages.userProgress] != StoryDataRelayOutcome.relayed) return false;
    final sequence = _allocateDispatchSequence();
    if (sequence == null) {
      task._stopped = true; return false;
    }
    final operationId = '$entry:$sequence';
    StoryDataDispatchResult unknown() => StoryDataDispatchResult(
      entryOperationId: entry, nativeIncarnation: null, hostVisitToken: null,
      sceneGeneration: task.generation, dispatchSequence: sequence,
      dispatchOperationId: operationId, messageType: message.type,
      outcome: StoryDataRelayOutcome.unknown,
    );
    task._outcomes[message.type] = StoryDataRelayOutcome.unknown;
    final priorSubmission = task._submission;
    if (priorSubmission == StoryPlatformSubmission.notStarted) {
      task._submission = StoryPlatformSubmission.possible;
    }
    task._phase = StorySceneTaskPhase.dispatching;
    final result = Future<StoryDataDispatchResult>.sync(
      () => relay!(entry, task.generation, sequence, message),
    ).catchError((Object _) => unknown()).then((value) {
      final checked = value.entryOperationId == entry && value.sceneGeneration == task.generation &&
          value.dispatchSequence == sequence && value.dispatchOperationId == operationId &&
          value.messageType == message.type && value.scope == StoryDataScope.scene ? value : unknown();
      task._results[message.type] = checked;
      task._outcomes[message.type] = checked.outcome;
      if (checked.platformSubmitted) {
        task._submission = StoryPlatformSubmission.submitted;
      } else if (priorSubmission == StoryPlatformSubmission.notStarted) {
        task._submission = StoryPlatformSubmission.notStarted;
      }
      if (checked.outcome != StoryDataRelayOutcome.relayed) {
        task._stopped = true;
        if (isCurrent(task)) {
          final failure = checked.outcome == StoryDataRelayOutcome.busy
              ? StorySceneFailure.dispatchBusy
              : checked.outcome == StoryDataRelayOutcome.rejected || checked.outcome == StoryDataRelayOutcome.notAttempted
                  ? StorySceneFailure.dispatchRejected : StorySceneFailure.dispatchUnknown;
          _fail(task, failure);
        }
      }
      return checked;
    });
    task._submitted[message.type] = (payload: payload, result: result);
    return (await result).outcome == StoryDataRelayOutcome.relayed;
    } finally {
      _registrationSlot.releaseDispatch(slot);
    }
  }

  /// Uses the current data binding only to build immutable payloads; all
  /// ordering, registration and one-shot relay ownership stays here.
  Future<bool> prepareAndRelay(StorySceneTask task, StoryDataBridgeService data) {
    return task._bootstrap ??= Future.any([
      _prepareAndRelay(task, data),
      task._ended.future.then((_) => false),
    ]);
  }

  bool _bindingCurrent(StorySceneTask task, StoryDataBindingRegistry registry, StoryDataBinding binding) =>
      isCurrent(task) && binding.isCurrent && identical(registry.current, binding) &&
      binding.session.generation == task.visit.sessionGeneration && binding.dataService != null;

  Future<StoryDataBinding?> _waitForDataBinding(StorySceneTask task, StoryDataBindingRegistry registry) async {
    if (!isCurrent(task)) return null;
    StoryDataBinding? matching() {
      final binding = registry.current;
      return binding != null && _bindingCurrent(task, registry, binding) ? binding : null;
    }
    final ready = matching();
    if (ready != null) return ready;
    if (registry.failure != null) { _fail(task, StorySceneFailure.dataPreparationFailed); return null; }
    final result = Completer<StoryDataBinding?>();
    void check() {
      if (result.isCompleted) return;
      if (!isCurrent(task)) { result.complete(null); return; }
      if (registry.failure != null) {
        _fail(task, StorySceneFailure.dataPreparationFailed);
        result.complete(null); return;
      }
      final binding = matching();
      if (binding != null) result.complete(binding);
    }
    final subscription = registry.changes.listen((_) => check());
    task._ended.future.then((_) { if (!result.isCompleted) result.complete(null); });
    check();
    try { return await result.future; } finally { await subscription.cancel(); }
  }

  Future<_BoundWork<T>> _observeBoundWork<T>(StorySceneTask task, StoryDataBindingRegistry registry,
      StoryDataBinding binding, Future<T> Function() work) async {
    final result = Completer<_BoundWork<T>>();
    void complete(_BoundWork<T> value) { if (!result.isCompleted) result.complete(value); }
    void check() {
      if (!isCurrent(task)) complete(_BoundWork<T>(_BoundWorkState.ended));
      else if (!_bindingCurrent(task, registry, binding)) complete(_BoundWork<T>(_BoundWorkState.bindingChanged));
    }
    final subscription = registry.changes.listen((_) => check());
    task._ended.future.then((_) => complete(_BoundWork<T>(_BoundWorkState.ended)));
    check();
    if (!result.isCompleted) {
      Future<T>.sync(work).then((value) => complete(_BoundWork(_BoundWorkState.completed, value)),
        onError: (Object _, StackTrace __) => complete(_BoundWork<T>(_BoundWorkState.failed)));
    }
    try { return await result.future; } finally { await subscription.cancel(); }
  }

  /// Reconstructs only an unsubmitted snapshot, at most once on a new binding.
  /// The original network refresh is launched once and is never replayed.
  Future<bool> prepareAndRelayWithBinding(StorySceneTask task, StoryDataBindingRegistry registry,
      {Future<bool> Function()? waitUntilRelayReady, bool Function()? canRelay}) {
    return task._bootstrap ??= Future.any([
      _prepareAndRelayWithBinding(task, registry, waitUntilRelayReady, canRelay),
      task._ended.future.then((_) => false),
    ]);
  }

  Future<bool> _prepareAndRelayWithBinding(StorySceneTask task, StoryDataBindingRegistry registry,
      Future<bool> Function()? waitUntilRelayReady, bool Function()? canRelay) async {
    if (!isCurrent(task) || !await task.registration || !isCurrent(task)) return false;
    while (isCurrent(task)) {
      final binding = await _waitForDataBinding(task, registry);
      if (binding == null || !isCurrent(task)) return false;
      final preparation = beginPreparation(task, bindingIdentity: binding);
      if (preparation == null) { _fail(task, StorySceneFailure.dataPreparationFailed); return false; }
      bool current() => _bindingCurrent(task, registry, binding) && isPreparationCurrent(preparation);
      final service = binding.dataService!;
      if (!task._refreshStarted) {
        final refreshed = await _observeBoundWork(task, registry, binding, () {
          task._refreshStarted = true;
          return service.refreshSceneProgressOnce(task.target.storyId, isCurrent: current);
        });
        if (refreshed.state == _BoundWorkState.ended) return false;
        if (refreshed.state == _BoundWorkState.bindingChanged) continue;
        if (refreshed.state == _BoundWorkState.failed) {
          _fail(task, StorySceneFailure.dataPreparationFailed); return false;
        }
      }
      if (!current()) continue;
      final target = task.target;
      final prepared = await _observeBoundWork(task, registry, binding, () => service.prepareScene(
        characterId: target.characterId, sceneId: target.sceneId, storyId: target.storyId,
        unityStoryId: target.unityStoryId, permissions: [if (target.permission != null) target.permission!],
        refreshFromServer: false, isCurrent: current));
      if (prepared.state == _BoundWorkState.ended) return false;
      if (prepared.state == _BoundWorkState.bindingChanged) continue;
      if (prepared.state == _BoundWorkState.failed) {
        _fail(task, StorySceneFailure.dataPreparationFailed); return false;
      }
      final messages = prepared.value;
      if (messages == null || !current() || !markPrepared(preparation)) {
        if (!current()) continue;
        _fail(task, StorySceneFailure.dataPreparationFailed); return false;
      }
      var rebind = false;
      for (final message in messages) {
        while (true) {
        if (!current()) { rebind = true; break; }
        if (canRelay != null && !canRelay() && task.platformSubmission != StoryPlatformSubmission.notStarted) {
          _fail(task, StorySceneFailure.dispatchUnknown); return false;
        }
        if (waitUntilRelayReady != null) {
          final readiness = await _observeBoundWork(task, registry, binding, waitUntilRelayReady);
          if (readiness.state == _BoundWorkState.bindingChanged) { rebind = true; break; }
          if (readiness.state != _BoundWorkState.completed || readiness.value != true) {
            if (isCurrent(task)) _fail(task, StorySceneFailure.dispatchUnknown);
            return false;
          }
        }
        final delivery = await _observeBoundWork(task, registry, binding,
          () => _withBindingInvalidation(registry, binding, (invalidated) => relayOnce(task, message,
            canSubmit: () => current() && (canRelay?.call() ?? true), invalidated: invalidated)));
        if (delivery.state == _BoundWorkState.ended) return false;
        if (delivery.state == _BoundWorkState.bindingChanged) { rebind = true; break; }
        if (delivery.state != _BoundWorkState.completed || delivery.value != true) {
          if (delivery.state == _BoundWorkState.completed && isCurrent(task) && current() &&
              task.platformSubmission == StoryPlatformSubmission.notStarted &&
              waitUntilRelayReady != null && canRelay != null && !canRelay()) {
            continue;
          }
          if (isCurrent(task)) _fail(task, StorySceneFailure.dispatchUnknown);
          return false;
        }
        break;
        }
        if (rebind) break;
      }
      if (rebind) {
        if (task.platformSubmission != StoryPlatformSubmission.notStarted) {
          if (isCurrent(task)) _fail(task, StorySceneFailure.dispatchUnknown);
          return false;
        }
        continue;
      }
      if (!current()) {
        if (isCurrent(task) && task.platformSubmission != StoryPlatformSubmission.notStarted) {
          _fail(task, StorySceneFailure.dispatchUnknown);
        }
        return false;
      }
      task._bootstrapComplete = true;
      task._phase = StorySceneTaskPhase.completed;
      _registrationSlot._lastRelayedVisit = task.visit;
      _registrationSlot._lastRelayedTarget = task.target;
      task._deadlineTimer?.cancel();
      return true;
    }
    return false;
  }

  Future<bool> _prepareAndRelay(StorySceneTask task, StoryDataBridgeService data) async {
    if (!isCurrent(task) || !await task.registration || !isCurrent(task)) return false;
    final preparation = beginPreparation(task, bindingIdentity: data);
    if (preparation == null) return false;
    final target = task.target;
    List<UnityMessage>? messages;
    try {
      messages = await data.prepareScene(
        characterId: target.characterId, sceneId: target.sceneId, storyId: target.storyId,
        unityStoryId: target.unityStoryId,
        permissions: [if (target.permission != null) target.permission!],
        refreshFromServer: false,
        isCurrent: () => isPreparationCurrent(preparation),
      );
    } catch (_) {
      if (isPreparationCurrent(preparation)) _fail(task, StorySceneFailure.dataPreparationFailed);
      return false;
    }
    if (messages == null || !markPrepared(preparation)) return false;
    for (final message in messages) {
      if (!isCurrent(task) || !await relayOnce(task, message)) return false;
    }
    if (!isCurrent(task)) return false;
    task._bootstrapComplete = true;
    task._phase = StorySceneTaskPhase.completed;
    _registrationSlot._lastRelayedVisit = task.visit;
    _registrationSlot._lastRelayedTarget = task.target;
    task._deadlineTimer?.cancel();
    return true;
  }

  void endVisit(StorySceneVisit visit) {
    if (_registrationSlot._lastRelayedVisit == visit) {
      _registrationSlot._lastRelayedVisit = null;
      _registrationSlot._lastRelayedTarget = null;
    }
    if (_catalog?.visit == visit) { _catalog?._end(); _catalog = null; }
    for (final task in List<StoryCatalogTask>.of(_checkpointProgress)) {
      if (task.visit == visit) finishCheckpointProgress(task);
    }
    final task = _current;
    if (task != null && task.visit == visit) {
      task._deadlineTimer?.cancel(); task._registrationTimer?.cancel();
      if (task._phase != StorySceneTaskPhase.completed && task.failure == null) {
        task._phase = StorySceneTaskPhase.cancelled;
      }
      task._finish(false); task._end(); _current = null;
    }
    if (_hostVisit == visit) { _hostVisit = null; _hostEntry = null; }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _current?._deadlineTimer?.cancel();
    _current?._registrationTimer?.cancel();
    if (_current != null && _current!._phase != StorySceneTaskPhase.completed && _current!.failure == null) {
      _current!._phase = StorySceneTaskPhase.cancelled;
    }
    _current?._finish(false);
    _current?._end();
    _current = null;
    _catalog?._end(); _catalog = null;
    for (final task in List<StoryCatalogTask>.of(_checkpointProgress)) { finishCheckpointProgress(task); }
    _hostVisit = null;
    _hostEntry = null;
    unawaited(_hostChanges.close());
  }
}
