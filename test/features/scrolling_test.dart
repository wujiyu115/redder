import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import 'package:reeder/features/article_detail/widgets/article_content_view.dart';
import 'package:reeder/features/article_list/article_list_controller.dart';
import 'package:reeder/features/article_list/article_list_page.dart';
import 'package:reeder/features/image_viewer/image_viewer_page.dart';
import 'package:reeder/features/source_list/source_list_page.dart';
import 'package:reeder/features/source_list/widgets/source_item.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/providers/settings_provider.dart';

Widget _wrap(Widget page) => ProviderScope(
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

    final l10n = AppLocalizations.of(tester.element(find.text('Tech folder')))!;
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
    expect(saved.timelineId, 'feed_1');
    expect(saved.scrollOffset, closeTo(position.pixels, 0.01));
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
  });

  testWidgets('The empty article placeholder can be rendered as a sliver',
      (tester) async {
    await tester.pumpWidget(_wrap(const CustomScrollView(
      slivers: [ArticleContentView(content: '')],
    )));
    expect(find.text('No content available'), findsOneWidget);
  });
}
