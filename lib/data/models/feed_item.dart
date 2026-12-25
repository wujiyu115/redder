import 'package:drift/drift.dart';

enum ReadingLength { short, long }

enum SmartList {
  short, deep, resume, commute, weekend, favorites, offline;

  String get timeline => 'smart_$name';
  static SmartList? from(String timeline) => timeline.startsWith('smart_')
      ? values.where((list) => list.timeline == timeline).firstOrNull : null;
}

/// The type of content an item contains.
enum ContentType {
  /// Standard text article.
  article,

  /// Audio content (podcast episode).
  audio,

  /// Video content.
  video,

  /// Image gallery.
  image,
}

/// Drift table for feed items (articles, episodes, videos).
///
/// Contains the full content, metadata, and read/tag state.
class FeedItems extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get feedId => integer()();
  TextColumn get title => text()();
  TextColumn get summary => text().nullable()();
  TextColumn get content => text().nullable()();

  /// A URL is unique within one account and source feed.
  TextColumn get url => text()();
  TextColumn get imageUrl => text().nullable()();

  /// JSON-serialized list of additional image URLs.
  TextColumn get imageUrls => text().nullable()();
  TextColumn get audioUrl => text().nullable()();
  TextColumn get transcriptUrl => text().nullable()();
  TextColumn get videoUrl => text().nullable()();
  IntColumn get audioDuration => integer().nullable()();
  TextColumn get author => text().nullable()();
  DateTimeColumn get publishedAt => dateTime()();
  DateTimeColumn get fetchedAt => dateTime()();
  IntColumn get contentType =>
      intEnum<ContentType>().withDefault(const Constant(0))();
  BoolColumn get isRead => boolean().withDefault(const Constant(false))();
  BoolColumn get isStarred => boolean().withDefault(const Constant(false))();
  IntColumn get readingTimeMinutes => integer().nullable()();
  IntColumn get accountId => integer().nullable()();
  IntColumn get wordCount => integer().nullable()();
  DateTimeColumn get createdAt => dateTime()();
}

/// Marker stored in a timeline row's `imageUrls` field to flag items with
/// multiple images instead of transferring their full gallery JSON.
const String multiImageMarker = '__reeder_multi_image__';
