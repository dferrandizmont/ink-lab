import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  // Held for the life of the app: the channel handler dies with this object.
  private var onDeviceAi: OnDeviceAiChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "InkLabOnDeviceAi") {
      onDeviceAi = OnDeviceAiChannel(messenger: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "InkLabPageTryDraft") {
      let channel = FlutterMethodChannel(
        name: "ink_lab/page_try_draft", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        Self.handlePageTryDraftBackup(call, result: result)
      }
    }
  }

  static func handlePageTryDraftBackup(
    _ call: FlutterMethodCall,
    supportDirectory: () throws -> URL = {
      try FileManager.default.url(
        for: .applicationSupportDirectory, in: .userDomainMask,
        appropriateFor: nil, create: false)
    },
    result: FlutterResult
  ) {
    guard call.method == "excludeFromBackup" else {
      result(FlutterMethodNotImplemented)
      return
    }
    do {
      var directory = try supportDirectory().appendingPathComponent("page_try", isDirectory: true)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try directory.setResourceValues(values)
      result(nil)
    } catch {
      result(FlutterError(code: "backup_exclusion_failed", message: nil, details: nil))
    }
  }
}
