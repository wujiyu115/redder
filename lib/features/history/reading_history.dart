import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/utils/app_logger.dart';
import '../../shared/providers/account_provider.dart';

typedef HistoryRow = ({String day, String title, int id, int feedId});

final historyProvider = FutureProvider.autoDispose((ref) async {
  ref.watch(accountSwitchProvider);
  final account = await ref.read(accountSwitchProvider.notifier).resolve();
  final db = AppDatabase.instance;
  final h = db.readingHistory;
  final a = db.feedItems;
  final query = db
      .select(h)
      .join([innerJoin(a, a.id.equalsExp(h.articleId), useColumns: false)])
    ..addColumns([a.title, a.feedId])
    ..where(
        account == null ? a.accountId.isNull() : a.accountId.equals(account))
    ..orderBy([OrderingTerm.desc(h.day), OrderingTerm.desc(h.openedMs)]);
  final rows = await query
      .map((row) => (
            day: row.read(h.day)!,
            title: row.read(a.title)!,
            id: row.read(h.articleId)!,
            feedId: row.read(a.feedId)!,
          ))
      .get();
  return (account, rows);
});

Future<void> recordVisit(FeedItem article, DateTime now) async {
  try {
    final db = AppDatabase.instance;
    final day = now.toLocal().toIso8601String().split('T').first;
    // A removal during navigation must not recreate a deleted visit.
    await db.customStatement('''
      INSERT OR REPLACE INTO reading_history(article_id, day, opened_ms)
      SELECT id, ?, ? FROM feed_items WHERE id = ? AND account_id IS ?
    ''', [day, now.millisecondsSinceEpoch, article.id, article.accountId]);
  } catch (error) {
    const AppLogger('History').error('Could not save visit', error: error);
  }
}

Future<void> clearHistory(int? accountId) async {
  final db = AppDatabase.instance;
  final a = db.feedItems;
  final ids = db.selectOnly(a)
    ..addColumns([a.id])
    ..where(accountId == null
        ? a.accountId.isNull()
        : a.accountId.equals(accountId));
  await (db.delete(db.readingHistory)
        ..where((row) => row.articleId.isInQuery(ids)))
      .go();
}
