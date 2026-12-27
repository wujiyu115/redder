import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/models/feed_item.dart';
import 'package:reeder/data/services/article_mutes.dart';
import 'package:reeder/features/podcast_player/episode_queue.dart';
import 'package:reeder/features/podcast_player/listen_plan.dart';

void main() {
  late AppDatabase db;
  final now = DateTime(2026, 12, 28, 8);

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
  });

  tearDown(() async {
    await AppDatabase.shutdown();
  });

  Future<int> addFeed(String title, {int? account, int sortOrder = 0}) {
    return db.into(db.feeds).insert(FeedsCompanion.insert(
        title: title,
        feedUrl: 'feed-$title-${account ?? 0}',
        accountId: Value(account),
        sortOrder: Value(sortOrder),
        createdAt: now,
        updatedAt: now));
  }

  Future<int> addEpisode(int feedId, String title,
      {String? audioUrl = 'https://example.test/episode.mp3',
      int? duration = 1800,
      int? account,
      DateTime? publishedAt,
      String? summary,
      String? author}) {
    return db.into(db.feedItems).insert(FeedItemsCompanion.insert(
          feedId: feedId,
          title: title,
          summary: Value(summary),
          author: Value(author),
          url: 'https://example.test/$title',
          audioUrl: Value(audioUrl),
          audioDuration: Value(duration),
          contentType: const Value(ContentType.audio),
          accountId: Value(account),
          publishedAt: publishedAt ?? now,
          fetchedAt: now,
          createdAt: now,
        ));
  }

  test('effective speed uses show override, global fallback and clamps', () {
    expect(ListenPlanService.effectiveSpeed(null, 1.5), 1.5);
    expect(ListenPlanService.effectiveSpeed(1.25, 2.0), 1.25);
    expect(ListenPlanService.effectiveSpeed(5.0, 1.0), 3.0);
    expect(ListenPlanService.effectiveSpeed(0.1, 1.0), 0.5);
    expect(ListenPlanService.effectiveSpeed(0, 1.0), 1.0);
  });

  test('generates commute episodes by remaining time, speed and priority',
      () async {
    final alpha = await addFeed('Alpha', sortOrder: 0);
    final beta = await addFeed('Beta', sortOrder: 1);
    await db.into(db.podcastPreferences).insert(PodcastPreferencesCompanion(
        feedId: Value(beta), speed: const Value(1.5)));
    final a = await addEpisode(alpha, 'Alpha long', duration: 1800);
    final b = await addEpisode(beta, 'Beta half', duration: 1200);
    final c = await addEpisode(beta, 'Beta too long', duration: 2400);
    await db.into(db.listeningPositions).insert(EpisodeProgress(
        articleId: b,
        positionMs: 600000,
        durationMs: 1200000,
        completed: false,
        updatedMs: 1));
    // Neither a non-commute episode nor a finished one may be picked.
    await addEpisode(alpha, 'Short clip', duration: 300);
    final finished = await addEpisode(alpha, 'Finished');
    await db.into(db.listeningPositions).insert(EpisodeProgress(
        articleId: finished,
        positionMs: 1800000,
        durationMs: 1800000,
        completed: true,
        updatedMs: 1));

    final plan = await ListenPlanService(null, globalSpeed: 2.0).generate(25,
        priorities: {beta: ListenPriorityStore.high});

    expect(plan.candidateCount, 3);
    expect(plan.shows.map((show) => show.feedId), [beta, alpha]);
    expect(plan.episodes.map((episode) => episode.articleId), [b, a]);
    final selectedB = plan.episodes.first;
    expect(selectedB.remainingSeconds, 600);
    expect(selectedB.speed, 1.5);
    expect(selectedB.listenSeconds, 400);
    expect(selectedB.priority, ListenPriorityStore.high);
    final selectedA = plan.episodes.last;
    expect(selectedA.remainingSeconds, 1800);
    expect(selectedA.speed, 2.0);
    expect(selectedA.listenSeconds, 900);
    expect(selectedA.priority, 0);
    expect(plan.episodes.any((episode) => episode.articleId == c), isFalse);
  });

  test('priority order changes selection when the budget is tight', () async {
    final alpha = await addFeed('Alpha', sortOrder: 0);
    final beta = await addFeed('Beta', sortOrder: 1);
    final a = await addEpisode(alpha, 'Alpha', duration: 1800);
    final b = await addEpisode(beta, 'Beta', duration: 1800);

    final normal =
        await ListenPlanService(null).generate(30, priorities: const {});
    expect(normal.episodes.map((e) => e.articleId), [a]);

    final prioritized = await ListenPlanService(null)
        .generate(30, priorities: {beta: ListenPriorityStore.high});
    expect(prioritized.episodes.map((e) => e.articleId), [b]);
  });

  test('account isolation, queue exclusion, mutes and empty state', () async {
    final localFeed = await addFeed('Local');
    final otherFeed = await addFeed('Other', account: 2);
    final localEpisode = await addEpisode(localFeed, 'Local episode');
    await addEpisode(otherFeed, 'Other episode', account: 2);

    expect(
        (await ListenPlanService(null).generate(30))
            .episodes
            .map((e) => e.articleId),
        [localEpisode]);
    expect(
        (await ListenPlanService(2).generate(30))
            .episodes
            .map((e) => e.title),
        ['Other episode']);

    await EpisodeQueue(null).appendAll([localEpisode]);
    final queued = await ListenPlanService(null).generate(30);
    expect(queued.candidateCount, 0);
    expect(queued.episodes, isEmpty);

    await EpisodeQueue(null).clear();
    await ArticleMuteStore.muteKeyword(null, 'local', const Duration(days: 1));
    final muted = await ListenPlanService(null).generate(30);
    expect(muted.candidateCount, 0);
  });

  test('priorities persist per account without a schema change', () async {
    await ListenPriorityStore.save(null, {1: 1});
    await ListenPriorityStore.save(2, {3: 1, 4: 0});

    expect(await ListenPriorityStore.load(null), {1: 1});
    expect(await ListenPriorityStore.load(2), {3: 1});
    expect(await ListenPriorityStore.load(3), isEmpty);

    await ListenPriorityStore.save(2, {3: 0});
    expect(await ListenPriorityStore.load(2), isEmpty);
    expect(await ListenPriorityStore.load(null), {1: 1});
  });

  test('appendAll keeps the manual queue and skips duplicates atomically',
      () async {
    final feed = await addFeed('Show');
    final a = await addEpisode(feed, 'A');
    final b = await addEpisode(feed, 'B');
    final c = await addEpisode(feed, 'C');
    final otherFeed = await addFeed('Other', account: 2);
    final other = await addEpisode(otherFeed, 'Other', account: 2);

    final queue = EpisodeQueue(null);
    await queue.add(a, first: false);
    await queue.appendAll([c, a, b, c]);

    expect((await queue.entries()).map((e) => e.id), [a, c, b]);

    await expectLater(queue.appendAll([b, other]), throwsStateError);
    expect((await queue.entries()).map((e) => e.id), [a, c, b]);
    expect(await EpisodeQueue(2).entries(), isEmpty);
  });
}
