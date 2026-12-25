import Flutter
import UIKit
import WidgetKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
                      options connectionOptions: UIScene.ConnectionOptions) {
    let delegate = UIApplication.shared.delegate as? AppDelegate
    if let item = connectionOptions.shortcutItem {
      delegate?.handleShortcut(item)
    } else if let url = connectionOptions.urlContexts.first?.url {
      delegate?.handleURL(url)
    }
    super.scene(scene, willConnectTo: session, options: connectionOptions)
  }

  override func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
    let delegate = UIApplication.shared.delegate as? AppDelegate
    let unhandled = contexts.filter { delegate?.handleURL($0.url) != true }
    if !unhandled.isEmpty { super.scene(scene, openURLContexts: unhandled) }
  }

  override func windowScene(_ windowScene: UIWindowScene,
                            performActionFor shortcutItem: UIApplicationShortcutItem,
                            completionHandler: @escaping (Bool) -> Void) {
    guard let delegate = UIApplication.shared.delegate as? AppDelegate else {
      completionHandler(false)
      return
    }
    delegate.application(UIApplication.shared, performActionFor: shortcutItem,
                         completionHandler: completionHandler)
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let channelName = "reeder/incoming_share"
  private var incomingShareReady = false
  private var channel: FlutterMethodChannel?
  private var iconChannel: FlutterMethodChannel?
  private var pendingAction: [String: String]?
  private let iconChannelName = "reeder/app_icon"
  private let alternateIconNames = [
    "sunset": "AppIconSunset",
    "forest": "AppIconForest",
  ]

  @discardableResult
  fileprivate func handleShortcut(_ item: UIApplicationShortcutItem) -> Bool {
    guard let action = ReadingAction.allCases.first(where: { $0.shortcutType == item.type }) else {
      return false
    }
    sendOrStore(["kind": action.rawValue])
    return true
  }

  @discardableResult
  fileprivate func handleURL(_ url: URL) -> Bool {
    if let action = ReadingAction.allCases.first(where: { $0.url == url }) {
      sendOrStore(["kind": action.rawValue])
      return true
    }
    guard url.absoluteString == "reeder://incoming-share" else { return false }
    // Before getInitial, leave the share in the App Group for cold launch.
    if incomingShareReady, let share = takePendingShare() { sendOrStore(share) }
    return true
  }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if let shortcut = launchOptions?[.shortcutItem] as? UIApplicationShortcutItem {
      handleShortcut(shortcut)
    } else if let url = launchOptions?[.url] as? URL {
      handleURL(url)
    }
    applyShortcuts(unreadCount: ReadingWidgetData.unreadCount)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "IncomingShare") {
      incomingShareReady = false
      channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
      channel?.setMethodCallHandler { [weak self] call, result in
        guard let self else { return }
        if call.method == "getInitial" {
          self.incomingShareReady = true
          result(self.takePendingAction())
        } else if call.method == "updateShortcuts" {
          let arguments = call.arguments as? [String: Any]
          let count = (arguments?["unreadCount"] as? Int).map { max(0, $0) }
          self.applyShortcuts(unreadCount: count)
          result(nil)
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AppIconChanger") {
      iconChannel = FlutterMethodChannel(name: iconChannelName, binaryMessenger: registrar.messenger())
      iconChannel?.setMethodCallHandler { [weak self] call, result in
        guard let self else { return }
        if call.method == "getIcon" {
          result(self.currentAppIcon())
        } else if call.method == "setIcon" {
          let icon = (call.arguments as? [String: Any])?["icon"] as? String ?? ""
          self.setAppIcon(icon, result: result)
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
    completionHandler(handleShortcut(shortcutItem))
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    handleURL(url) || super.application(app, open: url, options: options)
  }

  private func currentAppIcon() -> String {
    guard let name = UIApplication.shared.alternateIconName else { return "default" }
    return alternateIconNames.first { $0.value == name }?.key ?? "default"
  }

  private func setAppIcon(_ icon: String, result: @escaping FlutterResult) {
    let name: String?
    if icon == "default" {
      name = nil
    } else if let alternate = alternateIconNames[icon] {
      name = alternate
    } else {
      result(FlutterError(code: "invalid_icon", message: "Unknown app icon: \(icon)", details: nil))
      return
    }
    guard UIApplication.shared.supportsAlternateIcons else {
      result(FlutterError(code: "unsupported", message: "Alternate icons are not supported", details: nil))
      return
    }
    if UIApplication.shared.alternateIconName == name {
      result(nil)
      return
    }
    UIApplication.shared.setAlternateIconName(name) { error in
      DispatchQueue.main.async {
        if let error {
          result(FlutterError(code: "icon_error", message: error.localizedDescription, details: nil))
        } else {
          result(nil)
        }
      }
    }
  }

  private func sendOrStore(_ action: [String: String]) {
    if incomingShareReady, let channel {
      channel.invokeMethod(action["kind"] ?? "openLater", arguments: action)
    } else {
      pendingAction = action
    }
  }

  private func applyShortcuts(unreadCount: Int?) {
    if ReadingWidgetData.unreadCount != unreadCount {
      ReadingWidgetData.defaults?.set(unreadCount, forKey: ReadingWidgetData.countKey)
      if #available(iOS 14.0, *) {
        WidgetCenter.shared.reloadTimelines(ofKind: ReadingWidgetData.kind)
      }
    }
    UIApplication.shared.shortcutItems = [
      UIApplicationShortcutItem(
        type: ReadingAction.openUnread.shortcutType,
        localizedTitle: unreadCount.map { "Unread (\($0))" } ?? "Unread",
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
    return takePendingShare()
  }

  private func takePendingShare() -> [String: String]? {
    let defaults = ReadingWidgetData.defaults
    let value = defaults?.dictionary(forKey: "pendingIncomingShare") as? [String: String]
    defaults?.removeObject(forKey: "pendingIncomingShare")
    return value
  }
}
