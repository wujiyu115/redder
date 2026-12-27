import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/models/feed_item.dart';
import 'package:reeder/features/podcast_player/episode_queue.dart';
import 'package:reeder/features/podcast_player/listen_plan.dart';
import 'package:reeder/features/podcast_player/listen_plan_schedule.dart';

void main() {
  final morning = DateTime(2026, 12, 28, 8);
  late AppDatabase db;
  late ListenPlanStore store;
  late int feed;

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    store = ListenPlanStore(null);
    feed = await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Show',
        feedUrl: 'show',
        createdAt: morning,
        updatedAt: morning));
  });
  tearDown(AppDatabase.shutdown);

  Future<int> episode(String name, {DateTime? published}) =>
      db.into(db.feedItems).insert(FeedItemsCompanion.insert(
          feedId: feed,
          title: name,
          url: 'https://test/$name',
          audioUrl: Value('https://test/$name.mp3'),
          audioDuration: const Value(1800),
          contentType: const Value(ContentType.audio),
          publishedAt: published ?? morning,
          fetchedAt: morning,
          createdAt: morning));

  test('named mixes round-trip per account with their own time and order',
      () async {
    final a = await episode('A');
    final b = await episode('B');
    final c = await episode('C');
    final first = await store.save(' Short ', 30, [a]);
    final second = await store.save('Long', 60, [b, a, b]);
    final other = ListenPlanStore(9);
    await other.save('Short', 10, [], minuteOfDay: 7);
    await expectLater(
        other.delete(first, draft: false), throwsA(isA<StaleListenPlan>()));
    expect(await hasActiveListenPlans(null), isFalse);
    expect(await hasActiveListenPlans(9), isTrue);
    final plans = await ListenPlanStore(null).list();
    expect(
        plans.map((p) => (p.name, p.minutes)), [('Long', 60), ('Short', 30)]);
    expect(plans.first.articleIds, [b, a]);
    await store.edit(second, [a, b], draft: false);
    final saved = (await store.list()).first;
    await EpisodeQueue(null).appendAll([a]);
    final restored = await ListenPlanService(null)
        .generate(saved.minutes, savedArticleIds: saved.articleIds);
    expect(restored.episodes.map((e) => e.articleId), [b]);
    expect(restored.episodes.map((e) => e.articleId), isNot(contains(c)));
    await store.delete(first, draft: false);
    expect((await store.list()).single.id, second.id);
    expect((await other.list()).single.name, 'Short');
  });

  test('due time is idempotent across callers and does not touch the queue',
      () async {
    final queued = await episode('Queue');
    await EpisodeQueue(null).appendAll([queued]);
    await episode('Expired',
        published: morning.subtract(const Duration(days: 4)));
    final a = await episode('A');
    final b = await episode('B');
    await store.save('Commute', 45, [a], minuteOfDay: 480, now: morning);
    await store.save('Manual', 30, [b]);
    Future<int> run(DateTime time) =>
        generateDueListenPlans(null, now: time, since: morning, globalSpeed: 2);
    expect(await run(morning.subtract(const Duration(minutes: 1))), 0);
    expect(await generateDueListenPlans(7, now: morning), 0);
    final counts = await Future.wait([run(morning), run(morning)]);
    expect(counts.reduce((a, b) => a + b), 1);
    expect(await run(morning.add(const Duration(hours: 3))), 0);
    final saved = await store.list();
    expect(saved.first.draftIds, isNull);
    expect(saved.last.articleIds, [a]);
    expect(saved.last.draftIds, [b, a]);
    expect(saved.last.lastRun, '2026-12-28');
    expect((await EpisodeQueue(null).entries()).map((e) => e.title), ['Queue']);
  });

  test('catch-up uses only the latest missed day and preserves edited drafts',
      () async {
    final a = await episode('A');
    final b = await episode('B');
    await store.save('Daily', 60, [a], minuteOfDay: 540, now: morning);
    expect(await generateDueListenPlans(null, now: morning), 0);
    final reopened = DateTime(2027, 1, 2, 7);
    expect(await generateDueListenPlans(null, now: reopened), 1);
    expect((await store.list()).single.lastRun, '2027-01-01');
    await store.edit((await store.list()).single, [a, b], draft: true);
    expect(await hasActiveListenPlans(null), isFalse);
    final next = DateTime(2027, 1, 2, 9);
    expect(await generateDueListenPlans(null, now: next), 0);
    final edited = (await store.list()).single;
    expect(edited.draftIds, [a, b]);
    expect(edited.articleIds, [a]);
    expect(edited.edited, isTrue);
    await store.delete(edited, draft: true);
    expect(await hasActiveListenPlans(null), isTrue);
    expect(await generateDueListenPlans(null, now: next), 1);
    expect((await store.list()).single.draftIds, [b, a]);
    final remaining =
        await store.delete((await store.list()).single, draft: true);
    expect(await generateDueListenPlans(null, now: next), 0);
    await store.delete(remaining!, draft: false);
    expect(await hasActiveListenPlans(null), isFalse);
    expect(await EpisodeQueue(null).entries(), isEmpty);
  });

  test('each daily mix uses its own budget and edit protection', () async {
    final a = await episode('A');
    final b = await episode('B');
    await store.save('Bus', 30, [a], minuteOfDay: 480, now: morning);
    await store.save('Train', 60, [a], minuteOfDay: 480, now: morning);
    expect(await generateDueListenPlans(null, now: morning), 2);
    final plans = await store.list();
    expect(plans.first.draftIds, [b, a]);
    expect(plans.last.draftIds, [b]);
    await store.edit(plans.last, [], draft: true);
    final c = await episode('C');
    expect(
        await generateDueListenPlans(null, now: DateTime(2026, 12, 29, 8)), 1);
    final updated = await store.list();
    expect(updated.first.draftIds, [c, b]);
    expect(updated.last.draftIds, isEmpty);
    expect(updated.last.articleIds, [a]);
  });

  test('old snapshots cannot overwrite or delete a newly generated draft',
      () async {
    final a = await episode('A');
    await store.save('Daily', 30, [a], minuteOfDay: 480, now: morning);
    await generateDueListenPlans(null, now: morning);
    final old = (await store.list()).single;
    expect(old.draftIds, [a]);
    final b = await episode('B');
    await generateDueListenPlans(null, now: DateTime(2026, 12, 29, 8));
    final revision = listenPlanScheduleRevision.value;
    for (final draft in [true, false]) {
      await expectLater(
          store.edit(old, [], draft: draft), throwsA(isA<StaleListenPlan>()));
      await expectLater(
          store.delete(old, draft: draft), throwsA(isA<StaleListenPlan>()));
    }
    expect(listenPlanScheduleRevision.value, revision);
    final current = (await store.list()).single;
    expect(current.draftIds, [b]);
    expect(current.articleIds, [a]);
    expect(current.edited, isFalse);
    expect(current.lastRun, '2026-12-29');
    final edited = await store.edit(current, [], draft: true);
    await expectLater(
        store.delete(current, draft: true), throwsA(isA<StaleListenPlan>()));
    await store.delete(edited, draft: true);
    expect((await store.list()).single.draftIds, isNull);
  });

  test('invalid or corrupt records do not block other plans', () async {
    await db.into(db.homeEntries).insert(
        HomeEntriesCompanion.insert(scope: 0, name: 'listen-plan:{broken'));
    await expectLater(store.save(' ', 15, []), throwsArgumentError);
    await expectLater(store.save('x', 0, []), throwsRangeError);
    await expectLater(
        store.save('x', 30, [], minuteOfDay: 1440), throwsRangeError);
    await store.save('Midnight', 15, [], minuteOfDay: 0, now: morning);
    expect(await generateDueListenPlans(null, now: morning), 1);
    expect((await store.list()).single.draftIds, isEmpty);
  });
}
