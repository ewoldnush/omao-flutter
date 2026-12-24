import Flutter
import UIKit

final class OmaoFlutterViewController: FlutterViewController {
  @objc(createTouchRateCorrectionVSyncClientIfNeeded)
  func createTouchRateCorrectionVSyncClientIfNeeded() {
    // Flutter 3.41 can create this ProMotion touch-rate helper before
    // platformTaskRunner is ready on iOS 26. The helper only affects high
    // refresh-rate touch delivery; skipping it avoids a startup SIGSEGV.
  }
}

class SceneDelegate: FlutterSceneDelegate {
  private let flutterEngine = FlutterEngine(name: "omao flutter engine")

  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    guard let windowScene = scene as? UIWindowScene else {
      return
    }

    window = UIWindow(windowScene: windowScene)
    flutterEngine.run()
    GeneratedPluginRegistrant.register(with: flutterEngine)
    registerSceneLifeCycle(with: flutterEngine)

    let controller = OmaoFlutterViewController(engine: flutterEngine, nibName: nil, bundle: nil)
    window?.rootViewController = controller
    window?.makeKeyAndVisible()

    let messenger = flutterEngine.binaryMessenger
    UnityChannelBridge.shared.attach(to: messenger, window: window)
    MediaExtractionBridge.shared.attach(to: messenger)
    ImportSpaceBridge.shared.attach(to: messenger)
    AudioArtworkBridge.shared.attach(to: messenger)
    AudioMetadataBridge.shared.attach(to: messenger)
    TextTranslationBridge.shared.setRootViewController(controller)
    TextTranslationBridge.shared.attach(to: messenger)
    AudioAnalysisBridge.shared.attach(to: messenger)

    super.scene(scene, willConnectTo: session, options: connectionOptions)
  }

  override func sceneDidDisconnect(_ scene: UIScene) {
    AudioAnalysisBridge.shared.detach()
    TextTranslationBridge.shared.detach()
    AudioMetadataBridge.shared.detach()
    AudioArtworkBridge.shared.detach()
    MediaExtractionBridge.shared.detach()
    ImportSpaceBridge.shared.detach()
    UnityChannelBridge.shared.detach()
    super.sceneDidDisconnect(scene)
  }
}
