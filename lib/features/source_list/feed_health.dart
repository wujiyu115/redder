import 'package:drift/drift.dart' show Variable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../shared/providers/account_provider.dart';

enum FeedHealthStatus { healthy, stale, noData }

class FeedHealth {
  final int id;
  final String title;
  final DateTime? lastFetched;
  final DateTime? latestArticle;
  final int articleCount;

  const FeedHealth({
    required this.id,
    required this.title,
    required this.lastFetched,
    required this.latestArticle,
    required this.articleCount,
  });

  FeedHealthStatus get status {
    final fetched = lastFetched;
    if (fetched == null || articleCount == 0) return FeedHealthStatus.noData;
    if (DateTime.now().difference(fetched).inDays >= 3) {
      return FeedHealthStatus.stale;
    }
    return FeedHealthStatus.healthy;
  }
}

final feedHealthProvider = FutureProvider.autoDispose<List<FeedHealth>>((ref) async {
  final account = await ref.watch(activeAccountIdProvider.future);
  final rows = await AppDatabase.instance.customSelect('''
    SELECT f.id, f.title, f.last_fetched, f.total_count,
      MAX(a.published_at) AS latest_article
    FROM feeds f LEFT JOIN feed_items a ON a.feed_id=f.id
    WHERE COALESCE(f.account_id, 0)=?
    GROUP BY f.id ORDER BY f.title COLLATE NOCASE''',
      variables: [Variable<int>(account ?? 0)]).get();
  return [
    for (final row in rows)
      FeedHealth(
        id: row.read<int>('id'),
        title: row.read<String>('title'),
        lastFetched: row.readNullable<DateTime>('last_fetched'),
        latestArticle: row.readNullable<DateTime>('latest_article'),
        articleCount: row.read<int>('total_count'),
      ),
  ];
});
