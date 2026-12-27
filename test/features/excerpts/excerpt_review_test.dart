import 'package:drift/drift.dart' show Variable;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show MaterialApp;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/services/excerpt_review_service.dart';
import 'package:reeder/features/excerpts/daily_review_page.dart';
import 'package:reeder/features/excerpts/excerpts.dart';
import 'package:reeder/features/excerpts/excerpts_page.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/widgets/reeder_switch.dart';

Widget _wrap(Widget page) => ProviderScope(
      child: ReederTheme(
        data: lightTheme,
        child: MaterialApp(
          home: page,
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );

void main() {
  late AppDatabase db;

  Future<Excerpt> insertExcerpt({
    int scope = 0,
    required String quote,
    String note = '',
  }) async {
    await db.customStatement(
        '''INSERT INTO excerpts(scope,article_id,title,source,url,quote,context,note,reader,saved_ms)
      VALUES(?,1,'Episode','Show','https://test/episode',?,'',?,0,1)''',
        [scope, quote, note]);
    final rows = await db.customSelect(
        'SELECT * FROM excerpts WHERE scope=? ORDER BY id DESC LIMIT 1',
        variables: [Variable(scope)]).get();
    return Excerpt(rows.single);
  }

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    final now = DateTime(2026);
    await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Show', feedUrl: 'feed', createdAt: now, updatedAt: now));
    await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Episode',
          url: 'https://test/episode',
          createdAt: now,
          publishedAt: now,
          fetchedAt: now,
        ));
  });

  tearDown(AppDatabase.shutdown);

  test('cloze blanks the longest term in English and Chinese text', () {
    final en = clozeFromText('The quick brown fox jumps over the lazy dog');
    expect(en.prompt, 'The ____ brown fox jumps over the lazy dog');
    expect(en.answer, 'quick');

    final zh = clozeFromText('今天天气很好，适合出门散步');
    expect(zh.prompt, '____很好，适合出门散步');
    expect(zh.answer, '今天天气');

    final single = clozeFromText('x');
    expect(single.prompt, '____');
    expect(single.answer, 'x');
  });

  test('adding a card dedupes per excerpt, isolates accounts and keeps note',
      () async {
    final entry =
        await insertExcerpt(quote: 'Alpha beta gamma', note: 'private note');
    final other =
        await insertExcerpt(scope: 2, quote: 'Other account quote', note: 'n');
    final now = DateTime(2026, 3, 1, 9);

    expect(await addReviewCard(entry, now: now), isTrue);
    expect(await addReviewCard(entry, now: now), isFalse);
    expect(await addReviewCard(other, now: now), isTrue);
    expect(await db.customSelect('SELECT * FROM home_entries').get(),
        hasLength(2));

    final cards = await dueReviewCards(null, now: now);
    expect(cards, hasLength(1));
    expect(cards.single.excerpt.id, entry.id);
    expect(cards.single.prompt, '____ beta gamma');
    expect(cards.single.answer, 'Alpha');
    expect(cards.single.prompt, isNot(contains('private note')));
    expect(cards.single.excerpt.note, 'private note');

    final scoped = await dueReviewCards(2, now: now);
    expect(scoped.single.excerpt.id, other.id);
    expect(await dueReviewCards(1, now: now), isEmpty);
  });

  test('review advances the due date and removing a card keeps the excerpt',
      () async {
    final entry =
        await insertExcerpt(quote: 'Beta gamma delta', note: 'secret');
    final now = DateTime(2026, 3, 1, 9);
    await addReviewCard(entry, now: now);

    final first = (await dueReviewCards(null, now: now)).single;
    expect(first.stage, 0);
    await reviewCard(first, remembered: true, now: now);
    expect(await dueReviewCards(null, now: now), isEmpty);

    final next =
        (await dueReviewCards(null, now: now.add(const Duration(days: 1))))
            .single;
    expect(next.stage, 1);
    expect(next.dueMs, now.add(const Duration(days: 1)).millisecondsSinceEpoch);
    await reviewCard(next,
        remembered: true, now: now.add(const Duration(days: 1)));
    expect(await dueReviewCards(null, now: now.add(const Duration(days: 3))),
        isEmpty);
    final third =
        (await dueReviewCards(null, now: now.add(const Duration(days: 4))))
            .single;
    expect(third.stage, 2);

    await reviewCard(third,
        remembered: false, now: now.add(const Duration(days: 4)));
    final again =
        (await dueReviewCards(null, now: now.add(const Duration(days: 4))))
            .single;
    expect(again.stage, 0);

    expect(await removeReviewCard(0, entry.id), isTrue);
    expect(await removeReviewCard(0, entry.id), isFalse);
    expect(await dueReviewCards(null, now: now.add(const Duration(days: 30))),
        isEmpty);
    expect(await db.customSelect('SELECT * FROM home_entries').get(), isEmpty);
    final kept = (await db.customSelect('SELECT * FROM excerpts').get())
        .map(Excerpt.new)
        .single;
    expect(kept.id, entry.id);
    expect(kept.quote, entry.quote);
    expect(kept.note, 'secret');
  });

  test('deleting an excerpt drops its card row', () async {
    final entry = await insertExcerpt(quote: 'Alpha beta');
    await addReviewCard(entry);
    expect(await dueReviewCards(null), hasLength(1));
    await deleteExcerpt(entry);
    expect(await dueReviewCards(null), isEmpty);
    expect(await db.customSelect('SELECT * FROM home_entries').get(), isEmpty);
  });

  testWidgets(
      'excerpt page adds once and review hides private notes by default',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 1100);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await insertExcerpt(quote: 'Alpha beta gamma', note: 'secret note');

    await tester.pumpWidget(_wrap(const ExcerptsPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(CupertinoIcons.bookmark));
    await tester.pumpAndSettle();
    expect(find.text('Added to review'), findsOneWidget);
    await tester.tap(find.byIcon(CupertinoIcons.bookmark));
    await tester.pumpAndSettle();
    expect(find.text('Already in review'), findsOneWidget);
    expect(await db.customSelect('SELECT * FROM home_entries').get(),
        hasLength(1));
    await tester.pump(const Duration(seconds: 3));

    await tester.pumpWidget(_wrap(const DailyReviewPage()));
    await tester.pumpAndSettle();
    expect(find.text('Due review cards'), findsOneWidget);
    expect(find.text('____ beta gamma'), findsOneWidget);
    expect(find.textContaining('Alpha'), findsNothing);
    expect(find.text('secret note'), findsNothing);

    await tester.tap(find.text('Show answer'));
    await tester.pumpAndSettle();
    expect(find.text('Answer: Alpha'), findsOneWidget);
    expect(find.text('secret note'), findsNothing);

    await tester.tap(find.byType(ReederSwitch));
    await tester.pumpAndSettle();
    expect(find.text('secret note'), findsOneWidget);

    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    expect(find.text('Due review cards'), findsNothing);
    expect(find.text('____ beta gamma'), findsNothing);
    expect(await db.customSelect('SELECT * FROM excerpts').get(), hasLength(1));
    final later = DateTime.now().add(const Duration(days: 1));
    expect(await dueReviewCards(null, now: later), hasLength(1));
  });

  testWidgets('removing a card from review keeps the excerpt', (tester) async {
    await insertExcerpt(quote: 'Alpha beta gamma', note: 'secret note');
    final entry = (await db.customSelect('SELECT * FROM excerpts').get())
        .map(Excerpt.new)
        .single;
    await addReviewCard(entry);

    await tester.pumpWidget(_wrap(const DailyReviewPage()));
    await tester.pumpAndSettle();
    expect(find.text('____ beta gamma'), findsOneWidget);
    await tester.tap(find.text('Remove card'));
    await tester.pumpAndSettle();
    expect(find.text('Card removed, excerpt kept'), findsOneWidget);
    expect(find.text('____ beta gamma'), findsNothing);
    expect(await db.customSelect('SELECT * FROM home_entries').get(), isEmpty);
    expect(await db.customSelect('SELECT * FROM excerpts').get(), hasLength(1));
    await tester.pump(const Duration(seconds: 3));
  });
}
