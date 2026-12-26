import 'package:drift/drift.dart' show Value;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show MaterialApp;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/models/feed_item.dart';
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

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    final now = DateTime(2026);
    await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Show', feedUrl: 'feed', createdAt: now, updatedAt: now));
    await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Episode',
          content: const Value('<p>00:00 Intro</p><p>01:00 Chapter</p>'),
          url: 'https://test/episode',
          audioUrl: const Value('https://test/episode.mp3'),
          contentType: const Value(ContentType.audio),
          createdAt: now,
          publishedAt: now,
          fetchedAt: now,
        ));
  });

  tearDown(AppDatabase.shutdown);

  test('range excerpt round-trips in context and updates in place', () async {
    final item = await db.select(db.feedItems).getSingle();
    final entry = await saveRangeExcerpt(
        item, 'First line\nSecond line', 12, 18, 'Chapter');
    expect(entry.second, 12);
    expect(entry.secondEnd, 18);
    expect(entry.context, contains('reeder-range-end=18'));
    expect(entry.label, contains('0:12–0:18'));
    expect(entry.label, contains('First line Second line'));
    expect(entry.label, contains('Chapter'));
    expect(entry.quote, 'First line\nSecond line');

    final readBack = await ProviderContainer()
        .read(excerptsProvider((null, null)).future);
    expect(readBack.single.secondEnd, 18);

    final updated = await saveRangeExcerpt(
        item, 'First line\nThird line', 12, 20, 'Chapter');
    expect(updated.id, entry.id);
    expect(updated.secondEnd, 20);
    expect(updated.quote, 'First line\nThird line');
    expect(await db.customSelect('SELECT * FROM excerpts').get(), hasLength(1));

    final single =
        await saveTimestamp(item.id, null, item.audioUrl!, 5, 'Intro');
    expect(single.second, 5);
    expect(single.secondEnd, isNull);
    expect(single.context, 'Intro');
    expect(single.label, '0:05 · Intro');

    await expectLater(
        saveRangeExcerpt(item, 'x', 10, 10, ''), throwsArgumentError);
  });

  test('range excerpts are isolated by account', () async {
    final now = DateTime(2026);
    final other = await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Private episode',
          url: 'https://test/private',
          audioUrl: const Value('https://test/private.mp3'),
          accountId: const Value(2),
          contentType: const Value(ContentType.audio),
          createdAt: now,
          publishedAt: now,
          fetchedAt: now,
        ));
    final item =
        await (db.select(db.feedItems)..where((f) => f.id.equals(other)))
            .getSingle();
    await saveRangeExcerpt(item, 'Other account line', 3, 9, '');
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(await container.read(excerptsProvider((2, null)).future),
        hasLength(1));
    expect(await container.read(excerptsProvider((null, null)).future),
        isEmpty);
    expect(await container.read(excerptsProvider((1, null)).future), isEmpty);
  });

  test('markdown output omits private notes unless requested', () async {
    final now = DateTime(2026);
    await db.customStatement('''INSERT INTO excerpts(scope,article_id,title,source,url,quote,context,note,reader,saved_ms)
      VALUES(0,1,'Episode','Show','https://test/episode','Public quote','','private note',0,?)''',
        [now.millisecondsSinceEpoch]);
    final entry =
        (await db.customSelect('SELECT * FROM excerpts').get()).map(Excerpt.new).single;
    final withNotes = excerptsMarkdown([entry]);
    expect(withNotes, contains('private note'));
    final withoutNotes = excerptsMarkdown([entry], includeNotes: false);
    expect(withoutNotes, contains('Public quote'));
    expect(withoutNotes, isNot(contains('private note')));
  });

  testWidgets('share card confirms first and excludes private note by default',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await db.customStatement('''INSERT INTO excerpts(scope,article_id,title,source,url,quote,context,note,reader,saved_ms)
      VALUES(0,1,'Episode','Show','https://test/episode','Public quote','','secret note',0,1)''');
    await tester.pumpWidget(_wrap(const ExcerptsPage()));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(CupertinoIcons.photo));
    await tester.pumpAndSettle();
    expect(find.text('Review before sharing'), findsOneWidget);
    expect(find.text('secret note'), findsOneWidget); // list row only
    await tester.tap(find.byType(ReederSwitch));
    await tester.pumpAndSettle();
    expect(find.text('secret note'), findsNWidgets(2)); // preview includes it
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Review before sharing'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('collection preview omits notes until the option is enabled',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 1100);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await db.customStatement('''INSERT INTO excerpts(scope,article_id,title,source,url,quote,context,note,reader,saved_ms)
      VALUES(0,1,'Episode','Show','https://test/episode','Quote A','','secret A',0,1),
            (0,1,'Episode','Show','https://test/episode','Quote B','','',0,2)''');
    await tester.pumpWidget(_wrap(const ExcerptsPage()));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(CupertinoIcons.check_mark_circled));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quote A'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quote B'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);

    String previewMarkdown() => tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data ?? '')
        .firstWhere((value) => value.startsWith('## '));
    await tester.tap(find.text('Preview'));
    await tester.pumpAndSettle();
    expect(find.text('Collection preview'), findsOneWidget);
    expect(previewMarkdown(), isNot(contains('secret A')));
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(ReederSwitch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preview'));
    await tester.pumpAndSettle();
    expect(previewMarkdown(), contains('secret A'));
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
  });
}
