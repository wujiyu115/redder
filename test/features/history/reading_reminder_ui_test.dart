import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/services/excerpt_review_service.dart';
import 'package:reeder/data/services/reading_goal_service.dart';
import 'package:reeder/features/excerpts/daily_review_page.dart';
import 'package:reeder/features/excerpts/excerpts.dart';
import 'package:reeder/features/settings/reading_settings_page.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/providers/account_provider.dart';

Widget _page(Widget child) => ProviderScope(
      overrides: [activeAccountIdProvider.overrideWith((ref) async => null)],
      child: ReederTheme(
        data: lightTheme,
        child: CupertinoApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: child,
        ),
      ),
    );

void main() {
  setUp(() async => AppDatabase.initializeForTesting());
  tearDown(AppDatabase.shutdown);

  testWidgets(
      'time picker saves local minutes independently of completion alerts',
      (tester) async {
    final goals = ReadingGoalService();
    await goals.save(null, const ReadingGoalSettings(reminderEnabled: true));
    await tester.pumpWidget(_page(const ReadingSettingsPage()));
    await tester.pumpAndSettle();
    final row = find.text('Reminder time (local)');
    await tester.scrollUntilVisible(row, 300);
    await tester.pumpAndSettle();
    expect(find.text('20:00'), findsOneWidget);
    await tester.tap(row);
    await tester.pumpAndSettle();
    tester
        .widget<CupertinoDatePicker>(find.byType(CupertinoDatePicker))
        .onDateTimeChanged(DateTime(2026, 1, 1, 7, 3));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('07:03'), findsOneWidget);
    expect((await goals.load(null)).dailyReminderEnabled, isFalse);
    await tester.tap(find.text('Daily reading reminder'));
    await tester.pumpAndSettle();
    final saved = await goals.load(null);
    expect(saved.dailyReminderMinute, 423);
    expect(saved.dailyReminderEnabled, isTrue);
    expect(saved.reminderEnabled, isTrue);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets(
      'focus review hides other cards and notes and finishes after one pass',
      (tester) async {
    final db = AppDatabase.instance;
    await db.customStatement(
        '''INSERT INTO excerpts(scope,article_id,title,source,url,quote,context,note,reader,saved_ms)
        VALUES(0,1,'One','Source','','Alpha one','','private note',0,1),
              (0,2,'Two','Source','','Beta two','','private note',0,1)''');
    for (final row
        in await db.customSelect('SELECT * FROM excerpts ORDER BY id').get()) {
      final entry = Excerpt(row);
      await addReviewCard(entry, now: DateTime(2020, 1, entry.id));
    }
    await tester.pumpWidget(_page(const DailyReviewPage()));
    await tester.pumpAndSettle();
    expect(find.byIcon(CupertinoIcons.bell), findsOneWidget);
    await tester.tap(find.byIcon(CupertinoIcons.bell));
    await tester.pumpAndSettle();
    expect(find.byIcon(CupertinoIcons.bell_fill), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.tap(find.text('Focus review'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
    expect(find.text('____ one'), findsOneWidget);
    expect(find.text('____ two'), findsNothing);
    expect(find.text('Answer: Alpha'), findsNothing);
    await tester.tap(find.text('Show answer'));
    await tester.pumpAndSettle();
    expect(find.text('Answer: Alpha'), findsOneWidget);
    expect(find.text('private note'), findsNothing);
    await tester.tap(find.text('Again'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    expect(find.text('____ two'), findsOneWidget);
    await tester.tap(find.text('Show answer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    expect(find.text('Review session complete'), findsOneWidget);
    await tester.tap(find.text('Back to daily review'));
    await tester.pumpAndSettle();
    expect(find.text('____ one'), findsOneWidget);
    expect(find.text('____ two'), findsNothing);
    expect((await dueReviewCards(null)).single.answer, 'Alpha');
  });
}
