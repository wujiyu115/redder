import 'package:drift/drift.dart' show Value;
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/datasources/local/article_local_ds.dart';
import 'package:reeder/data/datasources/local/feed_local_ds.dart';
import 'package:reeder/data/repositories/tag_repository.dart';
import 'package:reeder/features/article_detail/article_detail_page.dart';
import 'package:reeder/features/article_detail/widgets/article_action_bar.dart';
import 'package:reeder/features/article_list/article_list_page.dart';
import 'package:reeder/features/article_list/widgets/article_list_item.dart';
import 'package:reeder/features/article_list/widgets/timeline_control_button.dart';
import 'package:reeder/features/search/search_page.dart';
import 'package:reeder/features/settings/settings_page.dart';
import 'package:reeder/features/source_list/source_list_page.dart';
import 'package:reeder/features/source_list/widgets/source_item.dart';
import 'package:reeder/features/source_list/widgets/source_section.dart';
import 'package:reeder/l10n/app_localizations.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const articleTitle = 'MuMu sample article';
  const feedTitle = 'MuMu sample feed';
  const olderTitle = 'Saved older article';
  const folderTitle = 'MuMu reading folder';
  late int articleId;
  late int olderId;
  late int unrelatedId;

  setUp(() async {
    await AppDatabase.initializeForTesting();
    final now = DateTime.now();
    final db = AppDatabase.instance;
    final folderId = await db.into(db.folders).insert(FoldersCompanion.insert(
          name: folderTitle,
          createdAt: now,
          updatedAt: now,
        ));
    final feedId = await FeedLocalDataSource().upsert(FeedsCompanion.insert(
      title: feedTitle,
      feedUrl: 'https://example.com/feed.xml',
      folderId: Value(folderId),
      createdAt: now,
      updatedAt: now,
    ));
    final articles = ArticleLocalDataSource();
    articleId = await articles.upsert(FeedItemsCompanion.insert(
      feedId: feedId,
      title: articleTitle,
      content: const Value('<p>Reading tools test paragraph.</p>'),
      url: 'https://example.com/article',
      publishedAt: now,
      fetchedAt: now,
      createdAt: now,
    ));
    olderId = await articles.upsert(FeedItemsCompanion.insert(
      feedId: feedId,
      title: olderTitle,
      url: 'https://example.com/older',
      publishedAt: now.subtract(const Duration(minutes: 2)),
      fetchedAt: now,
      createdAt: now,
    ));
    final secondFeed = await FeedLocalDataSource().upsert(FeedsCompanion.insert(
      title: 'Unrelated feed',
      feedUrl: 'https://example.com/other.xml',
      createdAt: now,
      updatedAt: now,
    ));
    unrelatedId = await articles.upsert(FeedItemsCompanion.insert(
      feedId: secondFeed,
      title: 'Article outside the saved timelines',
      url: 'https://example.com/not-saved',
      publishedAt: now.subtract(const Duration(minutes: 1)),
      fetchedAt: now,
      createdAt: now,
    ));
  });

  tearDown(AppDatabase.shutdown);

  Future<AppLocalizations> launch(WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: ReederApp()));
    await tester.pumpAndSettle();
    final sources = find.byType(SourceListPage);
    expect(sources, findsOneWidget);
    return AppLocalizations.of(tester.element(sources))!;
  }

  testWidgets('opens settings and returns to subscriptions', (tester) async {
    final l10n = await launch(tester);
    await tester.tap(find.bySemanticsLabel(l10n.settings));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(SourceListPage), findsOneWidget);
  });

  testWidgets('searches, reads, and finds a starred article in Favorites',
      (tester) async {
    final l10n = await launch(tester);
    await ArticleLocalDataSource().markAsStarred(olderId);
    await tester.tap(find.bySemanticsLabel(l10n.search));
    await tester.pumpAndSettle();
    expect(find.byType(SearchPage), findsOneWidget);
    await tester.enterText(find.byType(EditableText), 'MuMu sample');
    await tester.pumpAndSettle();
    final result = find.text(articleTitle, findRichText: true);
    expect(result, findsOneWidget);
    await tester.tap(result);
    await tester.pumpAndSettle();
    expect(find.byType(ArticleDetailPage), findsOneWidget);
    // Opening a search result starts in find mode, which hides the toolbar.
    await tester.tap(find.bySemanticsLabel(l10n.cancel));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.favorite));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(SourceListPage), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text(l10n.favorite),
      180,
      scrollable: find.byType(Scrollable),
    );
    await tester.tap(find.text(l10n.favorite));
    await tester.pumpAndSettle();
    expect(find.byType(ArticleListPage), findsOneWidget);
    expect(find.text(articleTitle), findsOneWidget);
    await tester.tap(find.text(articleTitle));
    await tester.pumpAndSettle();
    await openNext(tester, l10n);
    expect(
        tester
            .widget<ArticleDetailPage>(find.byType(ArticleDetailPage))
            .articleId,
        olderId);
  });

  testWidgets('last 24 hours opens from home and Next stays in range',
      (tester) async {
    final db = AppDatabase.instance;
    final now = DateTime.now();
    await (db.update(db.feedItems)..where((row) => row.id.equals(unrelatedId)))
        .write(FeedItemsCompanion(
            publishedAt: Value(now.subtract(const Duration(days: 2)))));
    final l10n = await launch(tester);
    final shortcut = find.widgetWithText(SourceItem, l10n.last24Hours);
    expect(tester.widget<SourceItem>(shortcut).count, 2);
    await tester.tap(shortcut);
    await tester.pumpAndSettle();
    expect(find.text(l10n.last24Hours), findsOneWidget);
    expect(find.text('Article outside the saved timelines'), findsNothing);
    await tester.tap(find.text(articleTitle));
    await tester.pumpAndSettle();
    await openNext(tester, l10n);
    expect(tester.widget<ArticleDetailPage>(find.byType(ArticleDetailPage)).articleId,
        olderId);
    await openNext(tester, l10n);
    expect(find.text(l10n.endOfTimeline), findsOneWidget);
    expect((await ArticleLocalDataSource().getById(unrelatedId))!.isRead, isFalse);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('opens the folder timeline separately from expanding its feeds',
      (tester) async {
    final l10n = await launch(tester);
    final folder = find.byType(SourceSection);
    await tester.ensureVisible(folder);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: folder, matching: find.bySemanticsLabel(l10n.collapseFolder)));
    await tester.pumpAndSettle();
    expect(find.text(feedTitle), findsNothing);
    await tester.tap(find.text(folderTitle));
    await tester.pumpAndSettle();
    expect(find.byType(ArticleListPage), findsOneWidget);
    expect(find.text(folderTitle), findsOneWidget);
    expect(find.text(articleTitle), findsOneWidget);
  });

  testWidgets('a feed pinned from More stays accessible with Feeds collapsed',
      (tester) async {
    final l10n = await launch(tester);
    final row = find.widgetWithText(SourceItem, feedTitle);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: row, matching: find.bySemanticsLabel(l10n.moreActions)));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.pinToHome));
    await tester.pumpAndSettle();
    final feeds = find.text(l10n.feeds.toUpperCase());
    await tester.ensureVisible(feeds);
    await tester.pumpAndSettle();
    await tester.tap(feeds);
    await tester.pumpAndSettle();
    expect(find.text(l10n.pinned.toUpperCase()), findsOneWidget);
    expect(find.byType(SourceSection), findsNothing);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text(feedTitle));
    await tester.pumpAndSettle();
    expect(find.text(articleTitle), findsOneWidget);
    expect(find.text('Article outside the saved timelines'), findsNothing);
  });

  testWidgets('empty subscriptions offer a single add action', (tester) async {
    await AppDatabase.instance.clearAll();
    final l10n = await launch(tester);
    expect(find.text(l10n.noFeedsYet), findsOneWidget);
    await tester.tap(find.text(l10n.addFeed));
    await tester.pumpAndSettle();
    expect(find.byType(EditableText), findsOneWidget);
  });

  testWidgets(
      'folder bulk read identifies its scope and leaves other feeds unread',
      (tester) async {
    final l10n = await launch(tester);
    await tester.ensureVisible(find.byType(SourceSection));
    await tester.pumpAndSettle();
    await tester.tap(find.text(folderTitle));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
      of: find.byType(TimelineControlButton),
      matching: find.bySemanticsLabel(l10n.moreActions),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.markAllAsRead));
    await tester.pumpAndSettle();
    expect(find.text(l10n.markAsReadInTimeline(folderTitle)), findsOneWidget);
    await tester.tap(find.text(l10n.markAllAsRead).last);
    await tester.pumpAndSettle();
    final articles = ArticleLocalDataSource();
    expect((await articles.getById(articleId))!.isRead, isTrue);
    expect((await articles.getById(olderId))!.isRead, isTrue);
    expect((await articles.getById(unrelatedId))!.isRead, isFalse);
    expect(find.text(l10n.markedAsRead), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  });

  testWidgets('Unread hides read articles and All shows them again',
      (tester) async {
    await ArticleLocalDataSource().markAsRead(olderId);
    final l10n = await launch(tester);
    await tester.tap(find.text(l10n.unread));
    await tester.pumpAndSettle();
    expect(find.text(articleTitle), findsOneWidget);
    expect(find.text(olderTitle), findsNothing);
    await tester.tap(find.descendant(
      of: find.byType(CupertinoSlidingSegmentedControl<bool>),
      matching: find.text(l10n.all),
    ));
    await tester.pumpAndSettle();
    expect(find.text(olderTitle), findsOneWidget);
  });

  testWidgets('returning from next dims both opened rows in the unread timeline',
      (tester) async {
    final l10n = await launch(tester);
    await tester.tap(find.text(l10n.unread));
    await tester.pumpAndSettle();
    await tester.tap(find.text(articleTitle));
    await tester.pumpAndSettle();
    await openNext(tester, l10n);
    expect(
        tester
            .widget<ArticleDetailPage>(find.byType(ArticleDetailPage))
            .articleId,
        unrelatedId);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final rows = tester.widgetList<ArticleListItem>(find.byType(ArticleListItem));
    expect({for (final row in rows) row.item.id: row.item.isRead},
        {articleId: true, unrelatedId: true, olderId: false});
    expect(find.text(olderTitle), findsOneWidget);
  });

  testWidgets('Later next action stays in Later at narrow width and large text',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final tags = TagRepository();
    await tags.initializeBuiltInTags();
    final later = (await tags.getLaterTag())!;
    await tags.tagItem(later.id, articleId);
    await tags.tagItem(later.id, olderId);
    final l10n = await launch(tester);
    await tester.tap(find.text(l10n.later));
    await tester.pumpAndSettle();
    await tester.tap(find.text(articleTitle));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.readingTools));
    await tester.pumpAndSettle();
    expect(find.text(l10n.openOriginal), findsOneWidget);
    await tester.tap(find.text(l10n.readingTools));
    await tester.pumpAndSettle();
    await openNext(tester, l10n);
    expect(
        tester
            .widget<ArticleDetailPage>(find.byType(ArticleDetailPage))
            .articleId,
        olderId);
    expect(tester.takeException(), isNull);
  });
}

Future<void> openNext(WidgetTester tester, AppLocalizations l10n) async {
  await tester.tap(find.descendant(
    of: find.byType(ArticleActionBar),
    matching: find.text(l10n.nextArticle),
  ));
  await tester.pumpAndSettle();
}
