import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/datasources/local/feed_local_ds.dart';
import 'package:reeder/features/source_list/feed_health.dart';

void main() {
  group('FeedHealth.status', () {
    final now = DateTime(2026, 12, 20, 12);

    test('classifies local feed health without inferring remote failures', () {
      expect(
        const FeedHealth(
          id: 1,
          title: 'Fresh',
          lastFetched: null,
          latestArticle: null,
          articleCount: 0,
        ).statusAt(now),
        FeedHealthStatus.noData,
      );
      expect(
        FeedHealth(
          id: 2,
          title: 'Old',
          lastFetched: now.subtract(const Duration(days: 4)),
          latestArticle: now.subtract(const Duration(days: 4)),
          articleCount: 1,
        ).statusAt(now),
        FeedHealthStatus.stale,
      );
    });

    test('flags consecutive real fetch failures and keeps no-data fallback',
        () {
      FeedHealth health({int failures = 0, DateTime? fetched}) => FeedHealth(
            id: 1,
            title: 'Feed',
            lastFetched: fetched,
            latestArticle: null,
            articleCount: fetched == null ? 0 : 1,
            consecutiveFailures: failures,
          );

      expect(health(failures: 2, fetched: now).statusAt(now),
          FeedHealthStatus.healthy);
      expect(health(failures: 3, fetched: now).statusAt(now),
          FeedHealthStatus.fetchFailed);
      expect(health(failures: 3).statusAt(now), FeedHealthStatus.fetchFailed);
      expect(health().statusAt(now), FeedHealthStatus.noData);
    });

    test('flags high volume with low reading rate', () {
      FeedHealth feed({required int count, required int unread}) => FeedHealth(
            id: 1,
            title: 'Feed',
            lastFetched: now,
            latestArticle: now,
            articleCount: count,
            recentCount: count,
            unreadCount: unread,
          );

      expect(
          feed(count: 19, unread: 19).statusAt(now), FeedHealthStatus.healthy);
      expect(
          feed(count: 20, unread: 16).statusAt(now), FeedHealthStatus.healthy);
      expect(feed(count: 20, unread: 17).statusAt(now),
          FeedHealthStatus.lowReading);
      expect(feed(count: 20, unread: 17).readRatio, closeTo(0.15, 0.001));
    });

    test('prefers stale over low reading rate', () {
      final health = FeedHealth(
        id: 1,
        title: 'Feed',
        lastFetched: now.subtract(const Duration(days: 4)),
        latestArticle: now.subtract(const Duration(days: 4)),
        articleCount: 20,
        recentCount: 20,
        unreadCount: 20,
      );
      expect(health.statusAt(now), FeedHealthStatus.stale);
    });
  });

  group('FeedHealth slow fetch diagnosis', () {
    test('flags feeds at or above the slow fetch threshold', () {
      FeedHealth feed(int? durationMs) => FeedHealth(
            id: 1,
            title: 'Feed',
            lastFetched: null,
            latestArticle: null,
            articleCount: 0,
            fetchDurationMs: durationMs,
          );

      expect(feed(null).isSlow, isFalse);
      expect(feed(FeedHealth.slowFetchThresholdMs - 1).isSlow, isFalse);
      expect(feed(FeedHealth.slowFetchThresholdMs).isSlow, isTrue);
    });

    test('formats fetch duration in milliseconds and seconds', () {
      expect(formatFetchDuration(0), '0ms');
      expect(formatFetchDuration(999), '999ms');
      expect(formatFetchDuration(1000), '1.0s');
      expect(formatFetchDuration(6543), '6.5s');
    });
  });

  group('loadFeedHealth', () {
    late AppDatabase db;

    setUp(() async {
      db = AppDatabase.forTesting();
      await db.customSelect('SELECT 1').get();
    });

    tearDown(() async {
      await db.close();
    });

    Future<int> insertFeed({
      required String title,
      required String url,
      required int? accountId,
      DateTime? lastFetched,
      int? fetchDurationMs,
    }) {
      return db.into(db.feeds).insert(FeedsCompanion.insert(
            title: title,
            feedUrl: url,
            accountId: Value(accountId),
            lastFetched: Value(lastFetched),
            fetchDurationMs: Value(fetchDurationMs),
            createdAt: DateTime(2025, 1, 1),
            updatedAt: DateTime(2025, 1, 1),
          ));
    }

    Future<void> insertItems({
      required int feedId,
      required int? accountId,
      required int count,
      required int readCount,
      DateTime? publishedAt,
    }) async {
      for (var i = 0; i < count; i++) {
        await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
              feedId: feedId,
              title: 'Article $i',
              url: 'https://example.com/feed/$feedId/article/$i',
              publishedAt: publishedAt ?? DateTime.now(),
              fetchedAt: DateTime.now(),
              createdAt: DateTime(2025, 1, 1),
              accountId: Value(accountId),
              isRead: Value(i < readCount),
            ));
      }
    }

    test('scopes feeds, counts and reading rate to the active account',
        () async {
      final now = DateTime.now();
      final noisy = await insertFeed(
          title: 'Noisy',
          url: 'https://example.com/noisy',
          accountId: 1,
          lastFetched: now,
          fetchDurationMs: FeedHealth.slowFetchThresholdMs);
      await insertItems(feedId: noisy, accountId: 1, count: 20, readCount: 1);
      final calm = await insertFeed(
          title: 'Calm',
          url: 'https://example.com/calm',
          accountId: 2,
          lastFetched: now,
          fetchDurationMs: 200);
      await insertItems(feedId: calm, accountId: 2, count: 2, readCount: 2);
      final local = await insertFeed(
          title: 'Local',
          url: 'https://example.com/local',
          accountId: null,
          lastFetched: null);
      await insertItems(feedId: local, accountId: null, count: 1, readCount: 0);

      final account1 = await loadFeedHealth(db, 1);
      expect(account1, hasLength(1));
      final noisyHealth = account1.single;
      expect(noisyHealth.title, 'Noisy');
      expect(noisyHealth.articleCount, 20);
      expect(noisyHealth.unreadCount, 19);
      expect(noisyHealth.readCount, 1);
      expect(noisyHealth.readRatio, closeTo(0.05, 0.001));
      expect(noisyHealth.statusAt(now), FeedHealthStatus.lowReading);
      expect(noisyHealth.fetchDurationMs, FeedHealth.slowFetchThresholdMs);
      expect(noisyHealth.isSlow, isTrue);

      final account2 = await loadFeedHealth(db, 2);
      expect(account2, hasLength(1));
      expect(account2.single.title, 'Calm');
      expect(account2.single.articleCount, 2);
      expect(account2.single.statusAt(now), FeedHealthStatus.healthy);
      expect(account2.single.fetchDurationMs, 200);
      expect(account2.single.isSlow, isFalse);

      final localHealth = await loadFeedHealth(db, null);
      expect(localHealth, hasLength(1));
      expect(localHealth.single.title, 'Local');
      expect(localHealth.single.articleCount, 1);
      expect(localHealth.single.statusAt(now), FeedHealthStatus.noData);
      expect(localHealth.single.fetchDurationMs, isNull);
      expect(localHealth.single.isSlow, isFalse);
    });

    test('tracks consecutive failures per account and resets on success',
        () async {
      final now = DateTime.now();
      final account1Feed = await insertFeed(
          title: 'Account 1',
          url: 'https://example.com/1',
          accountId: 1,
          lastFetched: now);
      await insertItems(
          feedId: account1Feed, accountId: 1, count: 1, readCount: 0);
      final account2Feed = await insertFeed(
          title: 'Account 2',
          url: 'https://example.com/2',
          accountId: 2,
          lastFetched: now);
      await insertItems(
          feedId: account2Feed, accountId: 2, count: 1, readCount: 1);

      final feedDs = FeedLocalDataSource(db: db);
      for (var i = 0; i < FeedHealth.consecutiveFailureThreshold; i++) {
        await feedDs.recordFetchFailure(account1Feed);
      }

      final account1 = await loadFeedHealth(db, 1);
      expect(account1.single.consecutiveFailures,
          FeedHealth.consecutiveFailureThreshold);
      expect(account1.single.statusAt(now), FeedHealthStatus.fetchFailed);

      final account2 = await loadFeedHealth(db, 2);
      expect(account2.single.consecutiveFailures, 0);
      expect(account2.single.statusAt(now), FeedHealthStatus.healthy);

      await feedDs.updateLastFetched(account1Feed);
      final reset = await loadFeedHealth(db, 1);
      expect(reset.single.consecutiveFailures, 0);
      expect(reset.single.lastFetched, isNotNull);
      expect(reset.single.statusAt(DateTime.now()), FeedHealthStatus.healthy);
    });
  });
}
