import Flutter
import UIKit
import XCTest
@testable import Runner

class RunnerTests: XCTestCase {

  func testUnityNativeHandshakeReturnsBeforeDisplayIsRequested() {
    let bridge = UnityChannelBridge.shared
    let entry = "999999:1:1"
    let replied = expectation(description: "native handshake")
    var payload: [String: Any]?
    bridge.handleNativeMethodCall(FlutterMethodCall(methodName: "beginUnityVisit",
      arguments: ["entryOperationId": entry])) { value in
        payload = value as? [String: Any]
        replied.fulfill()
      }
    wait(for: [replied], timeout: 2)
    XCTAssertEqual(payload?["entryOperationId"] as? String, entry)
    XCTAssertNotNil(payload?["hostVisitToken"] as? Int64)
    XCTAssertEqual(payload?["canRelay"] as? Bool, false)
    let cancelled = expectation(description: "cancel pending visit")
    bridge.handleNativeMethodCall(FlutterMethodCall(methodName: "cancelUnityVisit",
      arguments: ["entryOperationId": entry])) { _ in cancelled.fulfill() }
    wait(for: [cancelled], timeout: 2)
  }

  func testUnityReservedVisitHasStableTokenBeforeDisplayActivation() {
    let registry = UnityVisitRegistry()
    let reserved = registry.begin("1:1:1")
    XCTAssertNotNil(reserved)
    XCTAssertNil(registry.active)
    XCTAssertEqual(registry.pending, reserved)
    XCTAssertEqual(registry.begin("1:1:1"), reserved)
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

  func testUnityHostEventsKeepOriginalVisitAndRelayIdentity() {
    let visit = UnityVisitRegistry.Visit(entryOperationId: "1:2:3", token: 1)
    let state = UnityHostEventFactory.hostState(visit: visit, canRelay: false)
    XCTAssertEqual(state["entryOperationId"] as? String, "1:2:3")
    XCTAssertEqual(state["hostVisitToken"] as? Int64, 1)
    XCTAssertEqual(state["canRelay"] as? Bool, false)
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

  func testUnityVisitOldActiveCancellationPreservesNewPendingEntry() {
    let registry = UnityVisitRegistry()
    _ = registry.begin("1:1:1")
    _ = registry.activate("1:1:1")
    let pending = registry.begin("1:2:2")!
    XCTAssertEqual(registry.cancel("1:1:1"), .active)
    XCTAssertEqual(registry.activate("1:2:2"), pending)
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
    let first = registry.begin("1:1:1")
    XCTAssertNotNil(first)
    XCTAssertEqual(first, registry.begin("1:1:1"))
    XCTAssertEqual(first, registry.activate("1:1:1"))
    XCTAssertEqual(first, registry.begin("1:1:1"))
    XCTAssertEqual(first, registry.activate("1:1:1"))
  }

  func testUnityVisitOldCancellationPreservesNewVisit() {
    let registry = UnityVisitRegistry()
    let old = registry.begin("1:1:1")!
    XCTAssertEqual(old, registry.activate("1:1:1"))
    let next = registry.begin("1:2:2")!
    XCTAssertNotEqual(old.token, next.token)
    XCTAssertEqual(next, registry.activate("1:2:2"))
    XCTAssertEqual(registry.cancel("1:1:1"), .none)
    XCTAssertEqual(registry.active, next)
    XCTAssertNil(registry.begin("1:1:1"))
  }

  func testUnityVisitCancellationBeforeEntryRejectsLateHandshake() {
    let registry = UnityVisitRegistry()
    XCTAssertEqual(registry.cancel("1:1:1"), .none)
    XCTAssertNil(registry.begin("1:1:1"))
    let next = registry.begin("1:2:2")!
    XCTAssertEqual(registry.cancel("1:2:2"), .pending)
    XCTAssertNil(registry.activate("1:2:2"))
    XCTAssertNil(registry.begin("1:2:2"))
    XCTAssertNotNil(next)
  }

  func testUnityVisitMalformedIdentityCannotReplaceCurrent() {
    let registry = UnityVisitRegistry()
    let current = registry.begin("2:3:4")!
    XCTAssertNil(registry.begin("bad-entry"))
    XCTAssertNil(registry.begin("0:4:5"))
    XCTAssertNil(registry.begin("2:4:3"))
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
