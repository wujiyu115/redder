import Foundation

enum ReadingWidgetData {
  static let kind = "ReadingWidget"
  static let defaults = UserDefaults(suiteName: "group.com.reeder.reeder")
  static let countKey = "shortcutUnreadCount"

  static var unreadCount: Int? {
    defaults?.object(forKey: countKey) as? Int
  }
}

enum ReadingAction: String, CaseIterable {
  case openUnread, openContinueReading, openLater

  var url: URL { URL(string: "reeder://widget/\(rawValue)")! }
  var shortcutType: String { "com.reeder.reeder.\(rawValue)" }
}
