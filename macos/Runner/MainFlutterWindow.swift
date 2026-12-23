import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // Free disk space, checked before a download starts. "Important usage"
    // also counts space the system frees up on demand (purgeable caches).
    let storageChannel = FlutterMethodChannel(
      name: "jellyflix/storage",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    storageChannel.setMethodCallHandler { call, result in
      guard call.method == "getFreeDiskSpace" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let path =
        (call.arguments as? [String: Any])?["path"] as? String ?? NSHomeDirectory()
      do {
        let values = try URL(fileURLWithPath: path).resourceValues(
          forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        result(values.volumeAvailableCapacityForImportantUsage)
      } catch {
        result(
          FlutterError(code: "unavailable", message: error.localizedDescription, details: nil))
      }
    }

    super.awakeFromNib()
  }
}
