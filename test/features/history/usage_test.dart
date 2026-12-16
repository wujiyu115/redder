import 'package:drift/drift.dart' show Value;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/router/app_router.dart';
import 'package:reeder/data/models/feed_item.dart';
import 'package:reeder/data/services/podcast_service.dart';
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
