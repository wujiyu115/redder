import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let channelName = "reeder/incoming_share"
  private let groupName = "group.com.reeder.reeder"
  private var channel: FlutterMethodChannel?
  private var pendingAction: [String: String]?
  private let unreadShortcutCountKey = "shortcutUnreadCount"
  private let shortcutKinds = [
    "com.reeder.reeder.openLater": "openLater",
    "com.reeder.reeder.openContinueReading": "openContinueReading",
    "com.reeder.reeder.openUnread": "openUnread",
  ]

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if let shortcut = launchOptions?[.shortcutItem] as? UIApplicationShortcutItem,
       let kind = shortcutKinds[shortcut.type] {
      pendingAction = ["kind": kind]
    }
    if let count = UserDefaults.standard.object(forKey: unreadShortcutCountKey) as? Int {
      applyShortcuts(unreadCount: count)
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
        } else if call.method == "updateShortcuts" {
          let arguments = call.arguments as? [String: Any]
          let count = max(0, arguments?["unreadCount"] as? Int ?? 0)
          UserDefaults.standard.set(count, forKey: self.unreadShortcutCountKey)
          self.applyShortcuts(unreadCount: count)
          result(nil)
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
    guard let kind = shortcutKinds[shortcutItem.type] else {
      completionHandler(false)
      return
    }
    sendOrStore(["kind": kind])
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
      channel.invokeMethod(action["kind"] ?? "openLater", arguments: action)
    } else {
      pendingAction = action
    }
  }

  private func applyShortcuts(unreadCount: Int) {
    UIApplication.shared.shortcutItems = [
      UIApplicationShortcutItem(
        type: "com.reeder.reeder.openLater",
        localizedTitle: "Later",
        localizedSubtitle: nil,
        icon: UIApplicationShortcutIcon(type: .bookmark),
        userInfo: nil),
      UIApplicationShortcutItem(
        type: "com.reeder.reeder.openContinueReading",
        localizedTitle: "Continue Reading",
        localizedSubtitle: nil,
        icon: UIApplicationShortcutIcon(type: .play),
        userInfo: nil),
      UIApplicationShortcutItem(
        type: "com.reeder.reeder.openUnread",
        localizedTitle: "Unread (\(unreadCount))",
        localizedSubtitle: nil,
        icon: UIApplicationShortcutIcon(type: .mail),
        userInfo: nil),
    ]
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
