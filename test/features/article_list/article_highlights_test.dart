import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/data/models/feed_item.dart';
import 'package:reeder/features/article_list/article_highlights.dart';
import 'package:reeder/features/article_list/article_list_controller.dart';
import 'package:reeder/features/article_list/article_list_page.dart';
import 'package:reeder/features/article_list/article_list_strings.dart';
import 'package:reeder/features/article_list/widgets/article_list_item.dart';
import 'package:reeder/features/article_list/widgets/article_list_item_compact.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/providers/account_provider.dart';
import 'package:reeder/shared/providers/settings_provider.dart';
import 'package:reeder/shared/providers/theme_provider.dart';

FeedItem _item(int id, int feedId, String title, DateTime publishedAt,
        {String? author}) =>
    FeedItem(
      id: id,
      feedId: feedId,
      title: title,
      author: author,
      url: 'https://example.org/$id',
      publishedAt: publishedAt,
      fetchedAt: publishedAt,
      createdAt: publishedAt,
      contentType: ContentType.article,
      isRead: false,
      isStarred: false,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late DateTime now;

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    now = DateTime.utc(2026, 12, 27, 12);
    await db.delete(db.feedItems).go();
    await db.delete(db.feeds).go();
    await db.delete(db.homeEntries).go();
    await db.delete(db.appSettingsTable).go();
  });

  tearDown(AppDatabase.shutdown);

  group('HighlightRules', () {
    test('matches feeds and authors ignoring case and spaces', () {
      final rules = HighlightRules(
        feedIds: {7},
        authors: {HighlightRules.normalizeAuthor('  Jane Doe ')},
      );
      expect(rules.highlights(_item(1, 7, 'A', now)), isTrue);
      expect(
          rules.highlights(_item(2, 2, 'B', now, author: 'JANE DOE')), isTrue);
      expect(rules.highlights(_item(3, 2, 'C', now, author: 'John')), isFalse);
      expect(rules.highlights(_item(4, 2, 'D', now)), isFalse);
      expect(rules.highlightsAuthor('   '), isFalse);
    });
  });

  group('ArticleHighlightStore', () {
    test('persists feeds and authors per account and undoes them', () async {
      await ArticleHighlightStore.setFeed(1, 7, highlighted: true);
      await ArticleHighlightStore.setAuthor(1, ' Jane Doe ', highlighted: true);
      await ArticleHighlightStore.setAuthor(2, 'A:B/作者', highlighted: true);

      final accountOne = await ArticleHighlightStore.load(1);
      expect(accountOne.feedIds, {7});
      expect(accountOne.authors, {'jane doe'});
      expect((await ArticleHighlightStore.load(null)).isEmpty, isTrue);
      final accountTwo = await ArticleHighlightStore.load(2);
      expect(accountTwo.feedIds, isEmpty);
      expect(accountTwo.authors, {'a:b/作者'},
          reason: 'encoded separators stay data');

      await ArticleHighlightStore.setFeed(1, 7, highlighted: false);
      await ArticleHighlightStore.setAuthor(1, 'JANE DOE', highlighted: false);
      expect((await ArticleHighlightStore.load(1)).isEmpty, isTrue);
      expect((await ArticleHighlightStore.load(2)).authors, {'a:b/作者'});
    });
  });

  group('article list highlights', () {
    Future<int> addFeed(String title) =>
        db.into(db.feeds).insert(FeedsCompanion.insert(
              title: title,
              feedUrl: 'https://example.org/$title.xml',
              createdAt: now,
              updatedAt: now,
            ));

    Future<int> addItem(int feedId, String title,
            {required DateTime publishedAt, String? author}) =>
        db.into(db.feedItems).insert(FeedItemsCompanion.insert(
              feedId: feedId,
              title: title,
              author: Value(author),
              url: 'https://example.org/$feedId-$title',
              publishedAt: publishedAt,
              fetchedAt: now,
              createdAt: now,
            ));

    Future<ProviderContainer> pumpPage(WidgetTester tester,
        {bool compact = false, String language = 'en'}) async {
      final local = ProviderContainer(overrides: [
        activeAccountIdProvider.overrideWith((ref) async => null),
        compactModeProvider.overrideWithValue(compact),
      ]);
      addTearDown(local.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: local,
        child: ReederTheme(
          data: local.read(currentThemeProvider),
          child: MaterialApp(
            locale: Locale(language),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: const ArticleListPage(timelineId: 'all'),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      return local;
    }

    Future<void> selectAction(WidgetTester tester, String label) async {
      await tester.longPress(find.text('Story 0'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    testWidgets(
        'malformed author encodings do not block the timeline or valid rules',
        (tester) async {
      final feed = await addFeed('Daily');
      await addItem(feed, 'Article', publishedAt: now, author: '作者');
      for (final broken in ['%', '%GG', '%FF']) {
        await db.into(db.homeEntries).insert(HomeEntriesCompanion.insert(
              scope: 0,
              name: 'highlight:author:$broken',
            ));
      }
      await ArticleHighlightStore.setAuthor(null, '作者', highlighted: true);
      await ArticleHighlightStore.setFeed(null, feed, highlighted: true);

      final local = await pumpPage(tester);
      expect(find.text('Article'), findsOneWidget);
      expect(
          tester
              .widget<ArticleListItem>(find.byType(ArticleListItem))
              .highlighted,
          isTrue);
      final highlights =
          local.read(articleHighlightsProvider(null)).requireValue;
      expect(highlights.authors, {'作者'});
      expect(highlights.feedIds, {feed});
    });

    testWidgets(
        'long press highlights a feed, announces it and undoes it without changing order',
        (tester) async {
      final feedA = await addFeed('Feed A');
      final feedB = await addFeed('Feed B');
      await addItem(feedA, 'Story 0', publishedAt: now);
      await addItem(feedB, 'Story 1',
          publishedAt: now.add(const Duration(minutes: 1)));
      final local = await pumpPage(tester);
      final timeline = articleListControllerProvider('all');
      final original = local.read(timeline).requireValue;
      const strings = ArticleListStrings(false);
      final highlighted = find.bySemanticsLabel(RegExp('^Highlighted, '));
      final rows = find.byType(ArticleListItem);
      final top = tester.getTopLeft(find.text('Story 0'));
      expect(top.dy, greaterThan(tester.getTopLeft(find.text('Story 1')).dy));

      await tester.longPress(find.text('Story 0'));
      await tester.pumpAndSettle();
      expect(find.text(strings.highlightAuthor), findsNothing);
      await tester.tap(find.text(strings.highlightFeed));
      await tester.pumpAndSettle();

      expect(highlighted, findsOneWidget);
      expect(
          tester
              .widgetList<ArticleListItem>(rows)
              .map((row) => row.highlighted),
          [false, true]);
      final container = tester.widget<AnimatedContainer>(find.descendant(
          of: rows.last, matching: find.byType(AnimatedContainer)));
      expect(
          (container.foregroundDecoration as BoxDecoration).border, isNotNull);
      expect(tester.getTopLeft(find.text('Story 0')), top);
      expect((await ArticleHighlightStore.load(null)).feedIds, {feedA});

      await selectAction(tester, strings.unhighlightFeed);
      expect(highlighted, findsNothing);
      expect((await ArticleHighlightStore.load(null)).isEmpty, isTrue);
      expect(tester.getTopLeft(find.text('Story 0')), top);
      expect(local.read(timeline).requireValue, same(original));
    });

    testWidgets(
        'compact Chinese list keeps overlapping author and feed marks independent',
        (tester) async {
      final first = await addFeed('A');
      final second = await addFeed('B');
      await addItem(first, 'Story 0', publishedAt: now, author: 'Jane Doe');
      await addItem(second, 'Story 1',
          publishedAt: now.subtract(const Duration(minutes: 1)),
          author: ' jane doe ');
      await addItem(second, 'Story 2',
          publishedAt: now.subtract(const Duration(minutes: 2)),
          author: 'John');
      await pumpPage(tester, compact: true, language: 'zh');
      const strings = ArticleListStrings(true);
      Iterable<bool> marks() => tester
          .widgetList<ArticleListItemCompact>(
              find.byType(ArticleListItemCompact))
          .map((row) => row.highlighted);
      await selectAction(tester, strings.highlightAuthor);
      expect(marks(), [true, true, false]);
      expect(find.bySemanticsLabel(RegExp('^重点标记, ')), findsNWidgets(2));
      expect((await ArticleHighlightStore.load(null)).authors, {'jane doe'});
      await selectAction(tester, strings.highlightFeed);
      await selectAction(tester, strings.unhighlightAuthor);
      expect(marks(), [true, false, false]);
      await selectAction(tester, strings.unhighlightFeed);
      expect(marks(), [false, false, false]);
      expect((await ArticleHighlightStore.load(null)).isEmpty, isTrue);
    });
  });
}
