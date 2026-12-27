import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../data/services/article_duplicates.dart';

/// All open timelines for an account share one set of in-memory rules.
final articleHighlightsProvider =
    FutureProvider.autoDispose.family<HighlightRules, int?>(
  (ref, accountId) => ArticleHighlightStore.load(accountId),
);

class HighlightRules {
  const HighlightRules({
    this.feedIds = const <int>{},
    this.authors = const <String>{},
  });

  final Set<int> feedIds;

  /// Trimmed, lowercased author names.
  final Set<String> authors;

  static const empty = HighlightRules();

  bool get isEmpty => feedIds.isEmpty && authors.isEmpty;

  static String normalizeAuthor(String author) => author.trim().toLowerCase();

  bool highlightsFeed(int feedId) => feedIds.contains(feedId);

  bool highlightsAuthor(String? author) {
    if (authors.isEmpty || author == null) return false;
    final normalized = normalizeAuthor(author);
    return normalized.isNotEmpty && authors.contains(normalized);
  }

  bool highlights(FeedItem item) =>
      highlightsFeed(item.feedId) || highlightsAuthor(item.author);
}

/// Only non-highlighted members after the representative can be folded.
class DuplicateVisibility {
  final _hidden = <int, int>{};
  // Button labels count the group including its representative.
  final foldableGroupSizes = <int, int>{};

  DuplicateVisibility(DuplicateArticleGroups groups, Set<int> folded,
      HighlightRules highlights) {
    for (final entry in groups.groups.entries) {
      var count = 0;
      for (final member in entry.value.skip(1)) {
        if (highlights.highlights(member)) continue;
        count++;
        if (folded.contains(entry.key)) _hidden[member.id] = entry.key;
      }
      if (count > 0) foldableGroupSizes[entry.key] = count + 1;
    }
  }

  bool isVisible(FeedItem row) => !_hidden.containsKey(row.id);
  int anchorFor(int id) => _hidden[id] ?? id;
}

/// Persists highlight rules as `highlight:` rows in `home_entries`, scoped per
/// account, so the preference needs no schema change.
class ArticleHighlightStore {
  const ArticleHighlightStore._();

  static const _prefix = 'highlight:';
  static const _feedPrefix = '${_prefix}feed:';
  static const _authorPrefix = '${_prefix}author:';

  static Future<HighlightRules> load(int? accountId) async {
    if (!AppDatabase.isInitialized) return HighlightRules.empty;
    final db = AppDatabase.instance;
    final rows = await (db.select(db.homeEntries)
          ..where((row) =>
              row.scope.equals(accountId ?? 0) & row.name.like('$_prefix%')))
        .get();
    final feeds = <int>{};
    final authors = <String>{};
    for (final row in rows) {
      if (row.name.startsWith(_feedPrefix)) {
        final feedId = int.tryParse(row.name.substring(_feedPrefix.length));
        if (feedId != null) feeds.add(feedId);
      } else if (row.name.startsWith(_authorPrefix)) {
        final encoded = row.name.substring(_authorPrefix.length);
        try {
          final author =
              HighlightRules.normalizeAuthor(Uri.decodeComponent(encoded));
          if (author.isNotEmpty) authors.add(author);
        } on ArgumentError {
          continue; // Invalid or truncated percent escape.
        } on FormatException {
          continue; // Invalid UTF-8 in the decoded bytes.
        }
      }
    }
    return HighlightRules(feedIds: feeds, authors: authors);
  }

  static Future<void> setFeed(int? accountId, int feedId,
          {required bool highlighted}) =>
      _write(accountId, '$_feedPrefix$feedId', highlighted);

  static Future<void> setAuthor(int? accountId, String author,
      {required bool highlighted}) {
    final normalized = HighlightRules.normalizeAuthor(author);
    if (normalized.isEmpty) return Future<void>.value();
    return _write(accountId, '$_authorPrefix${Uri.encodeComponent(normalized)}',
        highlighted);
  }

  static Future<void> _write(
      int? accountId, String name, bool highlighted) async {
    if (!AppDatabase.isInitialized) return;
    final db = AppDatabase.instance;
    final scope = accountId ?? 0;
    if (highlighted) {
      await db.into(db.homeEntries).insert(
            HomeEntriesCompanion.insert(scope: scope, name: name),
            mode: InsertMode.insertOrIgnore,
          );
    } else {
      await (db.delete(db.homeEntries)
            ..where((row) => row.scope.equals(scope) & row.name.equals(name)))
          .go();
    }
  }
}
