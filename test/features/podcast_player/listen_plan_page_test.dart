import 'package:drift/drift.dart' show Value;
import 'package:flutter/cupertino.dart' show CupertinoIcons, CupertinoPageRoute;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/models/feed_item.dart';
import 'package:reeder/features/podcast_player/episode_queue.dart';
import 'package:reeder/features/podcast_player/listen_plan.dart';
import 'package:reeder/features/podcast_player/listen_plan_page.dart';
import 'package:reeder/features/podcast_player/listen_plan_schedule.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/providers/settings_provider.dart';
import 'package:reeder/shared/widgets/reeder_scaffold.dart';

class _Host extends StatelessWidget {
  const _Host({required this.account});

  final int? account;

  @override
  Widget build(BuildContext context) => ReederScaffold(
          body: Center(
        child: GestureDetector(
          key: const ValueKey('open-plan'),
          onTap: () => Navigator.of(context).push(CupertinoPageRoute<bool>(
              builder: (_) => ListenPlanPage(account: account))),
          child: const Text('open'),
        ),
      ));
}

Widget _app(ProviderContainer container, Widget home,
        {Locale locale = const Locale('en')}) =>
    UncontrolledProviderScope(
      container: container,
      child: ReederTheme(
        data: lightTheme,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: locale,
          home: home,
        ),
      ),
    );

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late int feedId;
  final now = DateTime(2026, 12, 28, 8);

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    container = ProviderContainer();
    feedId = await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Show', feedUrl: 'show', createdAt: now, updatedAt: now));
  });

  tearDown(() async {
    container.dispose();
    await AppDatabase.shutdown();
  });

  Future<int> addEpisode(String title,
      {int duration = 900, int minutesAgo = 0, int? showId}) {
    final published = now.subtract(Duration(minutes: minutesAgo));
    return db.into(db.feedItems).insert(FeedItemsCompanion.insert(
          feedId: showId ?? feedId,
          title: title,
          url: 'https://example.test/$title',
          audioUrl: Value('https://example.test/$title.mp3'),
          audioDuration: Value(duration),
          contentType: const Value(ContentType.audio),
          publishedAt: published,
          fetchedAt: now,
          createdAt: now,
        ));
  }

  testWidgets('preview edits stay local until confirming append',
      (tester) async {
    await addEpisode('A', minutesAgo: 0);
    await addEpisode('B', minutesAgo: 1);

    await tester.pumpWidget(_app(container, const _Host(account: null)));
    await tester.tap(find.byKey(const ValueKey('open-plan')));
    await tester.pumpAndSettle();

    expect(find.text('Listening mix'), findsOneWidget);
    expect(find.text('A'), findsOneWidget);
    expect(find.text('B'), findsOneWidget);
    expect(await EpisodeQueue(null).entries(), isEmpty);

    final gesture = await tester.startGesture(
        tester.getCenter(find.byIcon(CupertinoIcons.line_horizontal_3).first));
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(0, 16));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('B')).dy,
        lessThan(tester.getTopLeft(find.text('A')).dy));
    expect(await EpisodeQueue(null).entries(), isEmpty);

    await tester.tap(find.byIcon(CupertinoIcons.minus_circle).last);
    await tester.pumpAndSettle();
    expect(find.text('A'), findsNothing);
    expect(await EpisodeQueue(null).entries(), isEmpty);

    await tester.tap(find.text('Append to queue (1)'));
    await tester.pumpAndSettle();
    final entries = await EpisodeQueue(null).entries();
    expect(entries.map((entry) => entry.title), ['B']);
  });

  testWidgets('save, select and delete mixes without adding to the queue',
      (tester) async {
    final a = await addEpisode('A');
    await addEpisode('B', minutesAgo: 1);
    await tester.pumpWidget(_app(container, const _Host(account: null)));
    await tester.tap(find.byKey(const ValueKey('open-plan')));
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byIcon(CupertinoIcons.minus_circle).last);
    await tester.pumpAndSettle();
    await tap('Save as');
    await tap('Save');
    expect(find.text('Enter a unique name'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).at(1), 'Bus');
    await tester.enterText(find.byType(EditableText).last, '26:30');
    await tap('Save');
    expect(find.text('Use a time like 07:30'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).last, '08:15');
    await tap('Save');
    final saved = (await ListenPlanStore(null).list()).single;
    expect(saved.articleIds, [a]);
    expect(saved.minuteOfDay, 495);
    await tester.enterText(find.byType(EditableText).first, '45');
    await tap('Generate');
    expect(find.text('B'), findsOneWidget);
    await tap('Save as');
    await tester.enterText(find.byType(EditableText).at(1), 'Walk');
    await tap('Save');
    await tap('Saved mixes');
    await tap('Bus');
    expect(find.text('B'), findsNothing);
    expect(
        tester
            .widget<EditableText>(find.byType(EditableText).first)
            .controller
            .text,
        '30');
    await tap('Saved mixes');
    await tester.tap(find.byIcon(CupertinoIcons.trash).first);
    await tester.pumpAndSettle();
    await tap('Delete');
    expect((await ListenPlanStore(null).list()).single.name, 'Bus');
    expect(await EpisodeQueue(null).entries(), isEmpty);
  });

  testWidgets('opening catches up a daily draft and saves its manual edits',
      (tester) async {
    final a = await addEpisode('A');
    final b = await addEpisode('B', minutesAgo: 1);
    final store = ListenPlanStore(null);
    await store.save('Train', 30, [b], minuteOfDay: 0);
    await tester.pumpWidget(_app(container, const _Host(account: null)));
    await tester.tap(find.byKey(const ValueKey('open-plan')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Saved mixes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Train · Daily draft'));
    await tester.pumpAndSettle();
    expect(find.text('A'), findsOneWidget);
    await tester.tap(find.byIcon(CupertinoIcons.minus_circle).last);
    await tester.pumpAndSettle();
    final plan = (await store.list()).single;
    expect(plan.edited, isTrue);
    expect(plan.articleIds, [b]);
    expect(plan.draftIds, [a]);
    await tester.tap(find.byIcon(CupertinoIcons.minus_circle));
    await tester.pumpAndSettle();
    expect((await store.list()).single.draftIds, isEmpty);
    expect(find.textContaining('Mix changed.'), findsNothing);
    expect(await EpisodeQueue(null).entries(), isEmpty);
  });

  testWidgets(
      'cold start uses saved speed and shows scheduled mixes in Chinese on small screens',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final a = await addEpisode('A', duration: 1800);
    await container.read(settingsRepositoryProvider).setPlaybackSpeed(2);
    final store = ListenPlanStore(null);
    await store.save('通勤', 15, [], minuteOfDay: 0);
    await tester.pumpWidget(_app(container, const _Host(account: null),
        locale: const Locale('zh')));
    await tester.tap(find.byKey(const ValueKey('open-plan')));
    await tester.pumpAndSettle();
    expect((await store.list()).single.draftIds, [a]);
    await tester.tap(find.text('我的方案'));
    await tester.pumpAndSettle();
    expect(find.text('通勤 · 定时草案'), findsOneWidget);
    expect(find.text('15 分钟 · 每日 00:00'), findsOneWidget);
  });

  for (final delete in [false, true]) {
    testWidgets(
        'stale draft ${delete ? 'deletion' : 'edit'} reloads the new daily mix',
        (tester) async {
      final store = ListenPlanStore(null);
      final a = await addEpisode('A');
      await store.save('Bus', 15, [a], minuteOfDay: 0);
      await tester.pumpWidget(_app(container, const _Host(account: null)));
      await tester.tap(find.byKey(const ValueKey('open-plan')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Saved mixes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bus · Daily draft'));
      await tester.pumpAndSettle();
      expect(find.text('A'), findsOneWidget);
      if (delete) {
        await tester.tap(find.text('Saved mixes'));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(CupertinoIcons.trash).last);
        await tester.pumpAndSettle();
      }
      final b = await addEpisode('B', minutesAgo: -1);
      final today = DateTime.now();
      expect(
          await generateDueListenPlans(null,
              now: DateTime(today.year, today.month, today.day + 1)),
          1);
      await tester.tap(delete
          ? find.text('Delete')
          : find.byIcon(CupertinoIcons.minus_circle));
      await tester.pumpAndSettle();
      expect(find.textContaining('Mix changed.'), findsOneWidget);
      expect(find.text('B'), findsOneWidget);
      expect(find.text('A'), findsNothing);
      final refreshed = (await store.list()).single;
      expect(refreshed.draftIds, [b]);
      expect(refreshed.edited, isFalse);
      expect(refreshed.articleIds, [a]);
      expect(await EpisodeQueue(null).entries(), isEmpty);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(CupertinoIcons.minus_circle));
      await tester.pumpAndSettle();
      expect((await store.list()).single.draftIds, isEmpty);
    });
  }

  testWidgets('shows an empty state when no commute episodes exist',
      (tester) async {
    await addEpisode('Clip', duration: 120);

    await tester.pumpWidget(_app(container, const _Host(account: null)));
    await tester.tap(find.byKey(const ValueKey('open-plan')));
    await tester.pumpAndSettle();

    expect(find.text('No commute episodes available'), findsOneWidget);
    expect(find.text('Append to queue (0)'), findsNothing);
  });

  testWidgets('editing show priority persists and regenerates the plan',
      (tester) async {
    final betaFeed = await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Beta show',
        feedUrl: 'beta-show',
        createdAt: now,
        updatedAt: now));
    await addEpisode('Alpha', duration: 1500, minutesAgo: 0);
    await addEpisode('Beta', duration: 1500, minutesAgo: 1, showId: betaFeed);
    // Equal budget can only fit one 15-minute episode.
    await tester.pumpWidget(_app(container, const _Host(account: null)));
    await tester.tap(find.byKey(const ValueKey('open-plan')));
    await tester.pumpAndSettle();
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsNothing);

    await tester.tap(find.byIcon(CupertinoIcons.star));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Beta show'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Beta'), findsOneWidget);
    expect(find.text('Alpha'), findsNothing);
    expect(await ListenPriorityStore.load(null), {betaFeed: 1});
  });
}
