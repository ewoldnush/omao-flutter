import Flutter
import Foundation
import UIKit

@_cdecl("onUnityMessage")
public func onUnityMessage(_ jsonPointer: UnsafePointer<CChar>?) {
  // C 入口埋点：如果 Unity HybridCLR DllImport 真的调到了这里，syslog 会有这行；
  // 完全没有就证明 Unity 端 DllImport("__Internal") 根本没找到符号。
  "[onUnityMessage_C_ENTRY] called".withCString { OmaoDiagLog($0) }
  guard let jsonPointer else { return }
  UnityChannelBridge.dispatchUnityMessage(String(cString: jsonPointer))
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

  private(set) var isUnityInitialized = false
  private(set) var isUnityVisible = false
  private(set) var isUnityBridgeReady = false
  private(set) var lastFlutterMessageJSON: String?
  private var pendingFlutterMessageJSONs: [String] = []
  private var fallbackFlushWorkItem: DispatchWorkItem?
  private var fallbackFlushAttempt = 0

  private override init() {}

  func setFlutterWindow(_ window: UIWindow?) {
    self.flutterWindow = window
  }

  func attach(to messenger: FlutterBinaryMessenger, window: UIWindow?) {
    self.flutterWindow = window
    nativeChannel = FlutterMethodChannel(name: nativeChannelName, binaryMessenger: messenger)
    unityChannel = FlutterMethodChannel(name: unityChannelName, binaryMessenger: messenger)

    nativeChannel?.setMethodCallHandler { [weak self] call, result in
      self?.handleNativeMethodCall(call, result: result)
    }
    unityChannel?.setMethodCallHandler { [weak self] call, result in
      self?.handleUnityMethodCall(call, result: result)
    }
  }

  func detach() {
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

  func unityDidUnload(_ notification: Notification!) {
    isUnityInitialized = false
    isUnityVisible = false
    isUnityBridgeReady = false
    pendingFlutterMessageJSONs.removeAll()
    fallbackFlushWorkItem?.cancel()
    fallbackFlushWorkItem = nil
    fallbackFlushAttempt = 0
    if let unityFramework {
      OmaoUnityUnregisterFrameworkListener(unityFramework, self)
    }
    unityFramework = nil
    showFlutterWindow()
  }

  func unityDidQuit(_ notification: Notification!) {
    isUnityInitialized = false
    isUnityVisible = false
    isUnityBridgeReady = false
    pendingFlutterMessageJSONs.removeAll()
    fallbackFlushWorkItem?.cancel()
    fallbackFlushWorkItem = nil
    fallbackFlushAttempt = 0
    if let unityFramework {
      OmaoUnityUnregisterFrameworkListener(unityFramework, self)
    }
    unityFramework = nil
    showFlutterWindow()
  }

  private func dispatchUnityMessage(_ json: String) {
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      let type = self.messageType(from: json) ?? "<unknown>"
      // 排查 Unity → Flutter 链路丢包用。走 OmaoDiagLog（os_log %{public}s）
      // 才不会被 profile/release 的 os_log redact 成 <private>。
      "[UnityChannelBridge] dispatch from Unity type=\(type) jsonLen=\(json.utf8.count)"
        .withCString { OmaoDiagLog($0) }
      if type == "unityReady" {
        self.isUnityBridgeReady = true
        self.fallbackFlushAttempt = 0
        self.fallbackFlushWorkItem?.cancel()
        self.fallbackFlushWorkItem = nil
        self.flushPendingFlutterMessages(reason: "unityReady")
      }
      if type == "requestExit" {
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
      channel.invokeMethod("onUnityMessage", arguments: json) { result in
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

  private func handleNativeMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      switch call.method {
      case "switchToUnity":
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
    OmaoUnityRegisterFrameworkListener(framework, self)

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
      let data = try JSONSerialization.data(withJSONObject: object)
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
}
