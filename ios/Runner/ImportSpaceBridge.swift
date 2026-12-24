import Flutter
import Foundation

/// Capacity observation only; allocation and cleanup remain in Dart services.
final class ImportSpaceBridge {
  static let shared = ImportSpaceBridge()
  private var channel: FlutterMethodChannel?

  func attach(to messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "com.omao/import_space", binaryMessenger: messenger)
    self.channel = channel
    channel.setMethodCallHandler { call, result in
      guard call.method == "observeDirectory" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let args = call.arguments as? [String: Any],
            let path = args["path"] as? String, !path.isEmpty else {
        result(FlutterError(code: "spaceUnavailable", message: "Invalid directory", details: nil))
        return
      }
      do {
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
          throw NSError(domain: "ImportSpace", code: 1)
        }
        let item = try FileManager.default.attributesOfItem(atPath: url.path)
        let filesystem = try FileManager.default.attributesOfFileSystem(forPath: url.path)
        guard let device = item[.systemNumber] as? NSNumber,
              let free = filesystem[.systemFreeSize] as? NSNumber,
              free.int64Value >= 0 else {
          throw NSError(domain: "ImportSpace", code: 2)
        }
        result(["volumeKey": "ios:\(device.stringValue)", "availableBytes": free.int64Value])
      } catch {
        result(FlutterError(code: "spaceUnavailable", message: "Cannot verify directory capacity", details: nil))
      }
    }
  }

  func detach() {
    channel?.setMethodCallHandler(nil)
    channel = nil
  }
}
