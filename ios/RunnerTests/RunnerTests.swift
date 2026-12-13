import Flutter
import UIKit
import XCTest
@testable import Runner

class RunnerTests: XCTestCase {
  func testContinuousVisitsKeepResultHistoryBounded() {
    let registry = UnityVisitRegistry()
    registry.observeWindow("flutter")
    var first: UnityVisitRegistry.Visit?
    for index in 1...10000 {
      let visit = registry.beginForTest("1:\(index):\(index)")!
      if first == nil { first = visit }
      _ = registry.activate(visit.entryOperationId)
      let incarnation = registry.snapshot().incarnation
      XCTAssertEqual(registry.advanceStoryScene(visit.entryOperationId, token: visit.token,
        incarnation: incarnation, generation: 1), .registered)
      XCTAssertEqual(registry.startStoryDispatch(visit.entryOperationId, token: visit.token,
        generation: 1, sequence: 1, digest: "payload"), "started")
      registry.finishStoryDispatch("relayed")
      let terminal = registry.startTerminal(visit.entryOperationId, token: visit.token, notify: false)!
      registry.completeTerminal(terminal)
      XCTAssertEqual(registry.cancel(visit.entryOperationId), .active)
      registry.observeWindow("flutter")
      XCTAssertEqual(registry.snapshot().status, "idle")
      XCTAssertLessThanOrEqual(registry.completedResultCount, 32)
    }
    XCTAssertNil(registry.active)
    XCTAssertNil(registry.pending)
    XCTAssertNil(registry.beginForTest(first!.entryOperationId))
    XCTAssertEqual(registry.startStoryDispatch(first!.entryOperationId, token: first!.token,
      generation: 1, sequence: 1, digest: "payload"), "invalid_host")
  }
  func testOldDispatchKeepsSlotAcrossVisitReplacement() {
    let registry = UnityVisitRegistry()
    registry.observeWindow("flutter")
    let old = registry.beginForTest("1:1:1")!
    _ = registry.activate(old.entryOperationId)
    XCTAssertEqual(registry.startStoryDispatch(old.entryOperationId, token: old.token,
      generation: 1, sequence: 1, digest: "old"), "started")
    _ = registry.cancel(old.entryOperationId)
    registry.observeWindow("flutter")
    let current = registry.beginForTest("1:2:2")!
    _ = registry.activate(current.entryOperationId)
    XCTAssertEqual(registry.startStoryDispatch(old.entryOperationId, token: old.token,
      generation: 1, sequence: 2, digest: "old-late"), "invalid_host")
    XCTAssertEqual(registry.startStoryDispatch(current.entryOperationId, token: current.token,
      generation: 0, sequence: 2, digest: "new"), "busy")
    registry.finishStoryDispatch("unknown")
    XCTAssertEqual(registry.active, current)
    XCTAssertEqual(registry.startStoryDispatch(current.entryOperationId, token: current.token,
      generation: 0, sequence: 2, digest: "new"), "started")
    registry.finishStoryDispatch("relayed")
    XCTAssertEqual(registry.startStoryDispatch(current.entryOperationId, token: current.token,
      generation: 0, sequence: 2, digest: "new"), "relayed")
  }
  func testCheckpointProgressRemainsValidWhenSceneAdvances() {
    let registry = UnityVisitRegistry()
    registry.observeWindow("flutter")
    let visit = registry.beginForTest("1:1:1")!
    _ = registry.activate(visit.entryOperationId)
    let incarnation = registry.snapshot().incarnation
    XCTAssertEqual(registry.advanceStoryScene(visit.entryOperationId, token: visit.token,
      incarnation: incarnation, generation: 1), .registered)
    XCTAssertEqual(registry.storyCatalogGate(visit.entryOperationId, token: visit.token,
      incarnation: incarnation), .registered)
    XCTAssertEqual(registry.startStoryDispatch(visit.entryOperationId, token: visit.token,
      generation: 0, sequence: 1, digest: "checkpoint"), "started")
    registry.finishStoryDispatch("relayed")
    XCTAssertEqual(registry.advanceStoryScene(visit.entryOperationId, token: visit.token,
      incarnation: incarnation, generation: 2), .registered)
    XCTAssertEqual(registry.storySceneGate(visit.entryOperationId, token: visit.token,
      incarnation: incarnation, generation: 1), .stale)
    XCTAssertEqual(registry.storyCatalogGate(visit.entryOperationId, token: visit.token,
      incarnation: incarnation), .registered)
    XCTAssertEqual(registry.startStoryDispatch(visit.entryOperationId, token: visit.token,
      generation: 0, sequence: 2, digest: "checkpoint-restore"), "started")
    registry.finishStoryDispatch("relayed")
  }
  func testCatalogAndSceneShareWatermarkAndEnableProtectedData() {
    let registry = UnityVisitRegistry()
    registry.observeWindow("flutter")
    let visit = registry.beginForTest("1:1:1")!
    _ = registry.activate(visit.entryOperationId)
    let incarnation = registry.snapshot().incarnation
    XCTAssertFalse(registry.requiresProtectedStoryData(visit.token))
    XCTAssertEqual(registry.storyCatalogGate(visit.entryOperationId, token: visit.token, incarnation: "old-incarnation"), .invalidHost)
    XCTAssertFalse(registry.requiresProtectedStoryData(visit.token))
    XCTAssertEqual(registry.storyCatalogGate(visit.entryOperationId, token: visit.token, incarnation: incarnation), .registered)
    XCTAssertTrue(registry.requiresProtectedStoryData(visit.token))
    XCTAssertEqual(registry.startStoryDispatch(visit.entryOperationId, token: visit.token, generation: 0, sequence: 4, digest: "same"), "started")
    registry.finishStoryDispatch("relayed")
    XCTAssertEqual(registry.advanceStoryScene(visit.entryOperationId, token: visit.token, incarnation: incarnation, generation: 1), .registered)
    XCTAssertEqual(registry.startStoryDispatch(visit.entryOperationId, token: visit.token, generation: 1, sequence: 4, digest: "same"), "identity_conflict")
    XCTAssertEqual(registry.startStoryDispatch(visit.entryOperationId, token: visit.token, generation: 1, sequence: 3, digest: "same"), "retired_unknown")
    XCTAssertEqual(registry.startStoryDispatch(visit.entryOperationId, token: visit.token, generation: 1, sequence: 5, digest: "same"), "started")
    registry.finishStoryDispatch("relayed")
    _ = registry.cancel(visit.entryOperationId)
    XCTAssertFalse(registry.requiresProtectedStoryData(visit.token))
  }
  func testUnityPauseRequiresFreshClosedRelayBeforeIngressReopens() {
    let state = UnityAvailabilityState()
    state.begin(1); state.activateIngress(1)
    _ = state.register(availabilitySnapshot(1)); state.complete(state.takeNext()!, success: true)
    _ = state.register(availabilitySnapshot(2, enabled: true))
    XCTAssertEqual(state.gateSnapshot(1)?.allowed, true)
    state.suspendIngress()
    XCTAssertEqual(state.captureIngress().gate?.allowed, false)
    state.resumeIngress()
    XCTAssertEqual(state.gateSnapshot(1)?.allowed, false)
    func next(_ revision: Int64, enabled: Bool) -> UnityAvailabilityState.Snapshot {
      UnityAvailabilityState.Snapshot(hostVisitToken: 1, revision: revision,
        closedSyncGeneration: 2, gateGeneration: 2, canAcceptStart: enabled,
        enabled: enabled, bluetoothState: "state", bluetoothToggle: enabled ? "true" : "false")
    }
    _ = state.register(next(3, enabled: false)); state.complete(state.takeNext()!, success: true)
    _ = state.register(next(4, enabled: true))
    XCTAssertEqual(state.gateSnapshot(1)?.allowed, true)
  }

  func testDispatchCacheIsBoundedAndNeverRepeatsRetiredOperations() {
    let registry = UnityVisitRegistry()
    registry.observeWindow("flutter")
    let visit = registry.beginForTest("1:1:1")!
    _ = registry.activate(visit.entryOperationId)
    func start(_ sequence: Int64, _ digest: String = "digest") -> String {
      registry.startStoryDispatch(visit.entryOperationId, token: visit.token,
        generation: 1, sequence: sequence, digest: digest)
    }
    XCTAssertEqual(start(2), "started")
    XCTAssertEqual(start(2), "in_progress")
    XCTAssertEqual(start(2, "other"), "identity_conflict")
    XCTAssertEqual(start(3), "busy")
    registry.finishStoryDispatch("unknown")
    XCTAssertEqual(start(2), "unknown")
    XCTAssertEqual(start(1), "retired_unknown")
    for sequence in 3...33 {
      XCTAssertEqual(start(Int64(sequence)), "started")
      registry.finishStoryDispatch("relayed")
    }
    XCTAssertEqual(registry.completedResultCount, 32)
    XCTAssertEqual(start(2), "unknown")
    XCTAssertEqual(start(34), "started")
    registry.finishStoryDispatch("relayed")
    XCTAssertEqual(start(2), "retired_unknown")
    XCTAssertEqual(start(Int64.max), "started")
    registry.finishStoryDispatch("not_ready")
    XCTAssertEqual(start(Int64.max), "not_ready")
    let terminal = registry.startTerminal(visit.entryOperationId, token: visit.token, notify: true)!
    XCTAssertEqual(registry.storySceneGate(visit.entryOperationId, token: visit.token,
      incarnation: registry.snapshot().incarnation, generation: 1), .invalidHost)
    registry.completeTerminal(terminal)
    XCTAssertEqual(registry.completedResultCount, 32)
    XCTAssertEqual(start(Int64.max), "invalid_host")
  }

  func testStorySceneGenerationIsMonotonicAndScopedToExactHost() {
    let registry = UnityVisitRegistry()
    registry.observeWindow("flutter")
    let visit = registry.beginForTest("1:1:1")!
    let incarnation = registry.snapshot().incarnation
    XCTAssertEqual(registry.advanceStoryScene(visit.entryOperationId, token: visit.token,
      incarnation: incarnation, generation: 1), .registered)
    XCTAssertEqual(registry.storySceneGate(visit.entryOperationId, token: visit.token,
      incarnation: incarnation, generation: 1), .invalidHost)
    _ = registry.activate(visit.entryOperationId)
    XCTAssertTrue(registry.claimStoryDispatch(visit.entryOperationId, token: visit.token, sequence: 2))
    XCTAssertFalse(registry.claimStoryDispatch(visit.entryOperationId, token: visit.token, sequence: 2))
    XCTAssertFalse(registry.claimStoryDispatch(visit.entryOperationId, token: visit.token, sequence: 1))
    XCTAssertFalse(registry.claimStoryDispatch(visit.entryOperationId, token: visit.token + 1, sequence: 3))
    XCTAssertTrue(registry.claimStoryDispatch(visit.entryOperationId, token: visit.token, sequence: 3))
    XCTAssertEqual(registry.advanceStoryScene(visit.entryOperationId, token: visit.token,
      incarnation: incarnation, generation: 2), .registered)
    XCTAssertEqual(registry.advanceStoryScene(visit.entryOperationId, token: visit.token,
      incarnation: incarnation, generation: 1), .stale)
    XCTAssertEqual(registry.storySceneGate(visit.entryOperationId, token: visit.token,
      incarnation: incarnation, generation: 1), .stale)
    XCTAssertEqual(registry.storySceneGate(visit.entryOperationId, token: visit.token,
      incarnation: incarnation, generation: 3), .notRegistered)
    XCTAssertEqual(registry.advanceStoryScene(visit.entryOperationId, token: visit.token,
      incarnation: "old", generation: 3), .invalidHost)
    _ = registry.cancel(visit.entryOperationId)
    XCTAssertEqual(registry.storySceneGate(visit.entryOperationId, token: visit.token,
      incarnation: incarnation, generation: 2), .invalidHost)
  }

  func testUnityAdmissionSnapshotExpiresAfterPendingVisitRetires() {
    let registry = UnityVisitRegistry()
    registry.observeWindow("flutter")
    let snapshot = registry.snapshot()
    let first = registry.begin("1:1:1", incarnation: snapshot.incarnation, revision: snapshot.revision)!
    XCTAssertEqual(registry.cancel(first.entryOperationId), .pending)
    let current = registry.snapshot()
    XCTAssertNil(registry.begin("1:2:2", incarnation: snapshot.incarnation, revision: snapshot.revision))
    XCTAssertEqual(registry.snapshot().revision, current.revision)
    XCTAssertNotNil(registry.begin("1:2:2", incarnation: current.incarnation, revision: current.revision))
    XCTAssertNil(registry.activate(first.entryOperationId))
  }

  func testUnityWindowUnknownAndOldTerminalDoNotReleaseCurrentVisit() {
    let registry = UnityVisitRegistry()
    registry.observeWindow("flutter")
    let old = registry.beginForTest("1:1:1")!
    _ = registry.activate(old.entryOperationId)
    XCTAssertEqual(registry.cancel(old.entryOperationId), .active)
    registry.observeWindow("unknown")
    XCTAssertEqual(registry.snapshot().status, "returning")
    XCTAssertNil(registry.beginForTest("1:2:2"))
    registry.observeWindow("flutter")
    let current = registry.beginForTest("1:2:2")!
    _ = registry.activate(current.entryOperationId)
    XCTAssertNil(registry.startTerminal(old.entryOperationId, token: old.token, notify: true))
    XCTAssertEqual(registry.cancel(old.entryOperationId), .none)
    XCTAssertEqual(registry.active, current)
  }

  func testUnityTerminalCacheEvictionPreservesRetirementWatermark() {
    let registry = UnityVisitRegistry()
    registry.observeWindow("flutter")
    var first: UnityVisitRegistry.Visit?
    for index in 1...40 {
      let entry = "1:\(index):\(index)"
      let visit = registry.beginForTest(entry)!
      if index == 1 { first = visit }
      let terminal = registry.startTerminal(entry, token: visit.token, notify: false)!
      registry.completeTerminal(terminal)
      XCTAssertEqual(registry.cancel(entry), .pending)
    }
    XCTAssertNil(registry.terminal(first!.entryOperationId))
    XCTAssertNil(registry.startTerminal(first!.entryOperationId, token: first!.token, notify: true))
    XCTAssertNil(registry.beginForTest(first!.entryOperationId))
    XCTAssertNotNil(registry.terminal("1:9:9"))
    XCTAssertNotNil(registry.terminal("1:40:40"))
    XCTAssertEqual((1...40).filter { registry.terminal("1:\($0):\($0)") != nil }.count, 32)
  }

  func testUnityRegistryRecreationRejectsOldIncarnation() {
    let old = UnityVisitRegistry()
    let fresh = UnityVisitRegistry()
    old.observeWindow("flutter")
    fresh.observeWindow("flutter")
    let stale = old.snapshot()
    let current = fresh.snapshot()
    XCTAssertNotEqual(stale.incarnation, current.incarnation)
    XCTAssertNil(fresh.begin("1:1:1", incarnation: stale.incarnation, revision: stale.revision))
    XCTAssertEqual(fresh.snapshot().revision, current.revision)
  }

  func testUnityTerminalKeepsFirstDecisionAndRejectsOtherToken() {
    let registry = UnityVisitRegistry()
    registry.observeWindow("flutter")
    let visit = registry.beginForTest("1:1:1")!
    _ = registry.activate(visit.entryOperationId)
    XCTAssertNil(registry.startTerminal(visit.entryOperationId, token: visit.token + 1, notify: true))
    let terminal = registry.startTerminal(visit.entryOperationId, token: visit.token, notify: true)!
    XCTAssertTrue(terminal === registry.startTerminal(visit.entryOperationId, token: visit.token, notify: false))
    XCTAssertTrue(terminal.notificationRequested)
    terminal.notification = "relayed"
    registry.completeTerminal(terminal)
    _ = registry.cancel(visit.entryOperationId)
    XCTAssertTrue(terminal === registry.startTerminal(visit.entryOperationId, token: visit.token, notify: false))
  }

  func testUnityAdmissionRejectsStaleSnapshotAndOldIncarnation() {
    let registry = UnityVisitRegistry()
    XCTAssertEqual(registry.snapshot().status, "unknown")
    registry.observeWindow("flutter")
    let idle = registry.snapshot()
    XCTAssertNil(registry.begin("1:1:1", incarnation: "old", revision: idle.revision))
    let first = registry.begin("1:1:1", incarnation: idle.incarnation, revision: idle.revision)
    XCTAssertNotNil(first)
    XCTAssertNil(registry.begin("1:2:2", incarnation: idle.incarnation, revision: idle.revision))
    XCTAssertEqual(registry.activate("1:1:1"), first)
    XCTAssertEqual(registry.cancel("1:1:1"), .active)
    XCTAssertEqual(registry.snapshot().status, "returning")
    registry.observeWindow("unknown")
    XCTAssertNil(registry.beginForTest("1:2:2"))
    registry.observeWindow("flutter")
    XCTAssertNotNil(registry.beginForTest("1:2:2"))
  }

  func testUnityNativeAdmissionQueryIsReadOnly() {
    let bridge = UnityChannelBridge.shared
    let replied = expectation(description: "native admission snapshot")
    bridge.handleNativeMethodCall(FlutterMethodCall(methodName: "queryUnityHostAdmission",
      arguments: nil)) { value in
        let payload = value as? [String: Any]
        XCTAssertNotNil(payload?["nativeIncarnation"] as? String)
        XCTAssertNotNil(payload?["admissionRevision"] as? Int64)
        XCTAssertNotNil(payload?["status"] as? String)
        replied.fulfill()
      }
    wait(for: [replied], timeout: 2)
  }

  func testUnityReservedVisitHasStableTokenBeforeDisplayActivation() {
    let registry = UnityVisitRegistry()
    registry.observeWindow("flutter")
    let reserved = registry.beginForTest("1:1:1")
    XCTAssertNotNil(reserved)
    XCTAssertNil(registry.active)
    XCTAssertEqual(registry.pending, reserved)
    XCTAssertEqual(registry.beginForTest("1:1:1"), reserved)
    XCTAssertEqual(registry.activate("1:1:1"), reserved)
  }

  func testUnityOldCloseCompletionCannotProveNewCloseGeneration() {
    let state = UnityAvailabilityState()
    func next(_ revision: Int64, enabled: Bool) -> UnityAvailabilityState.Snapshot {
      UnityAvailabilityState.Snapshot(hostVisitToken: 1, revision: revision,
        closedSyncGeneration: 2, gateGeneration: 2, canAcceptStart: enabled,
        enabled: enabled, bluetoothState: "state", bluetoothToggle: enabled ? "true" : "false")
    }
    state.begin(1)
    state.activateIngress(1)
    _ = state.register(availabilitySnapshot(1))
    let oldClose = state.takeNext()!
    _ = state.register(next(2, enabled: true))
    state.complete(oldClose, success: true)
    XCTAssertEqual(state.gateSnapshot(1)?.allowed, false)
    XCTAssertNil(state.gateSnapshot(1)?.relayedRevision)
    state.complete(state.takeNext()!, success: true)
    XCTAssertEqual(state.gateSnapshot(1)?.allowed, false)
    _ = state.register(next(3, enabled: false))
    state.complete(state.takeNext()!, success: true)
    _ = state.register(next(4, enabled: true))
    XCTAssertEqual(state.gateSnapshot(1)?.allowed, true)
    XCTAssertEqual(state.gateSnapshot(1)?.relayedRevision, 3)
  }

  func testUnityDelayedOpenCompletionCannotReplaceNewerClose() {
    let state = UnityAvailabilityState()
    var sent: [String] = []
    state.begin(1)
    state.activateIngress(1)
    _ = state.register(availabilitySnapshot(1, enabled: true))
    let oldOpen = state.takeNext()!
    let close = UnityAvailabilityState.Snapshot(hostVisitToken: 1, revision: 2,
      closedSyncGeneration: 1, gateGeneration: 2, canAcceptStart: false,
      enabled: false, bluetoothState: "state", bluetoothToggle: "false")
    _ = state.register(close)
    state.complete(oldOpen, success: true)
    XCTAssertEqual(state.register(availabilitySnapshot(1, enabled: true)), .stale)
    XCTAssertEqual(state.gateSnapshot(1)?.allowed, false)
    let outcome = UnityAvailabilityPump.run(state: state, canRelay: true) { sent.append($0); return true }!
    XCTAssertEqual(outcome.snapshot, close)
    XCTAssertEqual(sent, ["false", "state"])
    XCTAssertNil(state.takeNext())
    XCTAssertEqual(state.gateSnapshot(1)?.allowed, false)
  }

  func testUnityExitIngressKeepsOldHostEvidenceAfterReplacement() {
    let state = UnityAvailabilityState()
    state.begin(1)
    state.activateIngress(1)
    _ = state.register(availabilitySnapshot(1))
    state.complete(state.takeNext()!, success: true)
    _ = state.register(availabilitySnapshot(2, enabled: true))
    let exit = state.captureIngress()
    state.end(1)
    state.begin(2)
    state.activateIngress(2)
    let current = state.captureIngress()
    XCTAssertEqual(exit.evidence?["hostVisitToken"] as? Int64, 1)
    XCTAssertEqual(exit.evidence?["allowedAtIngress"] as? Bool, true)
    XCTAssertEqual(current.evidence?["hostVisitToken"] as? Int64, 2)
    XCTAssertEqual(current.evidence?["allowedAtIngress"] as? Bool, false)
    XCTAssertLessThan(exit.sequence, current.sequence)
  }

  func testUnityAlternatingUpdatesWhileRelayBlockedKeepOnlyFinalClose() {
    let state = UnityAvailabilityState()
    state.begin(1)
    _ = state.register(availabilitySnapshot(1, enabled: true))
    let inFlight = state.takeNext()!
    for revision in 2...1001 {
      _ = state.register(availabilitySnapshot(Int64(revision), enabled: revision % 2 == 1))
    }
    let finalClose = availabilitySnapshot(1002)
    _ = state.register(finalClose)
    XCTAssertNil(state.takeNext())
    state.complete(inFlight, success: true)
    XCTAssertEqual(state.takeNext(), finalClose)
    XCTAssertNil(state.takeNext())
  }

  func testUnityIngressKeepsReceiptEvidenceAcrossGateChangesAndHostReplacement() {
    let state = UnityAvailabilityState()
    XCTAssertNil(state.captureIngress().evidence)
    state.begin(1)
    XCTAssertNil(state.captureIngress().evidence)
    state.activateIngress(1)
    let beforeState = state.captureIngress()
    XCTAssertEqual(beforeState.evidence?["allowedAtIngress"] as? Bool, false)
    XCTAssertTrue(beforeState.evidence?["gateGeneration"] is NSNull)
    _ = state.register(availabilitySnapshot(1))
    let attempt = state.takeNext()!
    let beforeRelay = state.captureIngress()
    state.complete(attempt, success: true)
    _ = state.register(availabilitySnapshot(2, enabled: true))
    let afterRelay = state.captureIngress()
    XCTAssertEqual(beforeRelay.evidence?["allowedAtIngress"] as? Bool, false)
    XCTAssertTrue(beforeRelay.evidence?["relayedRevision"] is NSNull)
    XCTAssertEqual(afterRelay.evidence?["allowedAtIngress"] as? Bool, true)
    XCTAssertEqual(afterRelay.evidence?["relayedRevision"] as? Int64, 1)
    XCTAssertLessThan(beforeRelay.sequence, afterRelay.sequence)
    state.end(1)
    state.begin(2)
    state.activateIngress(2)
    XCTAssertEqual(afterRelay.evidence?["hostVisitToken"] as? Int64, 1)
    XCTAssertEqual(state.captureIngress().evidence?["hostVisitToken"] as? Int64, 2)
    state.closeIngress()
    XCTAssertNil(state.captureIngress().evidence)
    XCTAssertEqual(afterRelay.evidence?["allowedAtIngress"] as? Bool, true)
  }

  func testUnityFrameworkLifecycleCallbacksKeepOriginalGeneration() {
    var events: [Int64] = []
    let old = UnityFrameworkLifecycleListener(generation: 3) { events.append($0) }
    let current = UnityFrameworkLifecycleListener(generation: 4) { events.append($0) }
    current.unityDidUnload(nil)
    old.unityDidQuit(nil)
    XCTAssertEqual(events, [4, 3])
  }

  func testUnityAvailabilityDelayedPumpRelaysOnlyLatestState() {
    let state = UnityAvailabilityState()
    var calls: [String] = []
    state.begin(1)
    _ = state.register(availabilitySnapshot(1, enabled: true))
    XCTAssertNil(UnityAvailabilityPump.run(state: state, canRelay: false) { calls.append($0); return true })
    _ = state.register(availabilitySnapshot(2))
    let outcome = UnityAvailabilityPump.run(state: state, canRelay: true) { calls.append($0); return true }!
    XCTAssertEqual(outcome.snapshot, availabilitySnapshot(2))
    XCTAssertTrue(outcome.success)
    XCTAssertEqual(calls, ["false", "state"])
    XCTAssertNil(UnityAvailabilityPump.run(state: state, canRelay: true) { calls.append($0); return true })
  }

  func testUnityAvailabilityGateRequiresMatchingCompletedClose() {
    let state = UnityAvailabilityState()
    state.begin(1)
    let closed = availabilitySnapshot(1)
    _ = state.register(closed)
    let inFlight = state.takeNext()!
    _ = state.register(availabilitySnapshot(2, enabled: true))
    XCTAssertEqual(state.gateSnapshot(1)?.allowed, false)
    state.complete(inFlight, success: true)
    XCTAssertEqual(state.gateSnapshot(1)?.allowed, true)
    XCTAssertEqual(state.gateSnapshot(1)?.relayedRevision, 1)
    let newGeneration = UnityAvailabilityState.Snapshot(
      hostVisitToken: 1, revision: 3, closedSyncGeneration: 2,
      gateGeneration: 1, canAcceptStart: true, enabled: true,
      bluetoothState: "state", bluetoothToggle: "true"
    )
    _ = state.register(newGeneration)
    XCTAssertEqual(state.gateSnapshot(1)?.allowed, false)
    XCTAssertNil(state.gateSnapshot(1)?.relayedRevision)
    XCTAssertEqual(state.register(availabilitySnapshot(4, enabled: true)), .conflict)
  }

  func testUnityHostEvidenceRequiresMatchingLifecycleAndRuntime() {
    XCTAssertFalse(UnityHostEvidence.presented(visitMatches: false, runtimeMatches: true,
      windowMatches: true, windowVisibleAndKey: true, controllerAttached: true, appActive: true))
    XCTAssertFalse(UnityHostEvidence.presented(visitMatches: true, runtimeMatches: false,
      windowMatches: true, windowVisibleAndKey: true, controllerAttached: true, appActive: true))
    XCTAssertFalse(UnityHostEvidence.presented(visitMatches: true, runtimeMatches: true,
      windowMatches: true, windowVisibleAndKey: true, controllerAttached: true, appActive: false))
    XCTAssertTrue(UnityHostEvidence.presented(visitMatches: true, runtimeMatches: true,
      windowMatches: true, windowVisibleAndKey: true, controllerAttached: true, appActive: true))
    XCTAssertFalse(UnityHostEvidence.canRelay(presented: false, runtimeReady: true, relayAttached: true))
    XCTAssertFalse(UnityHostEvidence.canRelay(presented: true, runtimeReady: false, relayAttached: true))
    XCTAssertTrue(UnityHostEvidence.canRelay(presented: true, runtimeReady: true, relayAttached: true))
  }

  func testRetainedUnityWindowRequiresCurrentRuntimeAndVisitEvidence() {
    XCTAssertFalse(UnityHostEvidence.presented(visitMatches: false, runtimeMatches: true,
      windowMatches: true, windowVisibleAndKey: true, controllerAttached: true, appActive: true))
    XCTAssertFalse(UnityHostEvidence.presented(visitMatches: true, runtimeMatches: false,
      windowMatches: true, windowVisibleAndKey: true, controllerAttached: true, appActive: true))
    XCTAssertFalse(UnityHostEvidence.canRelay(presented: true, runtimeReady: false, relayAttached: true))
    XCTAssertTrue(UnityHostEvidence.canRelay(presented: true, runtimeReady: true, relayAttached: true))
    XCTAssertFalse(UnityHostEvidence.presented(visitMatches: true, runtimeMatches: true,
      windowMatches: true, windowVisibleAndKey: true, controllerAttached: true, appActive: false))
  }

  func testUnityHostEventsKeepOriginalVisitAndRelayIdentity() {
    let visit = UnityVisitRegistry.Visit(entryOperationId: "1:2:3", token: 1)
    let state = UnityHostEventFactory.hostState(visit: visit, hostPresented: false, canRelay: false, hostStateRevision: 4)
    XCTAssertEqual(state["entryOperationId"] as? String, "1:2:3")
    XCTAssertEqual(state["hostVisitToken"] as? Int64, 1)
    XCTAssertEqual(state["canRelay"] as? Bool, false)
    XCTAssertEqual(state["hostPresented"] as? Bool, false)
    XCTAssertEqual(state["hostStateRevision"] as? Int64, 4)
    let failed = UnityHostEventFactory.relayResult(
      visit: visit, snapshot: availabilitySnapshot(4), attempt: 5, success: false
    )
    XCTAssertEqual(failed["type"] as? String, "relayFailed")
    XCTAssertEqual(failed["entryOperationId"] as? String, "1:2:3")
    XCTAssertEqual(failed["hostVisitToken"] as? Int64, 1)
    XCTAssertEqual(failed["availabilityRevision"] as? Int64, 4)
    XCTAssertEqual(failed["attemptId"] as? Int64, 5)
    XCTAssertEqual(failed["closedSyncGeneration"] as? Int64, 1)
  }

  func testUnityAvailabilityRelayOrderAndPartialFailure() {
    var calls: [String] = []
    XCTAssertTrue(UnityAvailabilityRelay.send(enabled: true, state: "state", toggle: "toggle") {
      calls.append($0)
      return true
    })
    XCTAssertEqual(calls, ["state", "toggle"])
    calls.removeAll()
    XCTAssertFalse(UnityAvailabilityRelay.send(enabled: false, state: "state", toggle: "toggle") {
      calls.append($0)
      return $0 != "state"
    })
    XCTAssertEqual(calls, ["toggle", "state"])
    calls.removeAll()
    XCTAssertFalse(UnityAvailabilityRelay.send(enabled: true, state: "state", toggle: "toggle") {
      calls.append($0)
      return false
    })
    XCTAssertEqual(calls, ["state"])
  }

  func testUnityRelayMissingFrameworkReportsFailure() {
    XCTAssertFalse(OmaoUnityCanSendMessage(nil))
    XCTAssertFalse(OmaoUnityCanSendMessage(NSObject()))
    XCTAssertFalse(OmaoUnityTrySendMessage(nil, "FlutterBridge", "OnFlutterMessage", "{}"))
    XCTAssertFalse(OmaoUnityTrySendMessage(NSObject(), "FlutterBridge", "OnFlutterMessage", "{}"))
  }

  func testUnityRelayInvokesAvailableSelector() {
    let framework = RecordingUnityFramework()
    XCTAssertTrue(OmaoUnityCanSendMessage(framework))
    XCTAssertTrue(OmaoUnityTrySendMessage(framework, "FlutterBridge", "OnFlutterMessage", "payload"))
    XCTAssertEqual(framework.calls, ["FlutterBridge|OnFlutterMessage|payload"])
  }

  private func availabilitySnapshot(_ revision: Int64, enabled: Bool = false, token: Int64 = 1) -> UnityAvailabilityState.Snapshot {
    UnityAvailabilityState.Snapshot(
      hostVisitToken: token, revision: revision, closedSyncGeneration: 1,
      gateGeneration: 1, canAcceptStart: enabled, enabled: enabled,
      bluetoothState: "state", bluetoothToggle: enabled ? "true" : "false"
    )
  }

  func testUnityAvailabilityLatestRevisionReplacesPending() {
    let state = UnityAvailabilityState()
    state.begin(1)
    XCTAssertEqual(state.register(availabilitySnapshot(1, enabled: true)), .queued)
    XCTAssertEqual(state.register(availabilitySnapshot(2)), .queued)
    XCTAssertEqual(state.register(availabilitySnapshot(1, enabled: true)), .stale)
    XCTAssertEqual(state.takeNext(), availabilitySnapshot(2))
    XCTAssertNil(state.takeNext())
  }

  func testUnityAvailabilityRejectsSameRevisionConflict() {
    let state = UnityAvailabilityState()
    state.begin(1)
    XCTAssertEqual(state.register(availabilitySnapshot(1)), .queued)
    XCTAssertEqual(state.register(availabilitySnapshot(1, enabled: true)), .conflict)
    XCTAssertEqual(state.takeNext(), availabilitySnapshot(1))
  }

  func testUnityAvailabilityOldInFlightBlocksNewVisit() {
    let state = UnityAvailabilityState()
    state.begin(1)
    _ = state.register(availabilitySnapshot(1))
    let old = state.takeNext()!
    state.end(1)
    state.begin(2)
    let next = availabilitySnapshot(1, token: 2)
    _ = state.register(next)
    XCTAssertNil(state.takeNext())
    state.complete(old, success: true)
    XCTAssertEqual(state.takeNext(), next)
  }

  func testUnityAvailabilityRelayedRevisionNeedsExplicitResync() {
    let state = UnityAvailabilityState()
    let value = availabilitySnapshot(1)
    state.begin(1)
    _ = state.register(value)
    state.complete(state.takeNext()!, success: true)
    XCTAssertTrue(state.wasRelayed(value))
    _ = state.register(value)
    XCTAssertNil(state.takeNext())
    _ = state.register(value, resync: true)
    XCTAssertEqual(state.takeNext(), value)
  }

  func testUnityAvailabilityOldFailureDoesNotReplaceNewState() {
    let state = UnityAvailabilityState()
    state.begin(1)
    _ = state.register(availabilitySnapshot(1))
    let old = state.takeNext()!
    _ = state.register(availabilitySnapshot(2))
    state.complete(old, success: false)
    XCTAssertEqual(state.takeNext(), availabilitySnapshot(2))
  }

  func testUnityAvailabilityRepeatedResyncWhileRelayingCoalesces() {
    let state = UnityAvailabilityState()
    let value = availabilitySnapshot(1)
    state.begin(1)
    _ = state.register(value)
    let first = state.takeNext()!
    _ = state.register(value, resync: true)
    _ = state.register(value, resync: true)
    XCTAssertNil(state.takeNext())
    state.complete(first, success: true)
    let followup = state.takeNext()!
    XCTAssertEqual(followup, value)
    state.complete(followup, success: true)
    XCTAssertNil(state.takeNext())
  }

  func testUnityAvailabilityFailedRelayPreservesPendingWithoutProof() {
    let state = UnityAvailabilityState()
    let value = availabilitySnapshot(1)
    state.begin(1)
    _ = state.register(value)
    state.complete(state.takeNext()!, success: false)
    XCTAssertFalse(state.wasRelayed(value))
    XCTAssertEqual(state.takeNext(), value)
  }

  func testUnityAvailabilityRejectsInactiveAndDifferentHosts() {
    let state = UnityAvailabilityState()
    XCTAssertEqual(state.register(availabilitySnapshot(1)), .dropped)
    state.begin(2)
    XCTAssertEqual(state.register(availabilitySnapshot(1)), .dropped)
    XCTAssertNil(state.takeNext())
    state.end(2)
    XCTAssertEqual(state.register(availabilitySnapshot(1)), .dropped)
  }

  func testUnityAvailabilitySameRevisionRejectsChangedGeneration() {
    let state = UnityAvailabilityState()
    let value = availabilitySnapshot(1)
    let changed = UnityAvailabilityState.Snapshot(
      hostVisitToken: 1, revision: 1, closedSyncGeneration: 2,
      gateGeneration: 1, canAcceptStart: false, enabled: false,
      bluetoothState: "state", bluetoothToggle: "false"
    )
    state.begin(1)
    _ = state.register(value)
    XCTAssertEqual(state.register(changed), .conflict)
    XCTAssertEqual(state.takeNext(), value)
  }

  func testUnityAvailabilityOldHostEndPreservesNewPendingState() {
    let state = UnityAvailabilityState()
    state.begin(1)
    _ = state.register(availabilitySnapshot(1))
    let old = state.takeNext()!
    state.begin(2)
    XCTAssertFalse(state.ownsHost(1))
    XCTAssertTrue(state.ownsHost(2))
    let next = availabilitySnapshot(1, token: 2)
    _ = state.register(next)
    state.end(1)
    state.complete(old, success: true)
    XCTAssertEqual(state.takeNext(), next)
  }

  func testUnityVisitActiveBlocksNewPendingEntry() {
    let registry = UnityVisitRegistry()
    registry.observeWindow("flutter")
    _ = registry.beginForTest("1:1:1")
    _ = registry.activate("1:1:1")
    XCTAssertNil(registry.beginForTest("1:2:2"))
    XCTAssertEqual(registry.cancel("1:1:1"), .active)
    XCTAssertEqual(registry.snapshot().status, "returning")
    registry.observeWindow("flutter")
    XCTAssertNotNil(registry.beginForTest("1:2:2"))
  }

  func testUnityAvailabilityManyUpdatesKeepOnlyLatestPending() {
    let state = UnityAvailabilityState()
    state.begin(1)
    _ = state.register(availabilitySnapshot(1))
    let old = state.takeNext()!
    for revision in 2...1000 { _ = state.register(availabilitySnapshot(Int64(revision))) }
    XCTAssertNil(state.takeNext())
    state.complete(old, success: true)
    let latest = state.takeNext()!
    XCTAssertEqual(latest, availabilitySnapshot(1000))
    state.complete(latest, success: true)
    XCTAssertNil(state.takeNext())
    XCTAssertEqual(state.register(availabilitySnapshot(999)), .stale)
  }

  func testUnityAvailabilityOldCompletionCannotFinishIdenticalResyncAttempt() {
    let state = UnityAvailabilityState()
    let value = availabilitySnapshot(1)
    state.begin(1)
    _ = state.register(value)
    let first = state.takeNext()!
    state.complete(first, success: true)
    _ = state.register(value, resync: true)
    let second = state.takeNext()!
    state.complete(first, success: false)
    XCTAssertNil(state.takeNext())
    state.complete(second, success: true)
    XCTAssertNil(state.takeNext())
    XCTAssertTrue(state.wasRelayed(value))
  }

  func testExample() {
    // If you add code to the Runner application, consider adding tests here.
    // See https://developer.apple.com/documentation/xctest for more information about using XCTest.
  }

  func testUnityVisitRepeatedEntryRetainsHostIdentity() {
    let registry = UnityVisitRegistry()
    registry.observeWindow("flutter")
    let first = registry.beginForTest("1:1:1")
    XCTAssertNotNil(first)
    XCTAssertEqual(first, registry.beginForTest("1:1:1"))
    XCTAssertEqual(first, registry.activate("1:1:1"))
    XCTAssertEqual(first, registry.beginForTest("1:1:1"))
    XCTAssertEqual(first, registry.activate("1:1:1"))
  }

  func testUnityVisitOldCancellationPreservesNewVisit() {
    let registry = UnityVisitRegistry()
    registry.observeWindow("flutter")
    let old = registry.beginForTest("1:1:1")!
    XCTAssertEqual(old, registry.activate("1:1:1"))
    XCTAssertNil(registry.beginForTest("1:2:2"))
    XCTAssertEqual(registry.cancel("1:1:1"), .active)
    registry.observeWindow("flutter")
    let next = registry.beginForTest("1:2:2")!
    XCTAssertNotEqual(old.token, next.token)
    XCTAssertEqual(next, registry.activate("1:2:2"))
    XCTAssertEqual(registry.cancel("1:1:1"), .none)
    XCTAssertEqual(registry.active, next)
    XCTAssertNil(registry.beginForTest("1:1:1"))
  }

  func testUnityVisitCancellationBeforeEntryRejectsLateHandshake() {
    let registry = UnityVisitRegistry()
    registry.observeWindow("flutter")
    XCTAssertEqual(registry.cancel("1:1:1"), .none)
    XCTAssertNil(registry.beginForTest("1:1:1"))
    let next = registry.beginForTest("1:2:2")!
    XCTAssertEqual(registry.cancel("1:2:2"), .pending)
    XCTAssertNil(registry.activate("1:2:2"))
    XCTAssertNil(registry.beginForTest("1:2:2"))
    XCTAssertNotNil(next)
  }

  func testUnityVisitMalformedIdentityCannotReplaceCurrent() {
    let registry = UnityVisitRegistry()
    registry.observeWindow("flutter")
    let current = registry.beginForTest("2:3:4")!
    XCTAssertNil(registry.beginForTest("bad-entry"))
    XCTAssertNil(registry.beginForTest("0:4:5"))
    XCTAssertNil(registry.beginForTest("2:4:3"))
    XCTAssertEqual(registry.activate("2:3:4"), current)
  }

}

private final class RecordingUnityFramework: NSObject {
  var calls: [String] = []

  @objc(sendMessageToGOWithName:functionName:message:)
  func sendMessage(
    _ gameObject: UnsafePointer<CChar>,
    functionName: UnsafePointer<CChar>,
    message: UnsafePointer<CChar>
  ) {
    calls.append("\(String(cString: gameObject))|\(String(cString: functionName))|\(String(cString: message))")
  }
}

private extension UnityVisitRegistry {
  func beginForTest(_ entry: String) -> Visit? {
    let state = snapshot()
    return begin(entry, incarnation: state.incarnation, revision: state.revision)
  }
}
