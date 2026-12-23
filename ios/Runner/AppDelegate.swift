import UIKit
import Flutter

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "JellyflixStorage") {
      let channel = FlutterMethodChannel(
        name: "jellyflix/storage", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler(handleStorageCall)
    }
  }
}

/// Free disk space, checked before a download starts. "Important usage" also
/// counts space iOS frees up on demand (purgeable caches).
private func handleStorageCall(call: FlutterMethodCall, result: @escaping FlutterResult) {
  guard call.method == "getFreeDiskSpace" else {
    result(FlutterMethodNotImplemented)
    return
  }
  let path = (call.arguments as? [String: Any])?["path"] as? String ?? NSHomeDirectory()
  do {
    let values = try URL(fileURLWithPath: path).resourceValues(
      forKeys: [.volumeAvailableCapacityForImportantUsageKey])
    result(values.volumeAvailableCapacityForImportantUsage)
  } catch {
    result(FlutterError(code: "unavailable", message: error.localizedDescription, details: nil))
  }
}
