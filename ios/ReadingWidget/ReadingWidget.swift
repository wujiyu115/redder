import SwiftUI
import WidgetKit

private struct ReadingEntry: TimelineEntry {
  let date = Date()
  let unreadCount: Int?
}

private struct ReadingProvider: TimelineProvider {
  func placeholder(in context: Context) -> ReadingEntry {
    ReadingEntry(unreadCount: nil)
  }

  func getSnapshot(in context: Context, completion: @escaping (ReadingEntry) -> Void) {
    completion(ReadingEntry(unreadCount: ReadingWidgetData.unreadCount))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<ReadingEntry>) -> Void) {
    let entry = ReadingEntry(unreadCount: ReadingWidgetData.unreadCount)
    completion(Timeline(entries: [entry], policy: .never))
  }
}

private struct ReadingView: View {
  let entry: ReadingEntry

  var body: some View {
    if #available(iOSApplicationExtension 17.0, *) {
      links.containerBackground(for: .widget) { Color(.systemBackground) }
    } else {
      links.padding().background(Color(.systemBackground))
    }
  }

  private var links: some View {
    HStack(spacing: 12) {
      Link(destination: ReadingAction.openUnread.url) {
        VStack {
          Text(entry.unreadCount.map { String($0) } ?? "—")
            .font(.largeTitle.bold())
            .foregroundColor(.accentColor)
          Text("Unread")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
      }
      Divider()
      VStack(spacing: 0) {
        Link(destination: ReadingAction.openContinueReading.url) {
          Label("Continue Reading", systemImage: "play.fill")
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        Divider()
        Link(destination: ReadingAction.openLater.url) {
          Label("Later", systemImage: "bookmark.fill")
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
      }
    }
    .font(.subheadline)
    .lineLimit(1)
    .minimumScaleFactor(0.6)
  }
}

@main
struct ReadingWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: ReadingWidgetData.kind, provider: ReadingProvider()) { entry in
      ReadingView(entry: entry)
    }
    .configurationDisplayName("Reading shortcuts")
    .description("Check unread articles, continue reading or open Later.")
    .supportedFamilies([.systemMedium])
  }
}
