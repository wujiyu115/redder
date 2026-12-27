import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/models/feed_item.dart';
import 'package:reeder/data/repositories/settings_repository.dart';
import 'package:reeder/data/services/reading_position_auto_sync.dart';
import 'package:reeder/data/services/reading_position_sync.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import 'package:reeder/features/article_detail/widgets/article_content_view.dart';
import 'package:reeder/features/article_list/article_list_controller.dart';
import 'package:reeder/features/article_list/article_list_page.dart';
import 'package:reeder/features/image_viewer/image_viewer_page.dart';
import 'package:reeder/features/source_list/source_list_page.dart';
import 'package:reeder/features/source_list/widgets/source_item.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/providers/settings_provider.dart';
import 'package:reeder/shared/providers/sync_provider.dart';
import 'package:reeder/shared/widgets/pull_to_refresh.dart';

class _TimelineSyncEnabled extends Fake implements ReadingPositionSyncService {
  @override
  Future<bool> timelineEnabled(int? accountId) async => true;
}

Widget _wrap(Widget page, {bool sync = false}) => ProviderScope(
      overrides: [if (sync) readingPositionSyncProvider.overrideWithValue(_TimelineSyncEnabled())],
      child: ReederTheme(
        data: lightTheme,
        child: MaterialApp(
          home: page,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
        ),
      ),
    );

void main() {
  testWidgets('Home builds only nearby feeds and keeps folders collapsed',
      (tester) async {
    await AppDatabase.initializeForTesting();
    addTearDown(AppDatabase.shutdown);
    final db = AppDatabase.instance;
    final now = DateTime(2026);
    final folderId = await db.into(db.folders).insert(FoldersCompanion.insert(
          name: 'Tech folder',
          createdAt: now,
          updatedAt: now,
        ));
    await db.batch((batch) {
      batch.insertAll(db.feeds, [
        for (var i = 0; i < 1000; i++)
          FeedsCompanion.insert(
            title: 'Feed $i',
            feedUrl: 'https://example.com/feed/$i',
            folderId: Value(i < 800 ? folderId : null),
            sortOrder: Value(i),
            createdAt: now,
            updatedAt: now,
          ),
      ]);
    });

    await tester.pumpWidget(_wrap(const SourceListPage()));
    await tester.pumpAndSettle();

    final l10n =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    double top(String label) => tester.getTopLeft(find.text(label)).dy;
    expect(top(l10n.favorite), lessThan(top(l10n.articles)));
    expect(top(l10n.articles), lessThan(top(l10n.podcasts)));
    expect(top(l10n.podcasts), lessThan(top(l10n.videos)));
    expect(top(l10n.videos), lessThan(top('Tech folder')));
    expect(find.text('Feed 0'), findsOneWidget);
    expect(find.byType(SourceItem).evaluate().length, lessThan(40));
    expect(find.text('Feed 799'), findsNothing);

    final scrollable = find.byType(Scrollable);
    await tester.scrollUntilVisible(find.text('Feed 40'), 350,
        scrollable: scrollable);
    final position = tester.state<ScrollableState>(scrollable).position;
    position.jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.text('Feed 0'), findsOneWidget);

    await tester.ensureVisible(find.bySemanticsLabel(l10n.collapseFolder));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel(l10n.collapseFolder));
    await tester.pumpAndSettle();
    expect(find.text('Feed 0'), findsNothing);
    expect(find.text('Feed 800'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Feed 850'), 350,
        scrollable: scrollable);
    position.jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.text('Feed 0'), findsNothing);
    expect(find.text('Feed 800'), findsOneWidget);
  });

  void useSmallScreen(WidgetTester tester) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  testWidgets('Empty home puts a single add action ahead of reading shortcuts',
      (tester) async {
    await AppDatabase.initializeForTesting();
    addTearDown(AppDatabase.shutdown);
    useSmallScreen(tester);
    await tester.pumpWidget(_wrap(const SourceListPage()));
    await tester.pumpAndSettle();
    final l10n =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    final add = find.text(l10n.addFeed);
    expect(add.hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(add).dy,
        lessThan(tester.getTopLeft(find.text(l10n.unread)).dy));
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.byType(EditableText), findsOneWidget);
  });

  testWidgets(
      'Content shortcuts open the matching timeline with its unread count',
      (tester) async {
    await AppDatabase.initializeForTesting();
    addTearDown(AppDatabase.shutdown);
    final db = AppDatabase.instance;
    final now = DateTime(2026);
    final feed = await db.into(db.feeds).insert(FeedsCompanion.insert(
          title: 'Mixed feed',
          feedUrl: 'https://example.com/rss',
          createdAt: now,
          updatedAt: now,
        ));
    const types = [ContentType.article, ContentType.audio, ContentType.video];
    for (final (i, type) in types.indexed) {
      for (var j = 0; j <= i; j++) {
        await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
              feedId: feed,
              title: '${type.name} $j',
              url: 'https://example.com/$i/$j',
              contentType: Value(type),
              publishedAt: now,
              fetchedAt: now,
              createdAt: now,
            ));
      }
    }
    useSmallScreen(tester);
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(const ProviderScope(child: ReederApp()));
    await tester.pumpAndSettle();
    final home = tester.element(find.byType(SourceListPage));
    final l10n = AppLocalizations.of(home)!;
    final container = ProviderScope.containerOf(home, listen: false);
    expect(l10n.localeName, startsWith('zh'));
    final labels = [l10n.articles, l10n.podcasts, l10n.videos];
    for (final (i, id) in ['articles', 'podcasts', 'videos'].indexed) {
      final row = find.widgetWithText(SourceItem, labels[i]);
      final shortcut = tester.widget<SourceItem>(row);
      expect(shortcut.count, i + 1);
      expect((shortcut.icon as Icon).color, ReederTheme.of(home).iconColor);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.text(labels[i]), findsOneWidget);
      expect(
          tester
              .widget<ArticleListPage>(find.byType(ArticleListPage))
              .timelineId,
          id);
      final items =
          container.read(articleListControllerProvider(id)).requireValue.items;
      expect(items, hasLength(i + 1));
      expect(items.map((item) => item.contentType), everyElement(types[i]));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('Caught up feeds can be shown again without losing shortcuts',
      (tester) async {
    await AppDatabase.initializeForTesting();
    addTearDown(AppDatabase.shutdown);
    final db = AppDatabase.instance;
    final now = DateTime(2026);
    await db.into(db.feeds).insert(FeedsCompanion.insert(
          title: 'Read feed',
          feedUrl: 'https://example.com/rss',
          createdAt: now,
          updatedAt: now,
        ));
    await db.into(db.appSettingsTable).insert(AppSettingsTableCompanion.insert(
        id: const Value(0), hideReadFeeds: const Value(true)));
    await tester.pumpWidget(_wrap(const SourceListPage()));
    await tester.pumpAndSettle();
    final l10n =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    expect(find.text(l10n.podcasts), findsOneWidget);
    expect(find.text(l10n.noUnreadFeeds), findsOneWidget);
    expect(find.text('Read feed'), findsNothing);
    await tester.ensureVisible(find.text(l10n.showAllFeeds));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.showAllFeeds));
    await tester.pumpAndSettle();
    expect(find.text('Read feed'), findsOneWidget);
    expect(find.text(l10n.podcasts), findsOneWidget);
  });

  testWidgets('A feed timeline prefetches before reaching the bottom',
      (tester) async {
    await AppDatabase.initializeForTesting();
    addTearDown(AppDatabase.shutdown);
    final db = AppDatabase.instance;
    final now = DateTime(2026);
    final accountId = await db.into(db.syncAccounts).insert(
          SyncAccountsCompanion.insert(
            serviceType: SyncServiceType.feedbin.index,
            isActive: const Value(true),
            createdAt: now,
          ),
        );
    await db.batch((batch) {
      batch.insertAll(db.feedItems, [
        for (var i = 0; i < 66; i++)
          FeedItemsCompanion.insert(
            feedId: 1,
            title: 'Article $i',
            url: 'https://example.com/article/$i',
            publishedAt: now.add(Duration(minutes: i)),
            fetchedAt: now,
            createdAt: now,
            accountId: Value(i < 65 ? accountId : null),
          ),
      ]);
    });

    await tester.pumpWidget(_wrap(const ArticleListPage(timelineId: 'feed_1')));
    await tester.pumpAndSettle();
    final page = tester.element(find.byType(ArticleListPage));
    final container = ProviderScope.containerOf(page);
    final provider = articleListControllerProvider('feed_1');
    expect(container.read(provider).requireValue.items, hasLength(30));

    final position =
        tester.state<ScrollableState>(find.byType(Scrollable)).position;
    position
        .jumpTo(position.maxScrollExtent - position.viewportDimension * 0.8);
    await tester.pumpAndSettle();
    expect(container.read(provider).requireValue.items, hasLength(60));

    position
        .jumpTo(position.maxScrollExtent - position.viewportDimension * 0.8);
    await tester.pumpAndSettle();
    final state = container.read(provider).requireValue;
    expect(state.items.map((item) => item.id).toSet(), hasLength(65));
    expect(state.items.map((item) => item.accountId).toSet(), {accountId});
    expect(state.hasMore, isFalse);

    await tester.pump(const Duration(milliseconds: 500));
    final saved = await db.select(db.scrollPositions).getSingle();
    expect(saved.timelineId, startsWith('$accountId/feed_1/'));
    expect(saved.accountId, accountId);
    expect(saved.lastItemId, isNotNull);
    expect(saved.itemOffset, lessThanOrEqualTo(0));
    expect(saved.scrollOffset, closeTo(position.pixels, 0.01));
  });

  testWidgets('a synced unread timeline opens at its imported item without saving the top', (tester) async {
    await AppDatabase.initializeForTesting();
    addTearDown(AppDatabase.shutdown);
    final db = AppDatabase.instance;
    final now = DateTime(2026);
    for (var i = 1; i <= 40; i++) {
      await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
        feedId: 1, title: 'Story $i', url: 'https://example.org/$i',
        publishedAt: now.add(Duration(minutes: i)), fetchedAt: now, createdAt: now));
    }
    await db.into(db.scrollPositions).insert(ScrollPositionsCompanion.insert(
      timelineId: '0/feed_1/newest/true/any/false', lastItemId: const Value(18),
      itemDate: Value(now.add(const Duration(minutes: 18))), savedAt: now));
    await tester.pumpWidget(_wrap(const ArticleListPage(timelineId: 'feed_1'), sync: true));
    await tester.pumpAndSettle();
    expect(find.text('Story 18').hitTestable(), findsOneWidget);
    expect((await db.select(db.scrollPositions).getSingle()).lastItemId, 18);
  });

  testWidgets('unread stays anchored during sync but reopens at the top',
      (tester) async {
    await AppDatabase.initializeForTesting();
    addTearDown(AppDatabase.shutdown);
    final db = AppDatabase.instance;
    final now = DateTime(2026);
    final feed = await db.into(db.feeds).insert(FeedsCompanion.insert(
          title: 'Test RSS',
          feedUrl: 'https://example.com/rss',
          createdAt: now,
          updatedAt: now,
        ));
    Future<int> insert(int i) => db.into(db.feedItems).insert(
          FeedItemsCompanion.insert(
            feedId: feed,
            title: 'Story $i',
            url: 'https://example.org/$i',
            publishedAt: now.add(Duration(minutes: i)),
            fetchedAt: now,
            createdAt: now,
          ),
        );
    for (var i = 0; i < 40; i++) {
      await insert(i);
    }
    await tester.pumpWidget(const ProviderScope(child: ReederApp()));
    await tester.pumpAndSettle();
    final home = tester.element(find.byType(SourceListPage));
    final container = ProviderScope.containerOf(home, listen: false);
    final l10n = AppLocalizations.of(home)!;
    final row = find.widgetWithText(SourceItem, 'Test RSS');
    await tester.tap(row);
    await tester.pumpAndSettle();
    final scroll = find.byType(Scrollable).first;
    tester.state<ScrollableState>(scroll).position.jumpTo(850);
    await tester.pumpAndSettle();
    final saved = await db.select(db.scrollPositions).getSingle();
    final anchor = find.byKey(ValueKey<int>(saved.lastItemId!));
    double offset() => tester.getTopLeft(anchor).dy - tester.getTopLeft(scroll).dy;
    final before = offset();
    await insert(40);
    container.read(syncEngineProvider).onSyncCompleted!();
    await tester.pumpAndSettle();
    expect(find.text(l10n.timelineUpdates(1)), findsOneWidget);
    expect(offset(), closeTo(before, 1));
    await tester.tap(find.text(l10n.timelineUpdates(1)));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.keepPosition));
    await tester.pumpAndSettle();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await insert(41);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(tester.state<ScrollableState>(scroll).position.pixels, 0);
    expect(find.text('Story 41'), findsOneWidget);
    expect(find.text(l10n.timelineUpdates(1)), findsNothing);
  });

  testWidgets('all articles restores its anchor until a manual refresh', (tester) async {
    await AppDatabase.initializeForTesting();
    addTearDown(AppDatabase.shutdown);
    final db = AppDatabase.instance;
    final now = DateTime(2026);
    Future<void> insert(int start, int end, {int feed = 1}) => db.batch((batch) {
      batch.insertAll(db.feedItems, [
        for (var i = start; i < end; i++)
          FeedItemsCompanion.insert(feedId: feed, title: 'Story $i', url: 'https://example.org/$i',
            publishedAt: now.add(Duration(minutes: i)), fetchedAt: now, createdAt: now),
      ]);
    });
    await insert(0, 120);
    await SettingsRepository().toggleHideReadArticles();
    const page = ArticleListPage(timelineId: 'feed_1');
    await tester.pumpWidget(_wrap(page));
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(ArticleListPage));
    final container = ProviderScope.containerOf(context);
    final l10n = AppLocalizations.of(context)!;
    final provider = articleListControllerProvider('feed_1');
    final controller = container.read(provider.notifier);
    final pos = tester.state<ScrollableState>(find.byType(Scrollable)).position;
    for (var i = 0; i < 2; i++) {
      pos.jumpTo(pos.maxScrollExtent - 20);
      await tester.pumpAndSettle();
    }
    pos.jumpTo(pos.maxScrollExtent * .8);
    await tester.pumpAndSettle();
    final saved = await db.select(db.scrollPositions).getSingle();
    final id = saved.lastItemId!;
    expect(id, inInclusiveRange(31, 60));
    double offset(int item) => tester.getTopLeft(find.byKey(ValueKey<int>(item))).dy - tester.getTopLeft(find.byType(Scrollable)).dy;
    expect(offset(id), closeTo(saved.itemOffset!, 1));
    if (!container.read(markReadOnScrollProvider)) {
      await container.read(settingsProvider.notifier).toggleMarkReadOnScroll();
    }
    await insert(120, 143);
    await insert(143, 147, feed: 2);
    await controller.reload();
    await tester.pumpAndSettle();
    final updates = find.text(l10n.timelineUpdates(23));
    expect(updates, findsOneWidget);
    expect(offset(id), closeTo(saved.itemOffset!, 1));
    await tester.tap(updates);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.keepPosition));
    await tester.pumpAndSettle();
    expect(offset(id), closeTo(saved.itemOffset!, 1));
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_wrap(page));
    await tester.pumpAndSettle();
    expect(offset(id), closeTo(saved.itemOffset!, 1));
    await (db.delete(db.feedItems)..where((a) => a.id.equals(id))).go();
    final reopened = ProviderScope.containerOf(tester.element(find.byType(ArticleListPage)));
    await reopened.read(provider.notifier).reload();
    await tester.pumpAndSettle();
    expect(offset(id - 1), closeTo(saved.itemOffset!, 1));
    await tester.pump(const Duration(seconds: 1));
    expect((await db.select(db.feedItems).get()).where((a) => a.isRead), isEmpty);
    await insert(147, 149);
    await reopened.read(provider.notifier).reload();
    await tester.pumpAndSettle();
    await insert(149, 150);
    await tester.widget<PullToRefresh>(find.byType(PullToRefresh)).onRefresh();
    await tester.pumpAndSettle();
    expect(offset(150), closeTo(0, 1));
    expect(reopened.read(provider.notifier).updateCount, 0);

    await insert(150, 152);
    await reopened.read(provider.notifier).reload();
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.timelineUpdates(2)));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.jumpToLatest));
    await tester.pumpAndSettle();
    expect(offset(152), closeTo(0, 1));
  });

  testWidgets('Long articles lay out nearby blocks and scroll to later blocks',
      (tester) async {
    final html = [for (var i = 0; i < 120; i++) '<p>Paragraph $i</p>'].join();
    await tester.pumpWidget(_wrap(CustomScrollView(
      slivers: [
        const SliverToBoxAdapter(child: Text('Article title')),
        ArticleContentView(content: html, maxWidth: 400),
      ],
    )));
    await tester.pumpAndSettle();

    final first = find.text('Paragraph 0', findRichText: true);
    final last = find.text('Paragraph 119', findRichText: true);
    expect(first, findsOneWidget);
    expect(tester.getSize(first).width, lessThanOrEqualTo(400));
    expect(last, findsNothing);

    await tester.scrollUntilVisible(last, 350);
    expect(last, findsOneWidget);
    expect(first, findsNothing);
  });

  testWidgets('Articles with inline media keep off-screen content mounted',
      (tester) async {
    final html =
        '<video></video>${List.filled(120, '<p>Body</p>').join()}<p>End</p>';
    await tester.pumpWidget(_wrap(CustomScrollView(
      slivers: [ArticleContentView(content: html)],
    )));
    final end = find.text('End', findRichText: true);
    expect(end, findsOneWidget);
    expect(tester.getTopLeft(end).dy, greaterThan(600));
  });

  testWidgets('The gallery swipes at fit size and pans when zoomed',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [cacheImagesProvider.overrideWithValue(false)],
      child: const MaterialApp(
        home: ImageViewerPage(imageUrls: [
          'https://example.invalid/first.jpg',
          'https://example.invalid/second.jpg',
        ]),
      ),
    ));
    await tester.pumpAndSettle();

    final visibleImage = find.byType(InteractiveViewer).hitTestable();
    await tester.timedDrag(
      visibleImage,
      const Offset(-300, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);

    final viewer = tester.widget<InteractiveViewer>(visibleImage);
    viewer.transformationController!.value = Matrix4.diagonal3Values(2, 2, 1);
    await tester.pumpAndSettle();
    await tester.timedDrag(
      visibleImage,
      const Offset(300, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);

    await tester.tap(find.text('▦'));
    await tester.pumpAndSettle();
    expect(find.byType(GridView), findsOneWidget);
  });

  testWidgets('The empty article placeholder can be rendered as a sliver',
      (tester) async {
    await tester.pumpWidget(_wrap(const CustomScrollView(
      slivers: [ArticleContentView(content: '')],
    )));
    expect(find.text('No content available'), findsOneWidget);
  });
}
