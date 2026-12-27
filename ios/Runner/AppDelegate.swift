import AVFoundation
import Flutter
import UIKit
import Vision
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
    if url.scheme?.lowercased() == "reed" {
      sendOrStore(["kind": "reedLink", "url": url.absoluteString])
      return true
    }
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
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "TimeZone") {
      let zone = FlutterMethodChannel(name: "reeder/timezone", binaryMessenger: registrar.messenger())
      zone.setMethodCallHandler { call, result in
        guard call.method == "getTimeZone" else { result(FlutterMethodNotImplemented); return }
        result(TimeZone.current.identifier)
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ArticleArchive") {
      let archive = FlutterMethodChannel(name: "reeder/article_archive", binaryMessenger: registrar.messenger())
      archive.setMethodCallHandler { call, result in
        guard call.method == "directory" else {
          result(FlutterMethodNotImplemented)
          return
        }
        do {
          let files = FileManager.default
          let support = try files.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                      appropriateFor: nil, create: true)
          var directory = support.appendingPathComponent("article_archive", isDirectory: true)
          try files.createDirectory(at: directory, withIntermediateDirectories: true)
          var values = URLResourceValues()
          values.isExcludedFromBackup = true
          try directory.setResourceValues(values)
          result(directory.path)
        } catch {
          result(FlutterError(code: "archive_directory", message: "Cannot prepare local archive", details: nil))
        }
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ImageOCR") {
      let channel = FlutterMethodChannel(name: "reeder/image_ocr", binaryMessenger: registrar.messenger())
      let ocr = ImageOCR()
      channel.setMethodCallHandler(ocr.handle)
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

private final class ImageOCR: NSObject, AVSpeechSynthesizerDelegate {
  private lazy var speech = AVSpeechSynthesizer()
  private var current: AVSpeechUtterance?
  private var pending: FlutterResult?

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "recognize":
      guard #available(iOS 14.0, *), let crop = call.arguments as? FlutterStandardTypedData else {
        result(FlutterError(code: "ocr_unavailable", message: nil, details: nil))
        return
      }
      DispatchQueue.global(qos: .userInitiated).async {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        do {
          try VNImageRequestHandler(data: crop.data, options: [:]).perform([request])
          let lines = request.results?.compactMap { $0.topCandidates(1).first?.string } ?? []
          DispatchQueue.main.async { result(lines.joined(separator: "\n")) }
        } catch {
          DispatchQueue.main.async { result(FlutterError(code: "ocr_failed", message: nil, details: nil)) }
        }
      }
    case "copy":
      guard let text = call.arguments as? String else {
        result(FlutterError(code: "invalid_text", message: nil, details: nil))
        return
      }
      UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true])
      result(nil)
    case "speak":
      stop()
      guard let args = call.arguments as? [String: String], let text = args["text"],
            let voice = AVSpeechSynthesisVoice.speechVoices().first(where: {
              $0.language == args["language"] && $0.identifier.hasPrefix("com.apple.")
            }) else {
        result(FlutterError(code: "offline_voice_unavailable", message: nil, details: nil))
        return
      }
      let utterance = AVSpeechUtterance(string: text)
      utterance.voice = voice
      current = utterance
      pending = result
      speech.delegate = self
      speech.speak(utterance)
    case "stop":
      stop()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func stop() {
    guard current != nil else { return }
    current = nil
    speech.stopSpeaking(at: .immediate)
    pending?(nil)
    pending = nil
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    if current === utterance { stop() }
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
    if current === utterance { stop() }
  }
}
