import 'package:drift/drift.dart' show Value;
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/features/history/reading_report_card.dart';
import 'package:reeder/features/history/usage_meter.dart';
import 'package:reeder/l10n/app_localizations.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late DateTime now;

  late UsageMeter meter;

  Future<void> read(int id, double progress, int seconds,
      {int feed = 1, int? account, bool listening = false}) async {
    meter.start(id, account, feed,
        article: (id: id, progress: () => progress), listening: listening);
    now = now.add(Duration(seconds: seconds));
    await meter.stop(id);
  }

  Future<ReadingReport> report([int? account]) =>
      container.refresh(readingReportProvider(account).future);

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    now = DateTime(2026, 12, 13, 12);
    meter = UsageMeter(() => now);
    container = ProviderContainer(overrides: [
      usageMeterProvider.overrideWithValue(meter),
    ]);
    for (final feed in ['News', 'Blog', 'Other']) {
      await db.into(db.feeds).insert(FeedsCompanion.insert(
            title: feed,
            feedUrl: feed,
            accountId: Value(feed == 'Other' ? 7 : null),
            createdAt: now,
            updatedAt: now,
          ));
    }
    for (var id = 1; id <= 5; id++) {
      await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
            feedId: id <= 3 ? 1 : id - 2,
            title: 'Story $id',
            url: 'story-$id',
            accountId: Value(id == 5 ? 7 : null),
            wordCount: const Value(1000),
            isRead: const Value(true),
            publishedAt: now,
            fetchedAt: now,
            createdAt: now,
          ));
    }
  });

  tearDown(() async {
    container.dispose();
    await AppDatabase.shutdown();
  });

  test('visits, bulk read flags and saved positions do not prove reading',
      () async {
    await db.customStatement(
        "INSERT INTO reading_history VALUES (1,'2026-12-13',1)");
    await db.customStatement(
        'INSERT INTO reading_positions VALUES (1,0.98,NULL,0,0,1)');
    final empty = await report();
    expect(empty.streakDays, 0);
    expect(empty.hourly, everyElement(0));
    expect(empty.completionRate, 0);
    await read(2, 0, 60);
    await read(1, 1, 1);
    await read(3, 1, 30, listening: true);
    final brief = await report();
    expect(brief.completed, 0);
    expect(brief.words, 0);
    expect(brief.hourly[12], 61000);
  });

  test(
      'per-article time and furthest progress accumulate without counting rereads twice',
      () async {
    await read(1, .95, 5);
    await read(1, .2, 5);
    await read(2, .4, 25);
    await read(3, 1, 1);
    await read(4, 0, 15, feed: 2);
    await read(5, 1, 60, feed: 3, account: 7);
    final local = await report();
    expect(local.completed, 1);
    expect(local.started, 2);
    expect(local.completionRate, .5);
    expect(local.words, 1350);
    expect(local.feedRanking.map((feed) => feed.title), ['News', 'Blog']);
    expect(local.feedRanking.first.readMs, 36000);
    expect(local.hourly[12], 51000);
    final other = await report(7);
    expect(other.words, 1000);
    expect(other.completionRate, 1);
    expect(other.feedRanking.single.title, 'Other');
    expect(other.hourly[12], 60000);
    await meter.clear(null);
    expect((await report()).words, 0);
    expect((await report()).hourly, everyElement(0));
    expect((await report(7)).words, 1000);
    await db.customStatement(
        'INSERT INTO sync_accounts(id,service_type,created_at) VALUES (7,0,1)');
    await db.delete(db.syncAccounts).go();
    expect((await report(7)).hourly, everyElement(0));
    expect((await report(7)).completed, 0);
  });

  test(
      'foreground time splits across local hours and midnight, visits do not fill streak gaps',
      () async {
    await db.customStatement(
        "INSERT INTO reading_history VALUES (1,'2026-12-12',1)");
    await read(1, .9, 15);
    now = DateTime(2026, 12, 13, 23, 59, 55);
    await read(2, 1, 20);
    final result = await report();
    expect(result.hourly[23], 5000);
    expect(result.hourly[0], 15000);
    expect(result.streakDays, 2);
    await (db.delete(db.feedItems)..where((a) => a.id.equals(2))).go();
    expect((await report()).completed, 1);
    await db.clearAll();
    expect((await report()).hourly, everyElement(0));
    expect((await report()).words, 0);
  });

  test('365 reading days are consecutive across calendar boundaries', () async {
    await db.customStatement('''
      WITH RECURSIVE days(day) AS (
        VALUES('2025-12-14') UNION ALL
        SELECT date(day, '+1 day') FROM days WHERE day < '2026-12-13')
      INSERT INTO usage_totals(scope,feed_id,day,read_ms)
      SELECT 0,1,day,10000 FROM days''');
    final result = await report();
    expect(result.streakDays, 365);
    expect(result.feedRanking.single.readMs, 3650000);
    expect(result.completed, 0);
    expect(result.hourly, everyElement(0));
  });

  test('streak stops at gaps and counts through yesterday', () {
    expect(
      readingStreak(
        {
          DateTime.utc(2026, 12, 13),
          DateTime.utc(2026, 12, 12),
          DateTime.utc(2026, 12, 10),
        },
        DateTime.utc(2026, 12, 13),
      ),
      2,
    );
    expect(
      readingStreak(
        {DateTime.utc(2026, 12, 12), DateTime.utc(2026, 12, 11)},
        DateTime.utc(2026, 12, 13),
      ),
      2,
    );
    expect(
      readingStreak({DateTime.utc(2026, 12, 11)}, DateTime.utc(2026, 12, 13)),
      0,
    );
  });

  testWidgets(
      'report card shows completion rate, streak, ranking and hour bars',
      (tester) async {
    await read(1, .95, 300);
    await read(2, .4, 300);
    final data = await report();
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pumpWidget(ReederTheme(
      data: lightTheme,
      child: CupertinoApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ReadingReportCard(report: data),
      ),
    ));
    expect(find.text('Completion rate'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
    expect(find.text('Consecutive reading days'), findsOneWidget);
    expect(find.text('1350'), findsOneWidget);
    expect(find.text('Feed ranking'), findsOneWidget);
    expect(find.text('News'), findsOneWidget);
    expect(find.text('10:00'), findsOneWidget);
    expect(find.text('Reading by time of day'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
