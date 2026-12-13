import Flutter
import Foundation
import CoreFoundation
import CryptoKit
import UIKit

@_cdecl("onUnityMessage")
public func onUnityMessage(_ jsonPointer: UnsafePointer<CChar>?) {
  // C 入口埋点：如果 Unity HybridCLR DllImport 真的调到了这里，syslog 会有这行；
  // 完全没有就证明 Unity 端 DllImport("__Internal") 根本没找到符号。
  "[onUnityMessage_C_ENTRY] called".withCString { OmaoDiagLog($0) }
  guard let jsonPointer else { return }
  UnityChannelBridge.dispatchUnityMessage(String(cString: jsonPointer))
}

/// Main-queue-only entry state. The watermark prevents a retired operation
/// from being reissued without keeping an unbounded set of old identities.
final class UnityVisitRegistry {
  struct Visit: Equatable { let entryOperationId: String; let token: Int64 }
  struct Snapshot { let incarnation: String; let revision: Int64; let status: String }
  final class TerminalRecord {
    let visit: Visit
    let notificationRequested: Bool
    let reason: String
    var notification = "unknown"
    var hostState = "unknown"
    var complete = false
    init(_ visit: Visit, _ notify: Bool, _ reason: String) { self.visit = visit; notificationRequested = notify; self.reason = reason }
  }
  final class DispatchRecord {
    let visit: Visit
    let generation: Int64
    let sequence: Int64
    let digest: String
    var status = "in_progress"
    init(_ visit: Visit, _ generation: Int64, _ sequence: Int64, _ digest: String) {
      self.visit = visit; self.generation = generation; self.sequence = sequence; self.digest = digest
    }
  }
  enum Cancellation { case none, pending, active }
  enum SceneGate: String { case registered, stale, notRegistered, invalidHost, invalidGeneration }
  private let incarnation = UUID().uuidString
  private var revision: Int64 = 0
  private var nextToken: Int64 = 0
  private var latestEntryGeneration: Int64 = 0
  private var sceneVisit: Visit?
  private var latestSceneGeneration: Int64 = 0
  private var protectedStoryVisit: Visit?
  private var dispatchVisit: Visit?
  private var dispatchHighWatermark: Int64 = 0
  private(set) var pending: Visit?
  private(set) var active: Visit?
  private(set) var returning: Visit?
  private var windowState = "unknown"
  private var terminals: [String: TerminalRecord] = [:]
  private var dispatches: [String: DispatchRecord] = [:]
  private var resultOrder: [String] = []
  private var dispatchInFlight: DispatchRecord?
  var completedResultCount: Int { resultOrder.count }
  func terminal(_ entry: String) -> TerminalRecord? { terminals[entry] }
  private func retainResult(_ key: String) {
    resultOrder.append(key)
    while resultOrder.count > 32 {
      let evicted = resultOrder.removeFirst()
      let identity = String(evicted.dropFirst(2))
      if evicted.hasPrefix("t:") { terminals.removeValue(forKey: identity) }
      else { dispatches.removeValue(forKey: identity) }
    }
  }
  func advanceStoryScene(_ entry: String, token: Int64, incarnation expected: String, generation: Int64) -> SceneGate {
    guard generation > 0 else { return .invalidGeneration }
    guard expected == incarnation,
      let visit = [active, pending].compactMap({ $0 }).first(where: { $0.entryOperationId == entry && $0.token == token })
      else { return .invalidHost }
    if sceneVisit != visit { sceneVisit = visit; latestSceneGeneration = 0 }
    guard generation >= latestSceneGeneration else { return .stale }
    latestSceneGeneration = generation
    protectedStoryVisit = visit
    return .registered
  }
  func storyCatalogGate(_ entry: String, token: Int64, incarnation expected: String) -> SceneGate {
    guard expected == incarnation, let visit = active, visit.entryOperationId == entry,
      visit.token == token, terminals[entry] == nil else { return .invalidHost }
    protectedStoryVisit = visit
    return .registered
  }
  func requiresProtectedStoryData(_ token: Int64) -> Bool {
    guard let visit = active else { return false }
    return visit.token == token && protectedStoryVisit == visit
  }
  func storySceneGate(_ entry: String, token: Int64, incarnation expected: String, generation: Int64) -> SceneGate {
    guard generation > 0 else { return .invalidGeneration }
    guard expected == incarnation, let visit = active,
      visit.entryOperationId == entry, visit.token == token else { return .invalidHost }
    guard terminals[entry] == nil else { return .invalidHost }
    guard sceneVisit == visit, generation <= latestSceneGeneration else { return .notRegistered }
    return generation < latestSceneGeneration ? .stale : .registered
  }
  func claimStoryDispatch(_ entry: String, token: Int64, sequence: Int64) -> Bool {
    guard let visit = active, visit.entryOperationId == entry, visit.token == token, sequence > 0 else { return false }
    if dispatchVisit != visit { dispatchVisit = visit; dispatchHighWatermark = 0 }
    guard sequence > dispatchHighWatermark else { return false }
    dispatchHighWatermark = sequence
    return true
  }
  func startStoryDispatch(_ entry: String, token: Int64, generation: Int64, sequence: Int64, digest: String) -> String {
    guard let visit = active, visit.entryOperationId == entry, visit.token == token, sequence > 0 else { return "invalid_host" }
    guard terminals[entry] == nil else { return "invalid_host" }
    let key = "\(entry):\(sequence)"
    let inFlight = dispatchInFlight.flatMap { $0.visit == visit && $0.sequence == sequence ? $0 : nil }
    if let known = inFlight ?? dispatches[key] {
      guard known.visit == visit, known.generation == generation, known.digest == digest else { return "identity_conflict" }
      return known.status
    }
    if dispatchVisit == visit && sequence <= dispatchHighWatermark { return "retired_unknown" }
    if dispatchInFlight != nil { return "busy" }
    guard claimStoryDispatch(entry, token: token, sequence: sequence) else { return "retired_unknown" }
    dispatchInFlight = DispatchRecord(visit, generation, sequence, digest)
    return "started"
  }
  func finishStoryDispatch(_ status: String) {
    guard let record = dispatchInFlight else { return }
    dispatchInFlight = nil
    record.status = status
    let key = "\(record.visit.entryOperationId):\(record.sequence)"
    dispatches[key] = record
    retainResult("d:\(key)")
  }
  func startTerminal(_ entry: String, token: Int64?, notify: Bool, reason: String = "unknown") -> TerminalRecord? {
    if let existing = terminals[entry] {
      return token == nil || token == existing.visit.token ? existing : nil
    }
    guard let visit = [active, pending, returning].compactMap({ $0 }).first(where: { $0.entryOperationId == entry }),
          token == nil || token == visit.token else { return nil }
    let record = TerminalRecord(visit, notify, reason)
    terminals[entry] = record
    return record
  }
  func completeTerminal(_ record: TerminalRecord) {
    guard !record.complete else { return }
    record.complete = true
    retainResult("t:\(record.visit.entryOperationId)")
  }
  private func changed() { precondition(revision < Int64.max); revision += 1 }

  func snapshot() -> Snapshot {
    let status: String
    if returning != nil { status = "returning" }
    else if pending != nil || active != nil || windowState == "unity" { status = "occupied" }
    else if windowState == "flutter" { status = "idle" }
    else { status = "unknown" }
    return Snapshot(incarnation: incarnation, revision: revision, status: status)
  }

  private func generation(_ entry: String) -> Int64? {
    let parts = entry.split(separator: ":", omittingEmptySubsequences: false)
    guard parts.count == 3, let session = Int64(parts[0]), session > 0,
      let visit = Int64(parts[1]), visit > 0,
      let generation = Int64(parts[2]), generation > 0 else { return nil }
    return generation
  }

  func begin(_ entry: String, incarnation expected: String, revision expectedRevision: Int64) -> Visit? {
    guard let generation = generation(entry), expected == incarnation else { return nil }
    if let pending, pending.entryOperationId == entry { return pending }
    if let active, active.entryOperationId == entry { return active }
    guard expectedRevision == revision, snapshot().status == "idle",
          generation > latestEntryGeneration, nextToken < Int64.max else { return nil }
    latestEntryGeneration = generation
    nextToken += 1
    let visit = Visit(entryOperationId: entry, token: nextToken)
    pending = visit
    changed()
    return visit
  }

  func activate(_ entry: String) -> Visit? {
    if let active, active.entryOperationId == entry { return active }
    guard active == nil, returning == nil, let next = pending,
          next.entryOperationId == entry else { return nil }
    pending = nil; active = next; windowState = "unknown"; changed()
    return next
  }

  func cancel(_ entry: String) -> Cancellation {
    guard let generation = generation(entry) else { return .none }
    if generation > latestEntryGeneration { latestEntryGeneration = generation; changed() }
    if pending?.entryOperationId == entry { pending = nil; changed(); return .pending }
    if active?.entryOperationId == entry {
      returning = active; active = nil; windowState = "unknown"; changed(); return .active
    }
    return .none
  }

  // The caller publishes observed UIKit window/lifecycle facts, never a show return value.
  func observeWindow(_ state: String) {
    if windowState != state { windowState = state; changed() }
    if returning != nil && state == "flutter" { returning = nil; changed() }
  }
  func clearActive() { if let active { _ = cancel(active.entryOperationId) } }
  func clear() {
    if let active { _ = cancel(active.entryOperationId) }
    if pending != nil { pending = nil; changed() }
    if returning == nil { observeWindow("unknown") }
  }
}

/// Main-queue-owned version gate with one in-flight and one latest pending state.
final class UnityAvailabilityState {
  final class Snapshot: Equatable {
    let hostVisitToken: Int64
    let revision: Int64
    let closedSyncGeneration: Int64
    let gateGeneration: Int64
    let canAcceptStart: Bool
    let enabled: Bool
    let bluetoothState: String
    let bluetoothToggle: String

    init(hostVisitToken: Int64, revision: Int64, closedSyncGeneration: Int64,
         gateGeneration: Int64, canAcceptStart: Bool, enabled: Bool,
         bluetoothState: String, bluetoothToggle: String) {
      self.hostVisitToken = hostVisitToken
      self.revision = revision
      self.closedSyncGeneration = closedSyncGeneration
      self.gateGeneration = gateGeneration
      self.canAcceptStart = canAcceptStart
      self.enabled = enabled
      self.bluetoothState = bluetoothState
      self.bluetoothToggle = bluetoothToggle
    }

    static func == (lhs: Snapshot, rhs: Snapshot) -> Bool {
      lhs.hostVisitToken == rhs.hostVisitToken && lhs.revision == rhs.revision &&
        lhs.closedSyncGeneration == rhs.closedSyncGeneration &&
        lhs.gateGeneration == rhs.gateGeneration && lhs.canAcceptStart == rhs.canAcceptStart &&
        lhs.enabled == rhs.enabled && lhs.bluetoothState == rhs.bluetoothState &&
        lhs.bluetoothToggle == rhs.bluetoothToggle
    }

    func copyForAttempt() -> Snapshot {
      Snapshot(hostVisitToken: hostVisitToken, revision: revision,
        closedSyncGeneration: closedSyncGeneration, gateGeneration: gateGeneration,
        canAcceptStart: canAcceptStart, enabled: enabled,
        bluetoothState: bluetoothState, bluetoothToggle: bluetoothToggle)
    }
  }

  enum Registration { case queued, stale, dropped, conflict }
  private var hostToken: Int64?
  private var latest: Snapshot?
  private var pending: Snapshot?
  private var inFlight: Snapshot?
  private var relayedRevision: Int64?
  private var closedRelayGeneration: Int64?
  private var closedRelayRevision: Int64?
  private let ingressLock = NSRecursiveLock()
  private var activeIngressToken: Int64?
  private var legacyIngress = false
  private var ingressSequence: Int64 = 0
  private var foreground = true
  private var requiresFreshClose = false
  private var suspendedCloseGeneration: Int64 = 0

  func suspendIngress() {
    ingressLock.lock(); defer { ingressLock.unlock() }
    guard foreground else { return }
    foreground = false
    requiresFreshClose = true
    suspendedCloseGeneration = latest?.closedSyncGeneration ?? 0
  }
  func resumeIngress() {
    ingressLock.lock(); defer { ingressLock.unlock() }
    foreground = true
  }
  func isSuspended() -> Bool {
    ingressLock.lock(); defer { ingressLock.unlock() }
    return !foreground
  }

  struct Ingress {
    let sequence: Int64
    let token: Int64?
    let gate: GateSnapshot?
    let legacy: Bool
    var evidence: [String: Any]? {
      guard let token else { return nil }
      return ["ingressSequence": sequence, "hostVisitToken": token,
        "gateGeneration": gate.map { $0.gateGeneration as Any } ?? NSNull(),
        "allowedAtIngress": gate?.allowed ?? false,
        "closedSyncGeneration": gate.map { $0.closedSyncGeneration as Any } ?? NSNull(),
        "relayedRevision": gate?.relayedRevision.map { $0 as Any } ?? NSNull()]
    }
  }

  func activateIngress(_ token: Int64) {
    ingressLock.lock(); defer { ingressLock.unlock() }
    activeIngressToken = hostToken == token ? token : nil
    legacyIngress = false
  }
  func activateLegacyIngress() {
    ingressLock.lock(); defer { ingressLock.unlock() }
    activeIngressToken = nil; legacyIngress = true
  }
  func closeIngress() {
    ingressLock.lock(); defer { ingressLock.unlock() }
    activeIngressToken = nil; legacyIngress = false
  }
  func captureIngress() -> Ingress {
    ingressLock.lock(); defer { ingressLock.unlock() }
    ingressSequence += 1
    let token = activeIngressToken
    return Ingress(sequence: ingressSequence, token: token,
      gate: token.flatMap { gateSnapshot($0) }, legacy: legacyIngress)
  }
  func captureAndEnqueue(_ enqueue: (Ingress) -> Void) {
    ingressLock.lock(); defer { ingressLock.unlock() }
    enqueue(captureIngress())
  }

  func ownsHost(_ token: Int64) -> Bool { hostToken == token }

  struct GateSnapshot {
    let hostVisitToken: Int64
    let gateGeneration: Int64
    let allowed: Bool
    let closedSyncGeneration: Int64
    let relayedRevision: Int64?
  }

  func begin(_ token: Int64) {
    ingressLock.lock(); defer { ingressLock.unlock() }
    hostToken = token
    activeIngressToken = nil
    legacyIngress = false
    latest = nil
    pending = nil
    relayedRevision = nil
    closedRelayGeneration = nil
    closedRelayRevision = nil
    requiresFreshClose = false
  }

  func end(_ token: Int64) {
    ingressLock.lock(); defer { ingressLock.unlock() }
    guard hostToken == token else { return }
    if activeIngressToken == token { activeIngressToken = nil }
    hostToken = nil
    latest = nil
    pending = nil
    relayedRevision = nil
    closedRelayGeneration = nil
    closedRelayRevision = nil
  }

  func register(_ snapshot: Snapshot, resync: Bool = false) -> Registration {
    ingressLock.lock(); defer { ingressLock.unlock() }
    guard snapshot.hostVisitToken == hostToken else { return .dropped }
    if let latest {
      if snapshot.revision < latest.revision { return .stale }
      if snapshot.revision > latest.revision &&
          (snapshot.closedSyncGeneration < latest.closedSyncGeneration ||
            snapshot.gateGeneration < latest.gateGeneration) { return .conflict }
      if snapshot.revision == latest.revision && snapshot != latest { return .conflict }
      if snapshot.revision == latest.revision {
        if inFlight == snapshot {
          if resync { pending = snapshot }
          return .queued
        }
        if pending == snapshot { return .queued }
        if relayedRevision == snapshot.revision && !resync { return .queued }
      }
    }
    latest = snapshot
    pending = snapshot
    return .queued
  }

  func takeNext() -> Snapshot? {
    guard inFlight == nil, let next = pending else { return nil }
    guard next.hostVisitToken == hostToken, latest == next else {
      pending = nil
      return nil
    }
    pending = nil
    let attempt = next.copyForAttempt()
    inFlight = attempt
    return attempt
  }

  func wasRelayed(_ snapshot: Snapshot) -> Bool {
    hostToken == snapshot.hostVisitToken && latest == snapshot &&
      relayedRevision == snapshot.revision
  }

  func gateSnapshot(_ token: Int64) -> GateSnapshot? {
    ingressLock.lock(); defer { ingressLock.unlock() }
    guard let state = latest, hostToken == token, state.hostVisitToken == token else { return nil }
    let proof = closedRelayGeneration == state.closedSyncGeneration ? closedRelayRevision : nil
    return GateSnapshot(hostVisitToken: token, gateGeneration: state.gateGeneration,
      allowed: foreground && !requiresFreshClose && state.canAcceptStart && proof != nil,
      closedSyncGeneration: state.closedSyncGeneration, relayedRevision: proof)
  }

  func complete(_ snapshot: Snapshot, success: Bool) {
    ingressLock.lock(); defer { ingressLock.unlock() }
    guard inFlight === snapshot else { return }
    inFlight = nil
    if success && !snapshot.enabled && hostToken == snapshot.hostVisitToken &&
        latest?.closedSyncGeneration == snapshot.closedSyncGeneration {
      closedRelayGeneration = snapshot.closedSyncGeneration
      closedRelayRevision = max(closedRelayRevision ?? snapshot.revision, snapshot.revision)
      if foreground && snapshot.closedSyncGeneration > suspendedCloseGeneration { requiresFreshClose = false }
    }
    guard hostToken == snapshot.hostVisitToken, latest == snapshot else { return }
    if success {
      relayedRevision = snapshot.revision
    } else if pending == nil {
      pending = snapshot
    }
  }
}

enum UnityAvailabilityRelay {
  static func send(enabled: Bool, state: String, toggle: String, relay: (String) -> Bool) -> Bool {
    let first = enabled ? state : toggle
    let second = enabled ? toggle : state
    return relay(first) && relay(second)
  }
}

enum UnityAvailabilityPump {
  struct Result {
    let snapshot: UnityAvailabilityState.Snapshot
    let success: Bool
  }

  static func run(
    state: UnityAvailabilityState, canRelay: Bool, relay: (String) -> Bool
  ) -> Result? {
    guard canRelay, let snapshot = state.takeNext() else { return nil }
    let success = UnityAvailabilityRelay.send(
      enabled: snapshot.enabled, state: snapshot.bluetoothState, toggle: snapshot.bluetoothToggle,
      relay: relay
    )
    state.complete(snapshot, success: success)
    return Result(snapshot: snapshot, success: success)
  }
}

enum UnityHostEvidence {
  static func presented(visitMatches: Bool, runtimeMatches: Bool, windowMatches: Bool,
                        windowVisibleAndKey: Bool, controllerAttached: Bool,
                        appActive: Bool) -> Bool {
    visitMatches && runtimeMatches && windowMatches && windowVisibleAndKey &&
      controllerAttached && appActive
  }
  static func canRelay(presented: Bool, runtimeReady: Bool, relayAttached: Bool) -> Bool {
    presented && runtimeReady && relayAttached
  }
}

enum UnityHostEventFactory {
  static func hostState(visit: UnityVisitRegistry.Visit, hostPresented: Bool,
                        canRelay: Bool, hostStateRevision: Int64) -> [String: Any] {
    ["type": "hostState", "entryOperationId": visit.entryOperationId,
     "hostVisitToken": visit.token, "hostPresented": hostPresented,
     "hostStateRevision": hostStateRevision, "canRelay": canRelay]
  }

  static func relayResult(
    visit: UnityVisitRegistry.Visit, snapshot: UnityAvailabilityState.Snapshot,
    attempt: Int64, success: Bool
  ) -> [String: Any] {
    ["type": success ? "relayCompleted" : "relayFailed", "entryOperationId": visit.entryOperationId,
     "hostVisitToken": snapshot.hostVisitToken, "availabilityRevision": snapshot.revision,
     "attemptId": attempt, "closedSyncGeneration": snapshot.closedSyncGeneration]
  }
}

@objcMembers
final class UnityFrameworkLifecycleListener: NSObject {
  @nonobjc private let onEnd: (Int64) -> Void
  private let generation: Int64

  @nonobjc init(generation: Int64, onEnd: @escaping (Int64) -> Void) {
    self.onEnd = onEnd
    self.generation = generation
    super.init()
  }

  func unityDidUnload(_ notification: Notification!) {
    onEnd(generation)
  }

  func unityDidQuit(_ notification: Notification!) {
    onEnd(generation)
  }
}

@objcMembers
final class UnityChannelBridge: NSObject {
  static let shared = UnityChannelBridge()

  private let nativeChannelName = "com.omao/native"
  private let unityChannelName = "com.omao/unity"

  private var nativeChannel: FlutterMethodChannel?
  private var unityChannel: FlutterMethodChannel?
  private var flutterWindow: UIWindow?
  private var unityFramework: AnyObject?
  @nonobjc private var lifecycleListener: UnityFrameworkLifecycleListener?
  private var frameworkGeneration: Int64 = 0

  private(set) var isUnityInitialized = false
  private(set) var isUnityVisible = false
  private(set) var isUnityBridgeReady = false
  private(set) var lastFlutterMessageJSON: String?
  private var pendingFlutterMessageJSONs: [String] = []
  private var fallbackFlushWorkItem: DispatchWorkItem?
  private var fallbackFlushAttempt = 0
  @nonobjc private let visitRegistry = UnityVisitRegistry()
  @nonobjc private let availability = UnityAvailabilityState()
  private var availabilityToken: Int64?
  private var availabilityAttempt: Int64 = 0
  private var hostStateRevision: Int64 = 0
  private var applicationActive = false
  private var presentedVisitToken: Int64?
  private var presentedFrameworkGeneration: Int64 = 0
  private weak var presentedWindow: UIWindow?
  @nonobjc private var windowObservers: [NSObjectProtocol] = []
  @nonobjc private var appInactiveObserver: NSObjectProtocol?
  @nonobjc private var appActiveObserver: NSObjectProtocol?
  @nonobjc private var admissionWindowObservers: [NSObjectProtocol] = []

  private override init() {}

  func setFlutterWindow(_ window: UIWindow?) {
    self.flutterWindow = window
  }

  func attach(to messenger: FlutterBinaryMessenger, window: UIWindow?) {
    self.flutterWindow = window
    applicationActive = UIApplication.shared.applicationState == .active
    if admissionWindowObservers.isEmpty {
      for name in [UIWindow.didBecomeKeyNotification, UIWindow.didResignKeyNotification,
                   UIWindow.didBecomeVisibleNotification, UIWindow.didBecomeHiddenNotification] {
        admissionWindowObservers.append(NotificationCenter.default.addObserver(
          forName: name, object: nil, queue: .main
        ) { [weak self] _ in self?.observeAdmissionWindow() })
      }
    }
    observeAdmissionWindow()
    if appInactiveObserver == nil {
      appInactiveObserver = NotificationCenter.default.addObserver(
        forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
      ) { [weak self] _ in
        guard let self else { return }
        self.availability.suspendIngress()
        self.pendingFlutterMessageJSONs.removeAll { self.isStoryBootstrapMessage($0) }
        self.applicationActive = false
        self.visitRegistry.observeWindow("unknown")
        self.emitHostState(forceUnavailable: true, lifecycle: "suspended")
      }
      appActiveObserver = NotificationCenter.default.addObserver(
        forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
      ) { [weak self] _ in
        self?.applicationActive = true
        self?.availability.resumeIngress()
        self?.observeAdmissionWindow()
        self?.emitHostState(lifecycle: "foreground")
        self?.pumpAvailability()
        self?.flushPendingFlutterMessages(reason: "app-active")
      }
    }
    nativeChannel = FlutterMethodChannel(name: nativeChannelName, binaryMessenger: messenger)
    unityChannel = FlutterMethodChannel(name: unityChannelName, binaryMessenger: messenger)

    nativeChannel?.setMethodCallHandler { [weak self] call, result in
      self?.handleNativeMethodCall(call, result: result)
    }
    unityChannel?.setMethodCallHandler { [weak self] call, result in
      self?.handleUnityMethodCall(call, result: result)
    }
    emitHostState()
    pumpAvailability()
  }

  func detach() {
    emitHostState(forceUnavailable: true)
    if let appInactiveObserver { NotificationCenter.default.removeObserver(appInactiveObserver) }
    if let appActiveObserver { NotificationCenter.default.removeObserver(appActiveObserver) }
    appInactiveObserver = nil
    appActiveObserver = nil
    windowObservers.forEach { NotificationCenter.default.removeObserver($0) }
    windowObservers.removeAll()
    presentedWindow = nil
    presentedVisitToken = nil
    nativeChannel?.setMethodCallHandler(nil)
    unityChannel?.setMethodCallHandler(nil)
    nativeChannel = nil
    unityChannel = nil
    flutterWindow = nil
    pendingFlutterMessageJSONs.removeAll()
    fallbackFlushWorkItem?.cancel()
    fallbackFlushWorkItem = nil
    fallbackFlushAttempt = 0
  }

  @objc static func dispatchUnityMessage(_ json: String) {
    shared.dispatchUnityMessage(json)
  }

  @nonobjc fileprivate func handleFrameworkEnd(generation: Int64) {
    if !Thread.isMainThread {
      DispatchQueue.main.async { [weak self] in self?.handleFrameworkEnd(generation: generation) }
      return
    }
    guard generation == frameworkGeneration else { return }
    availability.closeIngress()
    if let active = visitRegistry.active {
      unityChannel?.invokeMethod("onUnityHostEvent", arguments: ["type": "runtimeLost",
        "entryOperationId": active.entryOperationId, "hostVisitToken": active.token,
        "nativeIncarnation": visitRegistry.snapshot().incarnation])
    }
    emitHostState(forceUnavailable: true)
    if let active = visitRegistry.active { availability.end(active.token) }
    visitRegistry.clearActive()
    isUnityInitialized = false
    isUnityVisible = false
    isUnityBridgeReady = false
    pendingFlutterMessageJSONs.removeAll()
    fallbackFlushWorkItem?.cancel()
    fallbackFlushWorkItem = nil
    fallbackFlushAttempt = 0
    if let unityFramework, let lifecycleListener {
      OmaoUnityUnregisterFrameworkListener(unityFramework, lifecycleListener)
    }
    lifecycleListener = nil
    unityFramework = nil
    showFlutterWindow()
  }

  private func dispatchUnityMessage(_ json: String) {
    availability.captureAndEnqueue { ingress in
      DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      let type = self.messageType(from: json) ?? "<unknown>"
      let deviceMessage = type == "bluetoothToggle" || type == "bluetoothSignal" || type == "bluetoothSignalEnded"
      if deviceMessage && ingress.token == nil && !ingress.legacy { return }
      // 排查 Unity → Flutter 链路丢包用。走 OmaoDiagLog（os_log %{public}s）
      // 才不会被 profile/release 的 os_log redact 成 <private>。
      "[UnityChannelBridge] dispatch from Unity type=\(type) jsonLen=\(json.utf8.count)"
        .withCString { OmaoDiagLog($0) }
      if type == "unityReady" && (ingress.legacy || ingress.token == self.visitRegistry.active?.token && ingress.token != nil) {
        self.isUnityBridgeReady = true
        self.fallbackFlushAttempt = 0
        self.fallbackFlushWorkItem?.cancel()
        self.fallbackFlushWorkItem = nil
        self.flushPendingFlutterMessages(reason: "unityReady")
        self.emitHostState()
        self.pumpAvailability()
      }
      if type == "requestExit" && (ingress.legacy || ingress.token == self.visitRegistry.active?.token && ingress.token != nil) {
        self.availability.closeIngress()
        self.emitHostState(forceUnavailable: true)
        if let active = self.visitRegistry.active { self.availability.end(active.token) }
        self.visitRegistry.clearActive()
        self.showFlutterWindow(hideUnity: true)
        self.isUnityVisible = false
      }

      guard let channel = self.unityChannel else {
        // channel 为 nil = SceneDelegate detach 过 / 还没 attach。
        // 这里如果触发就说明 Flutter 侧根本没机会收到，下游再怎么对都没用。
        "[UnityChannelBridge] invokeMethod SKIP — unityChannel is nil type=\(type)"
          .withCString { OmaoDiagLog($0) }
        return
      }
      let method = ingress.evidence == nil ? "onUnityMessage" : "onUnityIngress"
      let arguments: Any
      if let evidence = ingress.evidence { arguments = ["json": json, "evidence": evidence] }
      else { arguments = json }
      channel.invokeMethod(method, arguments: arguments) { result in
        // FlutterResult 三种典型返回：
        //   - FlutterError                 → Flutter 侧 handler 抛错
        //   - FlutterMethodNotImplemented  → Flutter 侧没 setMethodCallHandler
        //   - 其它（含 nil）               → 成功送达
        if let error = result as? FlutterError {
          "[UnityChannelBridge] invokeMethod ERR type=\(type) code=\(error.code) msg=\(error.message ?? "<nil>")"
            .withCString { OmaoDiagLog($0) }
        } else if (result as AnyObject) === (FlutterMethodNotImplemented as AnyObject) {
          // FlutterMethodNotImplemented 是 Flutter 暴露的全局 NSObject 单例，
          // 用 `is`/`as?` 都不行，必须做引用相等比较。
          "[UnityChannelBridge] invokeMethod NOT_IMPLEMENTED type=\(type)"
            .withCString { OmaoDiagLog($0) }
        } else {
          "[UnityChannelBridge] invokeMethod OK type=\(type)"
            .withCString { OmaoDiagLog($0) }
        }
      }
    }
    }
  }

  func handleNativeMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      switch call.method {
      case "advanceStorySceneGeneration":
        guard let arguments = call.arguments as? [String: Any],
          let entry = arguments["entryOperationId"] as? String, !entry.isEmpty,
          let incarnation = arguments["nativeIncarnation"] as? String, !incarnation.isEmpty,
          let token = self.wireInteger(arguments["hostVisitToken"]),
          let generation = self.wireInteger(arguments["sceneGeneration"]) else {
          result(FlutterError(code: "invalid_arguments", message: "Invalid Story scene identity", details: nil))
          return
        }
        let status = self.visitRegistry.advanceStoryScene(entry, token: token,
          incarnation: incarnation, generation: generation)
        result(["entryOperationId": entry, "nativeIncarnation": incarnation,
          "hostVisitToken": token, "sceneGeneration": generation, "status": status.rawValue])
      case "finishUnityVisit":
        guard let arguments = call.arguments as? [String: Any],
              let entry = arguments["entryOperationId"] as? String,
              let incarnation = arguments["nativeIncarnation"] as? String,
              incarnation == self.visitRegistry.snapshot().incarnation else {
          result(FlutterError(code: "stale_incarnation", message: "Invalid Unity terminal identity", details: nil))
          return
        }
        let token = arguments["hostVisitToken"] as? Int64
        if let raw = arguments["hostVisitToken"], !(raw is NSNull), token == nil {
          result(FlutterError(code: "invalid_arguments", message: "Invalid host token", details: nil))
          return
        }
        let existing = self.visitRegistry.terminal(entry)
        guard let record = self.visitRegistry.startTerminal(entry, token: token,
                  notify: arguments["notifyUnity"] as? Bool == true,
                  reason: String((arguments["reason"] as? String ?? "unknown").prefix(64))) else {
          if token == nil && existing == nil { _ = self.visitRegistry.cancel(entry) }
          result(["notification": "stale", "hostState": "unknown"])
          return
        }
        if existing != nil && !record.complete {
          result(["notification": "unknown", "hostState": "unknown"])
          return
        }
        if existing == nil {
          let active = self.visitRegistry.active
          record.notification = "skipped"
          if record.notificationRequested, active == record.visit,
             self.hostPresented(for: record.visit), self.isUnityBridgeReady,
             OmaoUnityCanSendMessage(self.unityFramework), let framework = self.unityFramework {
            record.notification = OmaoUnityTrySendMessage(framework, "FlutterBridge", "OnFlutterMessage",
              "{\"type\":\"exitScene\",\"data\":{}}") ? "relayed" : "unknown"
          }
          switch self.visitRegistry.cancel(entry) {
          case .active:
            self.availability.closeIngress()
            self.emitHostState(forceUnavailable: true, visitOverride: active)
            self.availability.end(record.visit.token)
            self.showFlutterWindow(hideUnity: true)
            self.isUnityVisible = false
          case .pending: self.availability.end(record.visit.token)
          case .none: break
          }
          switch self.visitRegistry.snapshot().status {
          case "idle": record.hostState = "ended"
          case "returning": record.hostState = "returning"
          default: record.hostState = "unknown"
          }
          self.visitRegistry.completeTerminal(record)
        }
        result(["notification": record.notification, "hostState": record.hostState])
      case "queryUnityHostAdmission":
        let snapshot = self.visitRegistry.snapshot()
        result(["nativeIncarnation": snapshot.incarnation,
                "admissionRevision": snapshot.revision, "status": snapshot.status])
      case "beginUnityVisit":
        guard let arguments = call.arguments as? [String: Any],
              let entry = arguments["entryOperationId"] as? String,
              let incarnation = arguments["nativeIncarnation"] as? String, !incarnation.isEmpty,
              let revision = arguments["admissionRevision"] as? Int64, revision >= 0,
              !entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
          result(FlutterError(code: "invalid_arguments", message: "entryOperationId is required", details: nil))
          return
        }
        guard let visit = self.visitRegistry.begin(entry, incarnation: incarnation, revision: revision) else {
          result(FlutterError(code: "host_admission_rejected", message: "Unity host admission changed or entry is stale", details: nil))
          return
        }
        if self.availabilityToken != visit.token {
          self.availability.begin(visit.token)
          self.availabilityToken = visit.token
        }
        let presented = self.hostPresented(for: visit)
        let canRelay = UnityHostEvidence.canRelay(presented: presented,
          runtimeReady: self.isUnityBridgeReady, relayAttached: OmaoUnityCanSendMessage(self.unityFramework))
        result(["entryOperationId": entry, "hostVisitToken": visit.token,
                "hostPresented": presented, "hostStateRevision": self.hostStateRevision,
                "canRelay": canRelay])
      case "cancelUnityVisit":
        var arguments = call.arguments as? [String: Any] ?? [:]
        arguments["notifyUnity"] = false
        arguments["reason"] = "cancel"
        self.handleNativeMethodCall(FlutterMethodCall(methodName: "finishUnityVisit", arguments: arguments)) { value in
          if let error = value as? FlutterError { result(error) } else { result(nil) }
        }
      case "showUnityVisit":
        guard let arguments = call.arguments as? [String: Any],
              let incarnation = arguments["nativeIncarnation"] as? String,
              incarnation == self.visitRegistry.snapshot().incarnation,
              let entry = arguments["entryOperationId"] as? String else {
          result(FlutterError(code: "invalid_arguments", message: "entryOperationId is required", details: nil))
          return
        }
        let wasActive = self.visitRegistry.active?.entryOperationId == entry
        guard let activated = self.visitRegistry.activate(entry) else {
          result(FlutterError(code: "stale_entry", message: "Unity entry is no longer pending", details: nil))
          return
        }
        self.availability.activateIngress(activated.token)
        if !wasActive {
          self.pendingFlutterMessageJSONs.removeAll()
        }
        self.initUnityIfNeeded()
        self.observeUnityWindow(for: activated)
        self.emitHostState(forceUnavailable: true)
        if let unityFramework = self.unityFramework {
          OmaoUnityPause(unityFramework, false)
          OmaoUnityShowWindow(unityFramework)
        }
        self.isUnityVisible = true
        if self.presentedWindow == nil {
          self.observeUnityWindow(for: activated)
        }
        // UIKit's keyed-window notification or a later main-loop snapshot,
        // not the show call itself, establishes presentation evidence.
        let expectedGeneration = self.frameworkGeneration
        DispatchQueue.main.async { [weak self] in
          self?.publishWindowState(for: activated, generation: expectedGeneration)
        }
        self.pumpAvailability()
        self.scheduleFallbackFlush()
        self.flushPendingFlutterMessages(reason: "showUnityVisit")
        result(nil)
      case "switchToUnity":
        guard self.visitRegistry.snapshot().status == "idle" else {
          result(FlutterError(code: "host_admission_rejected", message: "Unity host is not idle", details: nil))
          return
        }
        self.visitRegistry.observeWindow("unity")
        self.availability.activateLegacyIngress()
        self.initUnityIfNeeded()
        if let unityFramework = self.unityFramework {
          OmaoUnityPause(unityFramework, false)
          OmaoUnityShowWindow(unityFramework)
        }
        self.isUnityVisible = true
        self.scheduleFallbackFlush()
        self.flushPendingFlutterMessages(reason: "switchToUnity")
        result(nil)
      case "switchToFlutter":
        self.availability.closeIngress()
        self.emitHostState(forceUnavailable: true)
        if let active = self.visitRegistry.active { self.availability.end(active.token) }
        self.visitRegistry.clearActive()
        self.showFlutterWindow(hideUnity: true)
        self.isUnityVisible = false
        result(nil)
      case "initUnityEngine":
        // Keep startup cheap and avoid Unity creating a blank key window before
        // the user actually enters story mode. Unity is loaded on switchToUnity.
        "[UnityChannelBridge] initUnityEngine ignored until switchToUnity"
          .withCString { OmaoDiagLog($0) }
        self.isUnityVisible = false
        result(nil)
      case "destroyUnityEngine":
        self.availability.closeIngress()
        self.emitHostState(forceUnavailable: true)
        if let token = self.availabilityToken { self.availability.end(token) }
        self.visitRegistry.clear()
        if let unityFramework = self.unityFramework {
          OmaoUnityUnloadApplication(unityFramework)
        }
        self.isUnityInitialized = false
        self.isUnityVisible = false
        self.isUnityBridgeReady = false
        self.pendingFlutterMessageJSONs.removeAll()
        self.fallbackFlushWorkItem?.cancel()
        self.fallbackFlushWorkItem = nil
        self.fallbackFlushAttempt = 0
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func handleUnityMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "relayStorySceneMessage":
      guard let args = call.arguments as? [String: Any] else {
        result(FlutterError(code: "invalid_arguments", message: "Invalid Story scene message", details: nil)); return
      }
      let scope = args["scope"] as? String ?? "scene"
      guard (scope == "scene" || scope == "catalog"),
        let entry = args["entryOperationId"] as? String, !entry.isEmpty,
        let incarnation = args["nativeIncarnation"] as? String, !incarnation.isEmpty,
        let token = wireInteger(args["hostVisitToken"]),
        let generation = wireInteger(args["sceneGeneration"]),
        (scope == "scene" ? generation > 0 : generation == 0),
        let sequence = wireInteger(args["dispatchSequence"]), sequence > 0,
        let operationId = args["dispatchOperationId"] as? String, operationId == "\(entry):\(sequence)",
        let json = makeJSONString(from: args["message"]),
        let message = args["message"] as? [String: Any],
        let type = message["type"] as? String,
        (scope == "scene" ? ["enterScene", "userProgress", "restoreUnlockProgress"] :
          ["userProgress", "restoreUnlockProgress"]).contains(type) else {
        result(FlutterError(code: "invalid_arguments", message: "Invalid Story scene message", details: nil))
        return
      }
      DispatchQueue.main.async { [weak self] in
        guard let self else { result(["status": "unknown"]); return }
        func reply(_ status: String) {
          result(["entryOperationId": entry, "nativeIncarnation": incarnation,
            "hostVisitToken": token, "sceneGeneration": generation, "scope": scope,
            "dispatchSequence": sequence, "dispatchOperationId": operationId, "status": status])
        }
        let gate = scope == "catalog" ? self.visitRegistry.storyCatalogGate(entry, token: token, incarnation: incarnation)
          : self.visitRegistry.storySceneGate(entry, token: token, incarnation: incarnation, generation: generation)
        guard gate == .registered else {
          let status: String
          switch gate {
          case .notRegistered: status = "not_registered"
          case .invalidHost: status = "invalid_host"
          case .invalidGeneration: status = "invalid_generation"
          default: status = gate.rawValue
          }
          reply(status); return
        }
        let digest = SHA256.hash(data: Data(json.utf8)).map { String(format: "%02x", $0) }.joined()
        let decision = self.visitRegistry.startStoryDispatch(entry, token: token,
          generation: generation, sequence: sequence, digest: digest)
        guard decision == "started" else { reply(decision); return }
        guard let visit = self.visitRegistry.active, self.hostPresented(for: visit),
          self.isUnityBridgeReady, let framework = self.unityFramework,
          OmaoUnityCanSendMessage(framework) else {
          self.visitRegistry.finishStoryDispatch("not_ready"); reply("not_ready"); return
        }
        let delivered = OmaoUnityTrySendMessage(framework, "FlutterBridge", "OnFlutterMessage", json)
        self.visitRegistry.finishStoryDispatch(delivered ? "relayed" : "unknown")
        reply(delivered ? "relayed" : "unknown")
      }
    case "submitUnityState":
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.submitUnityState(call.arguments, result: result)
      }
    case "sendToUnity":
      guard let json = makeJSONString(from: call.arguments) else {
        result(
          FlutterError(
            code: "invalid_arguments",
            message: "sendToUnity expects a JSON string or JSON-compatible map/list",
            details: nil
          )
        )
        return
      }

      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        if let visit = self.visitRegistry.active, self.visitRegistry.requiresProtectedStoryData(visit.token),
          self.isStoryBootstrapMessage(json) { result(nil); return }
        if self.availability.isSuspended() && self.isStoryBootstrapMessage(json) {
          result(nil); return
        }
        self.lastFlutterMessageJSON = json
        self.pendingFlutterMessageJSONs.append(json)
        if self.isUnityVisible && !self.isUnityBridgeReady {
          self.scheduleFallbackFlush()
        }
        self.flushPendingFlutterMessages(reason: "sendToUnity")
        result(nil)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  @nonobjc private func hostPresented(for visit: UnityVisitRegistry.Visit) -> Bool {
    guard let window = presentedWindow else { return false }
    return UnityHostEvidence.presented(
      visitMatches: visitRegistry.active == visit && presentedVisitToken == visit.token,
      runtimeMatches: presentedFrameworkGeneration == frameworkGeneration,
      windowMatches: (OmaoUnityGetWindow(unityFramework) as? UIWindow) === window,
      windowVisibleAndKey: !window.isHidden && window.isKeyWindow,
      controllerAttached: window.rootViewController?.viewIfLoaded?.window === window,
      appActive: applicationActive && UIApplication.shared.applicationState == .active
    )
  }

  @nonobjc private func observeUnityWindow(for visit: UnityVisitRegistry.Visit) {
    windowObservers.forEach { NotificationCenter.default.removeObserver($0) }
    windowObservers.removeAll()
    presentedVisitToken = visit.token
    presentedFrameworkGeneration = frameworkGeneration
    guard let window = OmaoUnityGetWindow(unityFramework) as? UIWindow else {
      presentedWindow = nil
      return
    }
    presentedWindow = window
    let generation = frameworkGeneration
    for name in [UIWindow.didBecomeKeyNotification, UIWindow.didResignKeyNotification,
                 UIWindow.didBecomeVisibleNotification, UIWindow.didBecomeHiddenNotification] {
      let observer = NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) {
        [weak self, weak window] notification in
        guard let self, let window, notification.object as? UIWindow === window else { return }
        self.publishWindowState(for: visit, generation: generation)
      }
      windowObservers.append(observer)
    }
  }

  @nonobjc private func publishWindowState(for visit: UnityVisitRegistry.Visit, generation: Int64) {
    guard visitRegistry.active == visit, generation == frameworkGeneration,
          presentedVisitToken == visit.token else { return }
    emitHostState()
    pumpAvailability()
    flushPendingFlutterMessages(reason: "window-lifecycle")
  }

  @nonobjc private func emitHostState(
    forceUnavailable: Bool = false,
    visitOverride: UnityVisitRegistry.Visit? = nil,
    lifecycle: String? = nil
  ) {
    guard let visit = visitOverride ?? visitRegistry.active else { return }
    let presented = !forceUnavailable && hostPresented(for: visit)
    let canRelay = UnityHostEvidence.canRelay(presented: presented,
      runtimeReady: isUnityBridgeReady, relayAttached: OmaoUnityCanSendMessage(unityFramework))
    hostStateRevision += 1
    var event = UnityHostEventFactory.hostState(
      visit: visit, hostPresented: presented, canRelay: canRelay, hostStateRevision: hostStateRevision)
    if let lifecycle { event["lifecycle"] = lifecycle }
    unityChannel?.invokeMethod("onUnityHostEvent", arguments: event)
  }

  private func submitUnityState(_ arguments: Any?, result: @escaping FlutterResult) {
    guard let args = arguments as? [String: Any],
          let token = wireInteger(args["hostVisitToken"]), token >= 0,
          let revision = wireInteger(args["availabilityRevision"]), revision >= 0,
          let attempt = wireInteger(args["attemptId"]), attempt >= 0,
          let closed = wireInteger(args["closedSyncGeneration"]), closed >= 0,
          let gate = wireInteger(args["gateGeneration"]), gate >= 0,
          let canStart = args["canAcceptStart"] as? Bool,
          args["resync"] == nil || args["resync"] is Bool,
          let stateMap = args["bluetoothState"] as? [String: Any],
          let stateData = stateMap["data"] as? [String: Any],
          stateData["connected"] is Bool,
          let toggleMap = args["bluetoothToggle"] as? [String: Any],
          let toggleData = toggleMap["data"] as? [String: Any],
          let enabled = toggleData["enabled"] as? Bool,
          let state = makeJSONString(from: args["bluetoothState"]),
          let toggle = makeJSONString(from: args["bluetoothToggle"]),
          messageType(from: state) == "bluetoothState",
          messageType(from: toggle) == "bluetoothToggle" else {
      result(FlutterError(code: "invalid_arguments", message: "Invalid Unity state envelope", details: nil))
      return
    }
    let snapshot = UnityAvailabilityState.Snapshot(
      hostVisitToken: token, revision: revision, closedSyncGeneration: closed,
      gateGeneration: gate, canAcceptStart: canStart,
      enabled: enabled,
      bluetoothState: state, bluetoothToggle: toggle
    )
    let resync = args["resync"] as? Bool ?? false
    let status = availability.register(snapshot, resync: resync)
    if status == .queued { availabilityAttempt = attempt }
    let wireStatus: String
    switch status {
    case .queued: wireStatus = "queued"
    case .stale: wireStatus = "stale"
    case .dropped: wireStatus = "dropped"
    case .conflict: wireStatus = "failed"
    }
    result(["hostVisitToken": token, "availabilityRevision": revision,
            "attemptId": attempt, "status": wireStatus])
    if status == .queued {
      if !resync, let visit = visitRegistry.active, visit.token == token,
         availability.wasRelayed(snapshot) {
        emitRelayResult(visit: visit, snapshot: snapshot, attempt: attempt, success: true)
      } else {
        pumpAvailability()
      }
    }
  }

  private func wireInteger(_ value: Any?) -> Int64? {
    guard let number = value as? NSNumber,
          CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
    let type = String(cString: number.objCType)
    guard ["c", "s", "i", "l", "q"].contains(type) else { return nil }
    return number.int64Value
  }

  private func pumpAvailability() {
    guard let visit = visitRegistry.active, availability.ownsHost(visit.token),
          hostPresented(for: visit), isUnityBridgeReady,
          UIApplication.shared.applicationState == .active,
          let framework = unityFramework, OmaoUnityCanSendMessage(framework) else { return }
    let attempt = availabilityAttempt
    guard let outcome = UnityAvailabilityPump.run(state: availability, canRelay: true, relay: { message in
      OmaoUnityTrySendMessage(framework, "FlutterBridge", "OnFlutterMessage", message)
    }) else { return }
    emitRelayResult(visit: visit, snapshot: outcome.snapshot, attempt: attempt, success: outcome.success)
    if outcome.success { DispatchQueue.main.async { [weak self] in self?.pumpAvailability() } }
  }

  @nonobjc private func emitRelayResult(
    visit: UnityVisitRegistry.Visit,
    snapshot: UnityAvailabilityState.Snapshot,
    attempt: Int64,
    success: Bool
  ) {
    unityChannel?.invokeMethod("onUnityHostEvent", arguments: UnityHostEventFactory.relayResult(
      visit: visit, snapshot: snapshot, attempt: attempt, success: success
    ))
  }

  private func initUnityIfNeeded(restoreFlutterWindowAfterInit: Bool = false) {
    if isUnityInitialized, unityFramework != nil {
      if restoreFlutterWindowAfterInit && !isUnityVisible {
        showFlutterWindow()
      }
      return
    }

    let wasUnityVisible = isUnityVisible
    let framework = loadUnityFramework()
    unityFramework = framework
    OmaoUnitySetDataBundleId(framework, nil)
    OmaoRegisterBridgeCallbacks()
    frameworkGeneration += 1
    let listener = UnityFrameworkLifecycleListener(generation: frameworkGeneration) { [weak self] generation in
      self?.handleFrameworkEnd(generation: generation)
    }
    lifecycleListener = listener
    OmaoUnityRegisterFrameworkListener(framework, listener)

    let argc = CommandLine.argc
    let argv = CommandLine.unsafeArgv
    OmaoUnityRunEmbedded(framework, argc, argv, nil)
    OmaoUnityPause(framework, false)
    isUnityInitialized = true
    isUnityBridgeReady = false

    if restoreFlutterWindowAfterInit && !wasUnityVisible {
      showFlutterWindow()
      isUnityVisible = false
    }
  }

  private func loadUnityFramework() -> AnyObject {
    if let unityFramework {
      return unityFramework
    }

    if let framework = OmaoUnityGetInstance() as AnyObject? {
      if !OmaoUnityHasAppController(framework) {
        OmaoUnitySetExecuteHeader(framework)
      }
      return framework
    }

    guard
      let frameworkPath = Bundle.main.path(
        forResource: "UnityFramework",
        ofType: "framework",
        inDirectory: "Frameworks"
      ),
      let bundle = Bundle(path: frameworkPath)
    else {
      fatalError("UnityFramework.framework not found")
    }

    if !bundle.isLoaded {
      bundle.load()
    }

    guard let framework = OmaoUnityGetInstance() as AnyObject? else {
      fatalError("UnityFramework instance not found")
    }

    if !OmaoUnityHasAppController(framework) {
      OmaoUnitySetExecuteHeader(framework)
    }
    return framework
  }

  private func showFlutterWindow(hideUnity: Bool = false) {
    if hideUnity, let unityFramework {
      "[UnityChannelBridge] hide Unity window before showing Flutter"
        .withCString { OmaoDiagLog($0) }
      OmaoUnityPause(unityFramework, true)
      OmaoUnityHideWindow(unityFramework)
    }

    if flutterWindow == nil {
      flutterWindow = UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .flatMap { $0.windows }
        .first { $0.rootViewController is FlutterViewController }
    }

    flutterWindow?.isHidden = false
    flutterWindow?.makeKeyAndVisible()
  }

  private func observeAdmissionWindow() {
    guard applicationActive, UIApplication.shared.applicationState == .active,
          let flutterWindow else { visitRegistry.observeWindow("unknown"); return }
    let returning = visitRegistry.returning
    let unityWindow = OmaoUnityGetWindow(unityFramework) as? UIWindow
    if let unityWindow, !unityWindow.isHidden && unityWindow.isKeyWindow {
      visitRegistry.observeWindow("unity")
    } else if !flutterWindow.isHidden && flutterWindow.isKeyWindow &&
                (unityFramework == nil || unityWindow?.isHidden == true) {
      visitRegistry.observeWindow("flutter")
    } else {
      visitRegistry.observeWindow("unknown")
    }
    if let returning, visitRegistry.returning == nil, visitRegistry.active == nil,
       visitRegistry.pending == nil, visitRegistry.snapshot().status == "idle" {
      unityChannel?.invokeMethod("onUnityHostEvent", arguments: ["type": "hostEnded",
        "entryOperationId": returning.entryOperationId, "hostVisitToken": returning.token,
        "nativeIncarnation": visitRegistry.snapshot().incarnation])
    }
  }

  private func makeJSONString(from arguments: Any?) -> String? {
    switch arguments {
    case let string as String:
      return string
    case let dictionary as [String: Any]:
      return serializeJSONObject(dictionary)
    case let array as [Any]:
      return serializeJSONObject(array)
    case let dictionary as [AnyHashable: Any]:
      var normalized: [String: Any] = [:]
      dictionary.forEach { key, value in
        normalized[String(describing: key)] = value
      }
      return serializeJSONObject(normalized)
    default:
      return nil
    }
  }

  private func serializeJSONObject(_ object: Any) -> String? {
    guard JSONSerialization.isValidJSONObject(object) else {
      return nil
    }

    do {
      let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
      return String(data: data, encoding: .utf8)
    } catch {
      return nil
    }
  }

  private func flushPendingFlutterMessages(
    reason: String,
    force: Bool = false,
    clearAfterSend: Bool = true
  ) {
    if let visit = visitRegistry.active, !hostPresented(for: visit) { return }
    guard isUnityVisible else {
      "[UnityChannelBridge] defer flush reason=\(reason) visible=false pending=\(pendingFlutterMessageJSONs.count)"
        .withCString { OmaoDiagLog($0) }
      return
    }

    guard force || isUnityBridgeReady else {
      "[UnityChannelBridge] defer flush reason=\(reason) ready=false pending=\(pendingFlutterMessageJSONs.count)"
        .withCString { OmaoDiagLog($0) }
      return
    }

    guard !pendingFlutterMessageJSONs.isEmpty else {
      return
    }

    let messages = pendingFlutterMessageJSONs
    if clearAfterSend {
      pendingFlutterMessageJSONs.removeAll()
    }

    "[UnityChannelBridge] flush pending messages reason=\(reason) count=\(messages.count) force=\(force) clear=\(clearAfterSend)"
      .withCString { OmaoDiagLog($0) }
    for json in messages {
      if let visit = visitRegistry.active, visitRegistry.requiresProtectedStoryData(visit.token),
         isStoryBootstrapMessage(json) { continue }
      guard let unityFramework else { continue }
      OmaoUnitySendMessage(
        unityFramework,
        "FlutterBridge",
        "OnFlutterMessage",
        json
      )
    }
  }

  private func scheduleFallbackFlush() {
    fallbackFlushWorkItem?.cancel()

    let workItem = DispatchWorkItem { [weak self] in
      guard let self, self.isUnityVisible, !self.pendingFlutterMessageJSONs.isEmpty else {
        return
      }

      "[UnityChannelBridge] waiting for unityReady pending=\(self.pendingFlutterMessageJSONs.count) attempt=\(self.fallbackFlushAttempt)"
        .withCString { OmaoDiagLog($0) }
      if !self.isUnityBridgeReady && self.fallbackFlushAttempt < 8 {
        self.scheduleFallbackFlush()
      } else {
        self.flushPendingFlutterMessages(reason: "fallback")
      }
    }
    fallbackFlushWorkItem = workItem
    fallbackFlushAttempt += 1
    let delay = fallbackFlushAttempt == 1 ? 2.0 : 1.5
    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
  }

  private func messageType(from json: String) -> String? {
    guard let data = json.data(using: .utf8) else {
      return nil
    }
    guard
      let object = try? JSONSerialization.jsonObject(with: data),
      let dictionary = object as? [String: Any]
    else {
      return nil
    }
    return dictionary["type"] as? String
  }

  private func isStoryBootstrapMessage(_ json: String) -> Bool {
    guard let type = messageType(from: json) else { return false }
    return ["enterScene", "userProgress", "restoreUnlockProgress"].contains(type)
  }
}
