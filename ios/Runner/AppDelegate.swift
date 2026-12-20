import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let channelName = "reeder/incoming_share"
  private let groupName = "group.com.reeder.reeder"
  private var channel: FlutterMethodChannel?
  private var pendingAction: [String: String]?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if let shortcut = launchOptions?[.shortcutItem] as? UIApplicationShortcutItem,
       shortcut.type == "com.reeder.reeder.openLater" {
      pendingAction = ["kind": "openLater"]
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "IncomingShare") {
      channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
      channel?.setMethodCallHandler { [weak self] call, result in
        guard let self else { return }
        if call.method == "getInitial" {
          result(self.takePendingAction())
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
    }
  }

  override func application(
    _ application: UIApplication,
    performActionFor shortcutItem: UIApplicationShortcutItem,
    completionHandler: @escaping (Bool) -> Void
  ) {
    guard shortcutItem.type == "com.reeder.reeder.openLater" else {
      completionHandler(false)
      return
    }
    sendOrStore(["kind": "openLater"])
    completionHandler(true)
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    guard url.scheme == "reeder" else { return false }
    sendOrStore(["kind": "openLater"])
    return true
  }

  private func sendOrStore(_ action: [String: String]) {
    if let channel {
      channel.invokeMethod(action["kind"] == "share" ? "share" : "openLater", arguments: action)
    } else {
      pendingAction = action
    }
  }

  private func takePendingAction() -> [String: String]? {
    if let pendingAction {
      self.pendingAction = nil
      return pendingAction
    }
    let defaults = UserDefaults(suiteName: groupName)
    let value = defaults?.dictionary(forKey: "pendingIncomingShare") as? [String: String]
    defaults?.removeObject(forKey: "pendingIncomingShare")
    return value
  }
}
