import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../models/feed_item.dart';

const retentionDays = [7, 30, 90, 180];
final retentionProvider =
    FutureProvider.family<int, int?>((ref, account) async {
  final db = AppDatabase.instance;
  final entry = await (db.select(db.homeEntries)
        ..where((t) => t.scope.equals(account ?? 0) & t.name.like('retain:%')))
      .getSingleOrNull();
  final days = int.tryParse(entry?.name.split(':').last ?? '');
  return retentionDays.contains(days) ? days! : 0;
});

Future<void> setRetention(int? account, int days) async {
  if (days != 0 && !retentionDays.contains(days)) {
    throw ArgumentError.value(days);
  }
  final db = AppDatabase.instance;
  await db.transaction(() async {
    await (db.delete(db.homeEntries)
          ..where(
              (t) => t.scope.equals(account ?? 0) & t.name.like('retain:%')))
        .go();
    if (days > 0) {
      await db.into(db.homeEntries).insert(HomeEntriesCompanion.insert(
          scope: account ?? 0, name: 'retain:$days'));
    }
  });
}

/// Require both publication and import to be old. A newly imported archive
/// should survive at least one full retention period on this device.
Future<Set<int>> oldReadArticles(int? account, int days) async {
  if (!retentionDays.contains(days)) return {};
  final before = DateTime.now().subtract(Duration(days: days));
  final db = AppDatabase.instance;
  final rows = await db.customSelect('''SELECT id FROM feed_items a
    WHERE a.account_id IS ? AND a.published_at < ? AND a.fetched_at < ?
      AND a.content_type=? AND a.audio_url IS NULL AND a.video_url IS NULL
      AND a.is_read=1 AND a.is_starred=0
      AND NOT EXISTS (SELECT 1 FROM sync_queue_items WHERE account_id=?)
      AND a.id NOT IN (SELECT article_id FROM reading_positions
        UNION ALL SELECT article_id FROM excerpts
        UNION ALL SELECT item_id FROM tagged_items
        UNION ALL SELECT article_id FROM episode_downloads
        UNION ALL SELECT article_id FROM queued_episodes
        UNION ALL SELECT article_id FROM listening_positions)''', variables: [
    Variable<int>(account),
    Variable(before),
    Variable(before),
    Variable(ContentType.article.index),
    Variable<int>(account),
  ]).get();
  return rows.map((r) => r.read<int>('id')).toSet();
}

Future<int> pruneReadArticles(int? account, int days,
    {Set<int>? confirmed}) async {
  final db = AppDatabase.instance;
  return db.transaction(() async {
    final ids = await oldReadArticles(account, days);
    if (confirmed != null) ids.retainAll(confirmed);
    final list = ids.toList();
    for (var i = 0; i < list.length; i += 400) {
      final batch = list.skip(i).take(400);
      final marks = batch.map((_) => '?').join(',');
      await db.customStatement(
          '''INSERT OR IGNORE INTO pruned_articles(feed_id,url)
        SELECT feed_id,url FROM feed_items WHERE id IN ($marks)''',
          batch.toList());
      if (account != null) {
        await (db.delete(db.remoteIdMappings)
              ..where((t) =>
                  t.accountId.equals(account) &
                  t.localType.equals('article') &
                  t.localId.isIn(batch)))
            .go();
      }
      await (db.delete(db.feedItems)..where((t) => t.id.isIn(batch))).go();
    }
    return ids.length;
  });
}
