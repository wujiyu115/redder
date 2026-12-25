import 'package:drift/drift.dart' show Variable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../data/datasources/local/feed_local_ds.dart';
import '../../shared/providers/account_provider.dart';

enum FeedHealthStatus { healthy, stale, lowReading, fetchFailed, noData }

class FeedHealth {
  static const staleAfterDays = 3;
  static const consecutiveFailureThreshold = 3;
  static const lowReadingMinArticles = 20;
  static const lowReadingRatioThreshold = 0.2;
  static const slowFetchThresholdMs = 5000;

  final int id;
  final String title;
  final DateTime? lastFetched;
  final DateTime? latestArticle;
  final int articleCount;
  final int recentCount;
  final int unreadCount;
  final int consecutiveFailures;
  final int? fetchDurationMs;

  const FeedHealth({
    required this.id,
    required this.title,
    required this.lastFetched,
    required this.latestArticle,
    required this.articleCount,
    this.recentCount = 0,
    this.unreadCount = 0,
    this.consecutiveFailures = 0,
    this.fetchDurationMs,
  });

  int get readCount => recentCount - unreadCount.clamp(0, recentCount);

  double get readRatio => recentCount == 0 ? 0 : readCount / recentCount;

  bool get isSlow =>
      fetchDurationMs != null && fetchDurationMs! >= slowFetchThresholdMs;

  FeedHealthStatus statusAt(DateTime now) {
    if (consecutiveFailures >= consecutiveFailureThreshold) {
      return FeedHealthStatus.fetchFailed;
    }
    final fetched = lastFetched;
    if (fetched == null || articleCount == 0) return FeedHealthStatus.noData;
    if (now.difference(fetched).inDays >= staleAfterDays) {
      return FeedHealthStatus.stale;
    }
    if (recentCount >= lowReadingMinArticles &&
        readRatio < lowReadingRatioThreshold) {
      return FeedHealthStatus.lowReading;
    }
    return FeedHealthStatus.healthy;
  }

  FeedHealthStatus get status => statusAt(DateTime.now());
}

String formatFetchDuration(int durationMs) {
  if (durationMs < 1000) return '${durationMs}ms';
  return '${(durationMs / 1000).toStringAsFixed(1)}s';
}

Future<List<FeedHealth>> loadFeedHealth(
  AppDatabase db,
  int? accountId,
) async {
  await ensureFeedFetchFailuresTable(db);
  final rows = await db.customSelect('''
    SELECT f.id, f.title, f.last_fetched, f.fetch_duration_ms,
      COUNT(a.id) AS article_count,
      COUNT(CASE WHEN a.published_at >= ?1 THEN 1 END) AS recent_count,
      COUNT(CASE WHEN a.published_at >= ?1 AND a.is_read = 0 THEN 1 END) AS unread_count,
      MAX(a.published_at) AS latest_article,
      COALESCE(s.consecutive_failures, 0) AS consecutive_failures
    FROM feeds f
    LEFT JOIN feed_items a ON a.feed_id=f.id
      AND COALESCE(a.account_id, 0)=COALESCE(f.account_id, 0)
    LEFT JOIN feed_fetch_failures s ON s.feed_id=f.id
    WHERE COALESCE(f.account_id, 0)=?2
    GROUP BY f.id ORDER BY f.title COLLATE NOCASE''', variables: [
    Variable<DateTime>(DateTime.now().subtract(const Duration(days: 7))),
    Variable<int>(accountId ?? 0),
  ]).get();
  return [
    for (final row in rows)
      FeedHealth(
        id: row.read<int>('id'),
        title: row.read<String>('title'),
        lastFetched: row.readNullable<DateTime>('last_fetched'),
        latestArticle: row.readNullable<DateTime>('latest_article'),
        articleCount: row.read<int>('article_count'),
        recentCount: row.read<int>('recent_count'),
        unreadCount: row.read<int>('unread_count'),
        consecutiveFailures: row.read<int>('consecutive_failures'),
        fetchDurationMs: row.readNullable<int>('fetch_duration_ms'),
      ),
  ];
}

final feedHealthProvider =
    FutureProvider.autoDispose<List<FeedHealth>>((ref) async {
  final account = await ref.watch(activeAccountIdProvider.future);
  return loadFeedHealth(AppDatabase.instance, account);
});
