import 'package:drift/drift.dart' show Value;
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/services/reading_goal_service.dart';
import 'package:reeder/features/history/reading_goal.dart';
import 'package:reeder/features/history/usage_meter.dart';
import 'package:reeder/features/settings/reading_settings_page.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/providers/account_provider.dart';

void main() {
  late AppDatabase db;
  late DateTime now;
  late UsageMeter meter;
  late ReadingGoalService service;

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    now = DateTime(2026, 12, 13, 10);
    meter = UsageMeter(() => now);
    service = ReadingGoalService(now: () => now);
    await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'News', feedUrl: 'news', createdAt: now, updatedAt: now));
    await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
        feedId: 1,
        title: 'Story',
        url: 'story',
        isRead: const Value(false),
        createdAt: now,
        fetchedAt: now,
        publishedAt: now));
  });

  tearDown(() async {
    await AppDatabase.shutdown();
  });

  Future<void> read(int id, Duration time, {double progress = 0.2}) async {
    meter.start(id, null, 1, article: (id: id, progress: () => progress));
    now = now.add(time);
    await meter.stop(id);
  }

  test('goal defaults to reminder off and persists through a new service',
      () async {
    final initial = await service.load(null);
    expect(initial.dailyMinutes, ReadingGoalService.defaultDailyMinutes);
    expect(initial.reminderEnabled, isFalse);

    await service.save(null,
        const ReadingGoalSettings(dailyMinutes: 45, reminderEnabled: true));
    final reloaded = await ReadingGoalService(now: () => now).load(null);
    expect(reloaded.dailyMinutes, 45);
    expect(reloaded.reminderEnabled, isTrue);
    final rows = await db.select(db.homeEntries).get();
    expect(rows.single.scope, 0);
    expect(rows.single.name, 'reading_goal:45:1');
  });

  test('goal preferences and today progress stay isolated per account',
      () async {
    await service.save(null, const ReadingGoalSettings(dailyMinutes: 15));
    await service.save(
        7, const ReadingGoalSettings(dailyMinutes: 45, reminderEnabled: true));
    await db.customStatement(
        "INSERT INTO usage_totals(scope,feed_id,day,read_ms) VALUES(0,1,'2026-12-12',999000)");
    await db.customStatement(
        "INSERT INTO usage_totals(scope,feed_id,day,read_ms) VALUES(0,1,'2026-12-13',600000)");
    await db.customStatement(
        "INSERT INTO usage_totals(scope,feed_id,day,read_ms) VALUES(7,2,'2026-12-13',2700000)");

    final local = await service.todayProgress(null);
    expect(local.readMinutes, 10);
    expect(local.goalMinutes, 15);
    expect(local.completed, isFalse);

    final other = await service.todayProgress(7);
    expect(other.readMinutes, 45);
    expect(other.goalMinutes, 45);
    expect(other.completed, isTrue);
    expect((await service.load(null)).reminderEnabled, isFalse);
    expect((await service.load(7)).reminderEnabled, isTrue);
  });

  test(
      'bulk mark-read, saved positions, background time and listening do not count',
      () async {
    await service.save(null, const ReadingGoalSettings(dailyMinutes: 10));
    await read(1, const Duration(minutes: 4));

    await (db.update(db.feedItems)..where((t) => t.isRead.equals(false)))
        .write(const FeedItemsCompanion(isRead: Value(true)));
    await db.customStatement(
        "INSERT INTO reading_history VALUES (1,'2026-12-13',1)");
    await db.customStatement(
        'INSERT INTO reading_positions VALUES (1,1.0,NULL,0,0,1)');
    var progress = await service.todayProgress(null);
    expect(progress.readMinutes, 4);

    now = now.add(const Duration(hours: 2));
    expect((await service.todayProgress(null)).readMinutes, 4);

    meter.start(1, null, 1, listening: true);
    now = now.add(const Duration(minutes: 15));
    await meter.stop(1);
    progress = await service.todayProgress(null);
    expect(progress.readMinutes, 4);
    expect(progress.completed, isFalse);

    await read(1, const Duration(seconds: 30), progress: 1);
    expect((await service.todayProgress(null)).readMs,
        4 * Duration.millisecondsPerMinute + 30000);
  });

  test('today progress reports fraction, remaining time and completion state',
      () async {
    await service.save(null, const ReadingGoalSettings(dailyMinutes: 10));
    await db.customStatement(
        "INSERT INTO usage_totals(scope,feed_id,day,read_ms) VALUES(0,1,'2026-12-13',599000)");
    var progress = await service.todayProgress(null);
    expect(progress.readMinutes, 9);
    expect(progress.completed, isFalse);
    expect(progress.remainingMinutes, 1);
    expect(progress.fraction, closeTo(599000 / 600000, 1e-9));

    await db.customStatement(
        "UPDATE usage_totals SET read_ms=600000 WHERE scope=0");
    progress = await service.todayProgress(null);
    expect(progress.readMinutes, 10);
    expect(progress.completed, isTrue);
    expect(progress.remainingMinutes, 0);
    expect(progress.fraction, 1);
  });

  test(
      'completion reminder stays off by default and fires once per day when on',
      () async {
    await db.customStatement(
        "INSERT INTO usage_totals(scope,feed_id,day,read_ms) VALUES(0,1,'2026-12-13',1200000)");
    await service.save(null, const ReadingGoalSettings(dailyMinutes: 10));
    expect(await service.claimCompletionReminder(null), isNull);

    await service.save(null,
        const ReadingGoalSettings(dailyMinutes: 10, reminderEnabled: true));
    final claims = await Future.wait(List.generate(
        8, (_) => service.claimCompletionReminder(null)));
    expect(claims.whereType<ReadingGoalProgress>().single.completed, isTrue);
    expect(await service.claimCompletionReminder(null), isNull);

    now = now.add(const Duration(days: 1));
    expect(await service.claimCompletionReminder(null), isNull);
    await db.customStatement(
        "INSERT INTO usage_totals(scope,feed_id,day,read_ms) VALUES(0,1,'2026-12-14',1200000)");
    expect((await service.claimCompletionReminder(null))!.completed, isTrue);
    final notified = (await db.select(db.homeEntries).get())
        .where((row) => row.name.startsWith('reading_goal_notified:'))
        .toList();
    expect(
        notified.map((row) => row.name), ['reading_goal_notified:2026-12-14']);
  });

  testWidgets('goal card shows progress and completion state in both locales',
      (tester) async {
    Widget build(Locale locale, ReadingGoalProgress progress) => ReederTheme(
          data: lightTheme,
          child: CupertinoApp(
            locale: locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Center(
              child: SizedBox(
                width: 320,
                child: ReadingGoalCard(progress: progress),
              ),
            ),
          ),
        );

    await tester.pumpWidget(build(
      const Locale('en'),
      const ReadingGoalProgress(readMs: 360000, goalMinutes: 10),
    ));
    expect(find.text('Today’s reading progress'), findsOneWidget);
    expect(find.text('6 of 10 min read'), findsOneWidget);
    expect(find.text('4 min to go'), findsOneWidget);

    await tester.pumpWidget(build(
      const Locale('zh'),
      const ReadingGoalProgress(readMs: 600000, goalMinutes: 10),
    ));
    expect(find.text('今日阅读进度'), findsOneWidget);
    expect(find.text('今日目标已完成'), findsOneWidget);
    expect(find.text('已读 10 / 10 分钟'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reading settings edits the active account goal and reminder',
      (tester) async {
    final container = ProviderContainer(overrides: [
      usageMeterProvider.overrideWithValue(meter),
      activeAccountIdProvider.overrideWith((ref) async => 7),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: ReederTheme(
        data: lightTheme,
        child: const CupertinoApp(
          locale: Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ReadingSettingsPage(),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect((await service.load(7)).reminderEnabled, isFalse);
    await tester.drag(find.byType(ListView), const Offset(0, -800));
    await tester.pumpAndSettle();
    expect(find.text('DAILY READING GOAL'), findsOneWidget);
    expect(find.text('Goal reminder'), findsOneWidget);
    expect(find.text('20 min'), findsOneWidget);

    await tester.ensureVisible(find.text('Daily goal'));
    await tester.tap(find.text('Daily goal'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('30 min'));
    await tester.pumpAndSettle();
    expect((await service.load(7)).dailyMinutes, 30);

    await tester.ensureVisible(find.text('Goal reminder'));
    await tester.tap(find.text('Goal reminder'));
    await tester.pumpAndSettle();
    expect((await service.load(7)).reminderEnabled, isTrue);
    expect((await service.load(null)).reminderEnabled, isFalse);
    expect(tester.takeException(), isNull);
  });
}
