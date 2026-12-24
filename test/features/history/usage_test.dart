import 'package:drift/drift.dart' show Value;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/router/app_router.dart';
import 'package:reeder/data/models/feed_item.dart';
import 'package:reeder/data/services/podcast_service.dart';
import 'package:reeder/features/article_detail/widgets/reading_progress.dart';
import 'package:reeder/features/history/reading_stats.dart';
import 'package:reeder/features/history/usage_meter.dart';
import 'package:reeder/features/podcast_player/podcast_controller.dart';
import 'package:reeder/features/source_list/source_list_page.dart';
import 'package:reeder/l10n/app_localizations.dart';
import '../podcast_player/listening_progress_test.dart' show FakeAudio;

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late FakeAudio player;
  late DateTime now;
  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    now = DateTime(2026, 12, 13, 23, 59, 55);
    player = FakeAudio();
    container = ProviderContainer(overrides: [
      usageMeterProvider.overrideWithValue(UsageMeter(() => now)),
      podcastServiceProvider.overrideWithValue(player)
    ]);
    await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'News', feedUrl: 'news', createdAt: now, updatedAt: now));
    for (final audio in [false, true]) {
      await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Title',
          url: 'story$audio',
          isStarred: const Value(true),
          content: const Value('read this'),
          contentType: Value(audio ? ContentType.audio : ContentType.article),
          audioUrl: Value(audio ? 'https://example.test/a.mp3' : null),
          createdAt: now,
          fetchedAt: now,
          publishedAt: now));
    }
  });
  tearDown(() async {
    container.dispose();
    await player.events.close();
    await AppDatabase.shutdown();
  });
  testWidgets(
      'only visible foreground reading counts, split at local Monday, clearing preserves history',
      (tester) async {
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    final t = AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    final router = container.read(appRouterProvider);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    router.push('/timeline/articles/article/1');
    await tester.pumpAndSettle();
    now = now.add(const Duration(seconds: 12));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = now.add(const Duration(hours: 1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    now = now.add(const Duration(seconds: 3));
    router.push('/history');
    await tester.pumpAndSettle();
    now = now.add(const Duration(minutes: 30));
    await tester.tap(find.bySemanticsLabel(t.usageStats));
    await tester.pumpAndSettle();
    expect(find.text('2026-12-13'), findsOneWidget);
    expect(find.text('2026-12-14'), findsOneWidget);
    await tester.tap(find.text(t.byWeek));
    await tester.pumpAndSettle();
    expect(find.text('2026-12-07'), findsOneWidget);
    await tester.tap(find.text(t.feeds));
    await tester.pumpAndSettle();
    expect(find.textContaining('0:15'), findsOneWidget);
    final report = await container.read(readingReportProvider(null).future);
    expect(report.completed, 1); // The full short article fits on screen.
    expect(report.hourly[23], 5000);
    expect(report.hourly[0], 7000);
    expect(report.hourly[1], 3000);
    await tester.tap(find.bySemanticsLabel(t.clear));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.clear));
    await tester.pumpAndSettle();
    expect(await db.customSelect('SELECT * FROM usage_totals').get(), isEmpty);
    expect((await db.select(db.feedItems).get()).first.isStarred, isTrue);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('Title'), findsOneWidget);
  });
  testWidgets('scrolling to the end counts after removing the resume position',
      (tester) async {
    await (db.update(db.feedItems)..where((a) => a.id.equals(1))).write(
        FeedItemsCompanion(
            content: Value('<p>Long article</p>' * 80),
            wordCount: const Value(160)));
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    container.read(appRouterProvider).push('/timeline/articles/article/1');
    await tester.pumpAndSettle();
    final view = find.byType(ReadingProgress);
    final scroll = tester.widget<ReadingProgress>(view).controller;
    expect(scroll.position.maxScrollExtent, greaterThan(0));
    now = now.add(const Duration(seconds: 20));
    for (var i = 0; i < 4 && scroll.position.extentAfter > 1; i++) {
      await tester.drag(view, Offset(0, -scroll.position.extentAfter - 100));
      await tester.pumpAndSettle();
    }
    expect(scroll.position.extentAfter, lessThanOrEqualTo(1));
    expect(await db.select(db.readingPositions).get(), isEmpty);
    final report = await container.read(readingReportProvider(null).future);
    expect(report.completed, 1);
    expect(report.words, 160);
  });

  test('reading buckets include leap day, use Monday and exclude future days',
      () {
    final today = DateTime.utc(2024, 2, 29);
    final daily = {
      DateTime.utc(2023, 12, 31): 1000,
      DateTime.utc(2024, 1, 1): 2000,
      DateTime.utc(2024, 2, 25): 3000,
      today: 4000,
      DateTime.utc(2024, 3, 1): 5000
    };
    final week = ReadingPeriod(StatsPeriod.week, today, today, daily);
    expect(week.values, [0, 0, 0, 4000, 0, 0, 0]);
    expect(week.average, 1000);
    final month = ReadingPeriod(StatsPeriod.month, today, today, daily);
    expect(month.values.length, 29);
    expect(month.total, 7000);
    expect(month.active, 2);
    expect(month.shift(1), DateTime.utc(2024, 3));
    final year = ReadingPeriod(StatsPeriod.year, today, today, daily);
    expect(year.elapsed, 60);
    expect(year.values.take(3), [2000, 7000, 0]);
    expect(year.average, 150);
    expect(year.shift(-1), DateTime.utc(2023));
  });

  testWidgets(
      'article opens this account’s calendar with current time flushed and no listening time',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await db.customStatement(
        "INSERT INTO usage_totals(scope,feed_id,day,read_ms,listen_ms) VALUES (0,1,'2026-12-06',60000,0),(0,1,'2026-12-13',0,900000),(7,1,'2026-12-13',700000,0)");
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    final t = AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    final router = container.read(appRouterProvider);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    router.push('/timeline/articles/article/1');
    await tester.pumpAndSettle();
    now = now.add(const Duration(seconds: 3));
    await tester.tap(find.text(t.readingTools));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.readingStats));
    await tester.pumpAndSettle();
    expect(find.text(t.statsSeconds(3)), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(t.statsPrevious).first);
    await tester.pumpAndSettle();
    expect(find.text(t.statsMinutes(1)), findsOneWidget);
    await tester.tap(find.text(t.statsMonth));
    await tester.pumpAndSettle();
    expect(find.textContaining(t.statsActiveDays(2)), findsOneWidget);
    await tester.tap(find.text(t.statsYear));
    await tester.pumpAndSettle();
    expect(find.text(t.statsMinutes(1)), findsOneWidget);
    now = now.add(const Duration(minutes: 10));
    await tester.tap(find.bySemanticsLabel(t.usageStats));
    await tester.pumpAndSettle();
    expect(find.textContaining('0:03'), findsOneWidget);
    expect(find.textContaining('15:00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('speed, seeking and paused time do not inflate listening time',
      (tester) async {
    final controller = container.read(podcastControllerProvider.notifier);
    await controller.playEpisode(
        episode: (await db.select(db.feedItems).get()).last);
    await player.setShowSpeed(2);
    now = now.add(const Duration(seconds: 3));
    player.advance(const Duration(minutes: 22, seconds: 18));
    await controller.pause();
    now = now.add(const Duration(minutes: 3));
    await controller.resume();
    now = now.add(const Duration(seconds: 7));
    await controller.stop();
    await tester.pumpAndSettle();
    final stats =
        await container.read(usageProvider((null, UsageGroup.feed)).future);
    expect(stats.single.listen, 10000);
    expect(stats.single.read, 0);
    expect(await container.read(usageProvider((7, UsageGroup.day)).future),
        isEmpty);
    await container.read(usageMeterProvider).clear(null);
    expect((await db.select(db.listeningPositions).getSingle()).positionMs,
        1338000);
    await tester.pumpAndSettle();
  });
}
