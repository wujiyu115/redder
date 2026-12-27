import 'package:drift/drift.dart';

import '../../core/database/app_database.dart';
import '../models/feed_item.dart';

/// Maximum publish-time gap between articles grouped as near duplicates.
const duplicateArticleWindow = Duration(hours: 48);

const _duplicateTitleThreshold = 0.6;

bool _isLatinOrDigit(int rune) =>
    (rune >= 0x30 && rune <= 0x39) || (rune >= 0x61 && rune <= 0x7a);

bool _isCjk(int rune) =>
    (rune >= 0x4e00 && rune <= 0x9fff) ||
    (rune >= 0x3040 && rune <= 0x30ff) ||
    (rune >= 0xac00 && rune <= 0xd7af);

/// Splits a title into lowercased latin/digit words and CJK character bigrams.
Set<String> duplicateTitleTokens(String title) {
  final tokens = <String>{};
  final word = StringBuffer();
  final cjk = <int>[];

  void flushWord() {
    if (word.isEmpty) return;
    tokens.add(word.toString());
    word.clear();
  }

  void flushCjk() {
    if (cjk.isEmpty) return;
    if (cjk.length == 1) {
      tokens.add(String.fromCharCode(cjk.single));
    } else {
      for (var i = 0; i + 1 < cjk.length; i++) {
        tokens.add(String.fromCharCodes(cjk, i, i + 2));
      }
    }
    cjk.clear();
  }

  for (final rune in title.toLowerCase().runes) {
    if (_isLatinOrDigit(rune)) {
      flushCjk();
      word.writeCharCode(rune);
    } else if (_isCjk(rune)) {
      flushWord();
      cjk.add(rune);
    } else {
      flushWord();
      flushCjk();
    }
  }
  flushWord();
  flushCjk();
  return tokens;
}

/// Jaccard similarity over [duplicateTitleTokens].
bool similarDuplicateTitles(String a, String b) {
  final left = duplicateTitleTokens(a);
  final right = duplicateTitleTokens(b);
  if (left.isEmpty || right.isEmpty) return false;
  final shared = left.where(right.contains).length;
  return shared / (left.length + right.length - shared) >=
      _duplicateTitleThreshold;
}

/// Near-duplicate groups inside the loaded list window.
class DuplicateArticleGroups {
  const DuplicateArticleGroups._(this.groups, this.byItem);

  static const empty = DuplicateArticleGroups._({}, {});

  /// Representative (first in list order) id -> every member in list order.
  final Map<int, List<FeedItem>> groups;

  /// Every grouped article id -> its representative id.
  final Map<int, int> byItem;

  bool isRepresentative(int id) => groups.containsKey(id);

  /// Groups articles from the same folder, within [duplicateArticleWindow] of
  /// the representative and with similar titles.
  ///
  /// [items] must already be in the timeline's time order; the result keeps
  /// that order and never reorders rows.
  static DuplicateArticleGroups build(
      List<FeedItem> items, Map<int, int?> feedFolders) {
    final members = <int, List<FeedItem>>{};
    final tokens = <int, Set<String>>{};
    final active = <int?, List<int>>{};

    for (final item in items) {
      if (item.contentType != ContentType.article ||
          item.audioUrl != null ||
          item.videoUrl != null) {
        continue;
      }
      final folder = feedFolders[item.feedId];
      final reps = active.putIfAbsent(folder, () => <int>[]);
      reps.removeWhere((id) =>
          item.publishedAt
              .difference(members[id]!.first.publishedAt)
              .abs() >
          duplicateArticleWindow);
      final itemTokens = duplicateTitleTokens(item.title);
      int? match;
      if (itemTokens.isNotEmpty) {
        for (final repId in reps) {
          final repTokens = tokens[repId]!;
          final shared = itemTokens.where(repTokens.contains).length;
          if (shared > 0 &&
              shared / (itemTokens.length + repTokens.length - shared) >=
                  _duplicateTitleThreshold) {
            match = repId;
            break;
          }
        }
      }
      if (match != null) {
        members[match]!.add(item);
      } else {
        members[item.id] = [item];
        tokens[item.id] = itemTokens;
        reps.add(item.id);
      }
    }

    final groups = <int, List<FeedItem>>{};
    final byItem = <int, int>{};
    for (final entry in members.entries) {
      if (entry.value.length < 2) continue;
      groups[entry.key] = entry.value;
      for (final item in entry.value) {
        byItem[item.id] = entry.key;
      }
    }
    return DuplicateArticleGroups._(groups, byItem);
  }
}

/// Persists manually folded near-duplicate groups in `home_entries`, scoped by
/// account, so no schema change is needed.
class DuplicateFoldStore {
  const DuplicateFoldStore._();

  static const _prefix = 'dupfold:';

  static int _scope(int? accountId) => accountId ?? 0;

  /// Rep ids folded for [accountId].
  static Future<Set<int>> list(int? accountId) async {
    if (!AppDatabase.isInitialized) return const {};
    final db = AppDatabase.instance;
    final rows = await (db.select(db.homeEntries)
          ..where((row) =>
              row.scope.equals(_scope(accountId)) &
              row.name.like('$_prefix%')))
        .get();
    return {
      for (final row in rows)
        if (int.tryParse(row.name.substring(_prefix.length)) case final id?) id,
    };
  }

  static Future<void> setFolded(int? accountId, int groupId,
      {required bool folded}) async {
    if (!AppDatabase.isInitialized) return;
    final db = AppDatabase.instance;
    final scope = _scope(accountId);
    final name = '$_prefix$groupId';
    await db.transaction(() async {
      await (db.delete(db.homeEntries)
            ..where((row) => row.scope.equals(scope) & row.name.equals(name)))
          .go();
      if (folded) {
        await db.into(db.homeEntries).insert(
            HomeEntriesCompanion.insert(scope: scope, name: name));
      }
    });
  }
}
