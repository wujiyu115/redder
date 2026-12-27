import 'package:drift/drift.dart' show Value;
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/router/app_router.dart';
import 'package:reeder/features/article_detail/article_paging_preference.dart';
import 'package:reeder/features/article_detail/reading_store.dart';
import 'package:reeder/features/article_detail/widgets/article_content_view.dart';
import 'package:reeder/features/article_detail/widgets/reading_progress.dart';
import 'package:reeder/features/image_viewer/image_viewer_page.dart';
import 'package:reeder/l10n/app_localizations.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  final now = DateTime.now();
  final story =
      List.generate(65, (i) => '<p>Paragraph $i ${'reading ' * 10}</p>').join();
  final progress = find.byType(ReadingProgress);

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Feed', feedUrl: 'feed', createdAt: now, updatedAt: now));
    container = ProviderContainer();
  });

  tearDown(() async {
    container.dispose();
    await AppDatabase.shutdown();
  });

  Future<int> insert(String content, {int minutesAgo = 0}) =>
      db.into(db.feedItems).insert(FeedItemsCompanion.insert(
            feedId: 1,
            title: 'Story $minutesAgo',
            content: Value(content),
            url: 'https://example.com/$minutesAgo',
            publishedAt: now.subtract(Duration(minutes: minutesAgo)),
            fetchedAt: now,
            createdAt: now,
          ));

  Future<void> open(WidgetTester tester, int id) async {
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    container.read(appRouterProvider).push('/timeline/feed_1/article/$id');
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  Future<void> swipe(WidgetTester tester, double dx) async {
    await tester.timedDrag(
        progress, Offset(dx, 0), const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'paging is opt-in, respects paragraph starts and saves reading position',
      (tester) async {
    final id = await insert(story);
    await open(tester, id);
    final scroll = tester.widget<ReadingProgress>(progress).controller;
    final content = tester.state(find.byType(ArticleContentView));
    await swipe(tester, -140);
    expect(scroll.offset, 0);
    await tap(tester, 'Tools');
    await tap(tester, 'Swipe to turn pages');
    expect(tester.state(find.byType(ArticleContentView)), same(content));
    final height = scroll.position.viewportDimension;
    await swipe(tester, 140);
    expect(scroll.offset, 0);
    await swipe(tester, -140);
    final first = scroll.offset;
    expect(first, inInclusiveRange(height * .75, height));
    final top = tester.getTopLeft(progress).dy;
    final paragraphs = find.textContaining('Paragraph ', findRichText: true);
    expect(
        paragraphs.evaluate().any((e) =>
            ((e.renderObject! as RenderBox).localToGlobal(Offset.zero).dy - top)
                .abs() <
            1),
        isTrue);
    await tap(tester, 'Next page');
    final second = scroll.offset;
    expect(second - first, inInclusiveRange(height * .75, height));
    await tap(tester, 'Previous page');
    expect(scroll.offset, first);
    await swipe(tester, 140);
    expect(scroll.offset, 0);
    await swipe(tester, -25);
    expect(scroll.offset, 0);
    await swipe(tester, -140);
    await swipe(tester, -140);
    final saved = await container.read(readingStoreProvider).get(id);
    expect(saved, isNotNull);
    await tap(tester, 'Continuous scroll');
    expect(scroll.offset, second);
    await swipe(tester, -140);
    expect(scroll.offset, second);
    container.read(appRouterProvider).pop();
    await tester.pumpAndSettle();
    await open(tester, id);
    expect(find.text('Next page'), findsNothing);
    expect(tester.widget<ReadingProgress>(progress).controller.offset,
        closeTo(second, 1));
  });

  testWidgets('paging persists across articles and fresh provider containers',
      (tester) async {
    final id = await insert(story);
    final next = await insert(story, minutesAgo: 1);
    await open(tester, id);
    await tap(tester, 'Tools');
    await tap(tester, 'Swipe to turn pages');
    expect(await container.read(articlePagingProvider(7).future), isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    container.dispose();
    container = ProviderContainer();
    await open(tester, next);
    expect(find.text('Next page'), findsOneWidget);
    await tap(tester, 'Tools');
    expect(find.text(AppLocalizations.of(tester.element(progress))!.autoScroll),
        findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, 'Continuous scroll');
    container.read(appRouterProvider).pop();
    await tester.pumpAndSettle();
    await open(tester, id);
    expect(find.text('Next page'), findsNothing);
  });

  testWidgets('enabling paging stops active auto-scroll', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await open(tester, await insert(story));
    final t = AppLocalizations.of(tester.element(progress))!;
    final scroll = tester.widget<ReadingProgress>(progress).controller;
    await tap(tester, t.readingTools);
    await tester.tap(find.text(t.autoScroll));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(scroll.offset, greaterThan(0));
    expect(find.text('100%'), findsOneWidget);
    await tester.tap(find.text(t.readingTools));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tap(tester, 'Swipe to turn pages');
    expect(find.text('100%'), findsNothing);
    final offset = scroll.offset;
    await tester.pump(const Duration(seconds: 1));
    expect(scroll.offset, offset);
  });

  testWidgets(
      'paging preserves selection, full screen, and article edge navigation',
      (tester) async {
    final id = await insert(story);
    final next = await insert('<p>Another article</p>', minutesAgo: 1);
    await open(tester, id);
    final t = AppLocalizations.of(tester.element(progress))!;
    final scroll = tester.widget<ReadingProgress>(progress).controller;
    await tap(tester, t.readingTools);
    await tap(tester, 'Swipe to turn pages');
    final paragraph = find.textContaining('Paragraph 0', findRichText: true);
    await tester
        .longPressAt(tester.getTopLeft(paragraph) + const Offset(25, 12));
    await tester.pumpAndSettle();
    expect(find.text(t.privateNote), findsOneWidget);
    await tester.tapAt(tester.getCenter(progress));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel(t.fullscreenReading));
    await tester.pumpAndSettle();
    expect(find.text('Next page'), findsNothing);
    await swipe(tester, -140);
    final height = scroll.position.viewportDimension;
    expect(scroll.offset, inInclusiveRange(height * .75, height));
    await tester.tap(find.bySemanticsLabel(t.exitFullscreen));
    await tester.pumpAndSettle();
    expect(find.text('Next page'), findsOneWidget);
    await tester.flingFrom(
        tester.getRect(progress).centerRight - const Offset(5, 0),
        const Offset(-200, 0),
        1200);
    await tester.pumpAndSettle();
    expect(tester.widget<ReadingProgress>(progress).article.id, next);
  });

  testWidgets('paging leaves image taps and the left edge back gesture intact',
      (tester) async {
    const url = 'https://example.com/photo.png';
    final id = await insert('<img src="$url" width="200" height="100">$story');
    await open(tester, id);
    await tap(tester, 'Tools');
    await tap(tester, 'Swipe to turn pages');
    final image = find.descendant(
        of: find.byType(ArticleContentView), matching: find.byType(Image));
    await tester.tap(image);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    final viewer = tester.widget<ImageViewerPage>(find.byType(ImageViewerPage));
    expect(viewer.imageUrls, [url]);
    expect(viewer.article?.id, id);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await swipe(tester, -140);
    await tester.flingFrom(
        tester.getRect(progress).centerLeft + const Offset(5, 0),
        const Offset(500, 0),
        1200);
    await tester.pumpAndSettle();
    expect(progress, findsNothing);
  });

  testWidgets('a partial last page stops at the footer and can be turned back',
      (tester) async {
    await open(tester, await insert('<p>Reading text.</p>' * 18));
    final scroll = tester.widget<ReadingProgress>(progress).controller;
    await tap(tester, 'Tools');
    await tap(tester, 'Swipe to turn pages');
    scroll.jumpTo(scroll.position.maxScrollExtent - 30);
    await tester.pumpAndSettle();
    await tap(tester, 'Next page');
    expect(scroll.position.extentAfter, 0);
    await swipe(tester, -140);
    expect(scroll.position.extentAfter, 0);
    expect(find.byKey(const ValueKey('next-article-footer')).hitTestable(),
        findsOneWidget);
    final end = scroll.offset;
    await tap(tester, 'Previous page');
    expect(scroll.offset, lessThan(end));
    await tester.drag(progress, const Offset(0, -100));
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));
  });

  testWidgets(
      'short articles disable both page buttons and support Chinese labels',
      (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await open(tester, await insert('<p>短文</p>'));
    await tap(tester, '阅读工具');
    await tap(tester, '左右翻页');
    for (final label in ['上一页', '下一页']) {
      final button = find.ancestor(
          of: find.text(label), matching: find.byType(CupertinoButton));
      expect(tester.widget<CupertinoButton>(button).onPressed, isNull);
    }
    await swipe(tester, -140);
    expect(tester.widget<ReadingProgress>(progress).controller.offset, 0);
    await tap(tester, '连续滚动');
    expect(find.text('下一页'), findsNothing);
  });
}
