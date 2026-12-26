import 'package:drift/drift.dart';

import '../../core/database/app_database.dart';

/// Home-entry name prefix for time-limited source/keyword mutes.
///
/// Mutes live in `home_entries` (scoped like pins and reading options) so they
/// stay per account without a schema change.
const _prefix = 'mute:';

/// Active mute rules for one account, read once per timeline page.
class MuteRules {
  final Set<int> feedIds;

  /// Lowercased keywords, matched against title, summary and author.
  final List<String> keywords;

  const MuteRules(this.feedIds, this.keywords);

  static const empty = MuteRules(<int>{}, <String>[]);

  /// Older SQLite builds allow 999 bind variables per statement; extra ids
  /// stay in Dart-side [blocks] filtering so pages still top up.
  static const int maxSqlFeedIds = 400;

  /// Source ids safe to bind into one SQL `NOT IN` clause.
  List<int> get sqlFeedIds => feedIds.length <= maxSqlFeedIds
      ? feedIds.toList(growable: false)
      : feedIds.take(maxSqlFeedIds).toList(growable: false);

  bool get isEmpty => feedIds.isEmpty && keywords.isEmpty;

  bool blocks(FeedItem item) {
    if (feedIds.contains(item.feedId)) return true;
    if (keywords.isEmpty) return false;
    final head =
        '${item.title}\n${item.summary ?? ''}\n${item.author ?? ''}'.toLowerCase();
    return keywords.any(head.contains);
  }
}

/// One persisted mute: either a source ([feedId]) or a [keyword].
class ArticleMute {
  /// Row name in `home_entries`, including the expiry stamp.
  final String name;

  final int? feedId;

  /// Trimmed keyword as the user typed it.
  final String? keyword;

  final DateTime until;

  const ArticleMute({
    required this.name,
    this.feedId,
    this.keyword,
    required this.until,
  });

  bool get isSource => feedId != null;
}

/// Reads and writes time-limited mutes; expired mutes are ignored on read.
class ArticleMuteStore {
  const ArticleMuteStore._();

  /// Mutes active at [now] for [accountId] (null = local mode).
  static Future<List<ArticleMute>> list(int? accountId,
      {DateTime? now}) async {
    if (!AppDatabase.isInitialized) return const [];
    final db = AppDatabase.instance;
    final rows = await (db.select(db.homeEntries)
          ..where((row) =>
              row.scope.equals(accountId ?? 0) &
              row.name.like('$_prefix%')))
        .get();
    final at = now ?? DateTime.now();
    return [
      for (final row in rows)
        if (_parse(row.name) case final mute? when mute.until.isAfter(at)) mute,
    ];
  }

  static Future<MuteRules> rules(int? accountId) async {
    final active = await list(accountId);
    return MuteRules(
      {
        for (final mute in active)
          if (mute.feedId != null) mute.feedId!,
      },
      [
        for (final mute in active)
          if (mute.keyword != null) mute.keyword!.toLowerCase(),
      ],
    );
  }

  static Future<void> muteSource(
          int? accountId, int feedId, Duration duration) =>
      _write(accountId, 'source:$feedId', duration);

  static Future<void> muteKeyword(
      int? accountId, String keyword, Duration duration) {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) return Future<void>.value();
    return _write(
        accountId, 'keyword:${Uri.encodeComponent(trimmed)}', duration);
  }

  static Future<void> unmute(int? accountId, ArticleMute mute) async {
    if (!AppDatabase.isInitialized) return;
    final db = AppDatabase.instance;
    await (db.delete(db.homeEntries)
          ..where((row) =>
              row.scope.equals(accountId ?? 0) & row.name.equals(mute.name)))
        .go();
  }

  /// Replaces any previous mute for the same target with a fresh expiry.
  static Future<void> _write(
      int? accountId, String target, Duration duration) async {
    if (!AppDatabase.isInitialized) return;
    final db = AppDatabase.instance;
    final scope = accountId ?? 0;
    final prefix = '$_prefix$target:';
    final until = DateTime.now().add(duration).millisecondsSinceEpoch;
    await db.transaction(() async {
      // Prefix matching happens in Dart: encoded keywords may contain LIKE
      // wildcards (`_`), which would match someone else's mute.
      final rows = await (db.select(db.homeEntries)
            ..where((row) =>
                row.scope.equals(scope) & row.name.like('$_prefix%')))
          .get();
      final stale = [
        for (final row in rows)
          if (row.name.startsWith(prefix)) row.name,
      ];
      if (stale.isNotEmpty) {
        await (db.delete(db.homeEntries)
              ..where((row) =>
                  row.scope.equals(scope) & row.name.isIn(stale)))
            .go();
      }
      await db.into(db.homeEntries).insert(
            HomeEntriesCompanion.insert(scope: scope, name: '$prefix$until'),
            mode: InsertMode.insertOrIgnore,
          );
    });
  }

  static ArticleMute? _parse(String name) {
    if (!name.startsWith(_prefix)) return null;
    final rest = name.substring(_prefix.length);
    final split = rest.lastIndexOf(':');
    if (split <= 0) return null;
    final untilMs = int.tryParse(rest.substring(split + 1));
    if (untilMs == null) return null;
    final target = rest.substring(0, split);
    final until = DateTime.fromMillisecondsSinceEpoch(untilMs);
    if (target.startsWith('source:')) {
      final feedId = int.tryParse(target.substring(7));
      if (feedId == null) return null;
      return ArticleMute(name: name, feedId: feedId, until: until);
    }
    if (target.startsWith('keyword:')) {
      String keyword;
      try {
        keyword = Uri.decodeComponent(target.substring(8)).trim();
      } catch (_) {
        return null;
      }
      if (keyword.isEmpty) return null;
      return ArticleMute(name: name, keyword: keyword, until: until);
    }
    return null;
  }
}
