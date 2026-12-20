import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/features/source_list/feed_health.dart';

void main() {
  test('classifies local feed health without inferring remote failures', () {
    expect(
      const FeedHealth(
        id: 1,
        title: 'Fresh',
        lastFetched: null,
        latestArticle: null,
        articleCount: 0,
      ).status,
      FeedHealthStatus.noData,
    );
    expect(
      FeedHealth(
        id: 2,
        title: 'Old',
        lastFetched: DateTime.now().subtract(const Duration(days: 4)),
        latestArticle: DateTime.now().subtract(const Duration(days: 4)),
        articleCount: 1,
      ).status,
      FeedHealthStatus.stale,
    );
  });
}
