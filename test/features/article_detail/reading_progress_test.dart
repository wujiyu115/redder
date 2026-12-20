import 'dart:async';
import 'dart:io' show Directory, File;
import 'package:dio/dio.dart'
    show InterceptorsWrapper, Response, RequestOptions;
import 'package:reeder/features/article_detail/bilingual_page.dart';
import 'package:reeder/core/network/dio_client.dart';
import 'package:reeder/features/article_detail/article_detail_controller.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/cupertino.dart' show CupertinoIcons, CupertinoPageRoute;
import 'package:flutter/services.dart' show MethodChannel, SystemChannels;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/core/router/app_router.dart';
import 'package:reeder/features/article_list/article_list_controller.dart';
import 'package:reeder/features/article_list/widgets/article_list_item.dart';
import 'package:reeder/features/article_list/widgets/article_list_item_compact.dart';
import 'package:reeder/features/history/reading_history.dart';
import 'package:reeder/features/article_detail/reading_layout.dart';
import 'package:reeder/features/article_detail/widgets/article_content_view.dart';
import 'package:reeder/features/article_detail/reading_store.dart';
import 'package:reeder/features/excerpts/excerpts.dart';
import 'package:reeder/features/excerpts/article_selection.dart';
import 'package:reeder/features/article_detail/widgets/article_action_bar.dart';
import 'package:reeder/features/article_detail/narration.dart';
import 'package:reeder/features/article_detail/widgets/narration_focus.dart';
import 'package:reeder/features/article_detail/widgets/article_header.dart';
import 'package:reeder/features/article_detail/widgets/article_find.dart';
import 'package:reeder/features/article_detail/widgets/reading_progress.dart';
import 'package:reeder/features/source_list/source_list_page.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/widgets/reeder_nav_bar.dart';
import 'package:reeder/shared/providers/settings_provider.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  final now = DateTime.now();
  late int id;
  Future<int> insert(String title, String content, [int? account]) =>
      db.into(db.feedItems).insert(FeedItemsCompanion.insert(
            feedId: 1,
            title: title,
            content: Value(content),
            accountId: Value(account),
            url: 'https://example.com/$title',
            publishedAt: now,
            fetchedAt: now,
            createdAt: now,
          ));

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Feed', feedUrl: 'feed', createdAt: now, updatedAt: now));
    id = await insert(
        'Story',
        List.generate(80, (i) => '<p>Section $i ${'reading ' * 10}</p>')
            .join());
    container = ProviderContainer();
  });
  tearDown(() async {
    container.dispose();
    await AppDatabase.shutdown();
  });

  Future<void> start(WidgetTester tester) async {
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, int itemId) async {
    container.read(appRouterProvider).push('/timeline/feed_1/article/$itemId');
    await tester.pumpAndSettle();
  }

  testWidgets('auto-scroll adjusts speed, pauses on touch and in background, and saves progress', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320,568);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await start(tester);
    await open(tester, id);
    final progress = find.byType(ReadingProgress);
    final t = AppLocalizations.of(tester.element(progress))!;
    final scroll = tester.widget<ReadingProgress>(progress).controller;
    scroll.jumpTo(1300);
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.readingTools));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.autoScroll));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    final delta = scroll.offset - 1300;
    expect(delta, greaterThan(20));
    expect(find.text('100%'),findsOneWidget);
    await tester.tap(find.bySemanticsLabel(t.fasterScroll));
    await tester.pump();
    final from = scroll.offset;
    await tester.pump(const Duration(seconds: 2));
    expect(scroll.offset - from, closeTo(delta * 1.25, 1));
    await tester.tapAt(const Offset(140,180));
    await tester.pumpAndSettle();
    final stopped = scroll.offset;
    await tester.pump(const Duration(seconds: 1));
    expect(scroll.offset,stopped);
    expect(await container.read(readingStoreProvider).get(id),isNotNull);
    await tester.tap(find.bySemanticsLabel(t.resumeScroll));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(scroll.offset,greaterThan(stopped));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(t.resumeScroll), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(t.resumeScroll));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final router = container.read(appRouterProvider);
    router.push('/usage?reading=1');
    await tester.pumpAndSettle();
    expect(find.text(t.readingStats),findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(t.resumeScroll), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(t.stopScroll));
    await tester.pumpAndSettle();
    expect(find.text('125%'),findsNothing);
    expect(tester.takeException(),isNull);
  });

  testWidgets('manual drag takes over from auto-scroll and search closes the controller', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await start(tester);
    await open(tester, id);
    final progress = find.byType(ReadingProgress);
    final t = AppLocalizations.of(tester.element(progress))!;
    final scroll = tester.widget<ReadingProgress>(progress).controller;
    await tester.tap(find.text(t.readingTools));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.autoScroll));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final before = scroll.offset;
    await tester.dragFrom(const Offset(140, 350), const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(scroll.offset,greaterThan(before + 100));
    expect(find.bySemanticsLabel(t.resumeScroll),findsOneWidget);
    await tester.tap(find.bySemanticsLabel(t.resumeScroll));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel(t.findInArticle));
    await tester.pumpAndSettle();
    expect(find.byType(ArticleFindBar),findsOneWidget);
    expect(find.bySemanticsLabel(t.stopScroll),findsNothing);
    expect(tester.takeException(),isNull);
  });

  testWidgets('full-screen auto-scroll stops at the end without opening another article', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await start(tester);
    await open(tester, id);
    final progress = find.byType(ReadingProgress);
    final t = AppLocalizations.of(tester.element(progress))!;
    await tester.tap(find.bySemanticsLabel(t.fullscreenReading));
    await tester.pumpAndSettle();
    final scroll = tester.widget<ReadingProgress>(progress).controller;
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    scroll.jumpTo(scroll.position.maxScrollExtent - 10);
    await tester.pump();
    await tester.tap(find.bySemanticsLabel(t.autoScroll));
    await tester.pump();
    expect(find.bySemanticsLabel(t.pauseScroll),findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(scroll.position.extentAfter,lessThanOrEqualTo(1));
    expect(find.bySemanticsLabel(t.pauseScroll), findsNothing);
    expect(tester.widget<ReadingProgress>(progress).article.id, id);
    expect(await container.read(readingStoreProvider).get(id),isNull);
    expect(tester.takeException(),isNull);
  });

  testWidgets('Aa previews a preset and persists only on closing the panel', (tester) async {
    await start(tester);
    await open(tester, id);
    final l = AppLocalizations.of(tester.element(find.byType(ArticleHeader)))!;
    ArticleContentView body() => tester.widget(find.byType(ArticleContentView));
    expect(body().fontSize, 18);
    final scroll = tester.widget<ReadingProgress>(find.byType(ReadingProgress)).controller;
    scroll.jumpTo(1300);
    await tester.pumpAndSettle();
    final visible = find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().startsWith('Section ')).evaluate().firstWhere((e) {
      final y = (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dy;
      return y > 65 && y < 180;
    });
    final paragraph = (visible.widget as RichText).text.toPlainText();
    await tester.tap(find.text('Aa'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.layoutPresets.split('|').first));
    await tester.pumpAndSettle();
    expect(body().fontSize, 16);
    expect(container.read(readingLayoutProvider).preset, ReadingPreset.comfort);
    await tester.tap(find.text(l.layoutDone));
    await tester.pumpAndSettle();
    expect(container.read(readingLayoutProvider).preset, ReadingPreset.news);
    expect((await db.select(db.appSettingsTable).getSingle()).fontSizeLevel, 3);
    expect(scroll.offset, greaterThan(0));
    expect(tester.getTopLeft(find.text(paragraph,findRichText:true)).dy, inInclusiveRange(30,230));
  });

  testWidgets('narrow reading tools open a scrollable layout panel', (tester) async {
    tester.view.physicalSize = const Size(320, 620);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.view.reset);
    await start(tester);
    await open(tester,id);
    final l = AppLocalizations.of(tester.element(find.byType(ArticleHeader)))!;
    expect(find.text('Aa'), findsNothing);
    await tester.tap(find.bySemanticsLabel(l.readingTools).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.readingLayout));
    await tester.pumpAndSettle();
    expect(find.text(l.layoutDone), findsOneWidget);
    await tester.scrollUntilVisible(find.textContaining(l.layoutMore), 140,
        scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining(l.layoutMore));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text(l.layoutReset), 220,
        scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    expect(find.text(l.layoutReset).hitTestable(), findsOneWidget);
    await tester.tap(find.text(l.layoutDone));
    await tester.pumpAndSettle();
  });

  testWidgets('a leading paragraph precedes the cover and code remains copyable', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final item = await insert('Cover story', '<p>Leading text</p><pre>hello\n  world</pre>');
    await (db.update(db.feedItems)..where((t) => t.id.equals(item))).write(
      const FeedItemsCompanion(imageUrl: Value('https://example.com/cover.jpg')));
    await start(tester);
    await open(tester, item);
    final body = find.byType(ArticleContentView);
    final first = find.text('Leading text',findRichText:true);
    final image = find.descendant(of:body, matching:find.byType(Image));
    expect(tester.getTopLeft(first).dy,lessThan(300));
    expect(tester.getTopLeft(image).dy,greaterThan(tester.getBottomLeft(first).dy));
    final l = AppLocalizations.of(tester.element(body))!;
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'] as String;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.tap(find.text(l.copyCode));
    await tester.pumpAndSettle();
    expect(copied, 'hello\n  world');
    await tester.pump(const Duration(seconds: 3));
  });

  final feed = articleListControllerProvider('feed_1');

  Future<void> openFeed(WidgetTester tester, {int count = 40}) async {
    for (var i = 2; i <= count; i++) {
      await insert('Row $i', '<p>Body $i</p>');
    }
    await start(tester);
    container.read(appRouterProvider).push('/timeline/feed_1');
    await tester.pumpAndSettle();
  }

  testWidgets(
      'return dims in place and removes only after scrolling out without moving the next row',
      (tester) async {
    await openFeed(tester);
    final controller = container.read(feed.notifier);
    await controller.loadMore();
    await tester.pumpAndSettle();
    final window = controller.window;
    final row = find.text('Row 39');
    final next = find.text('Row 38');
    final position = tester.getTopLeft(next);
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(container.read(feed.notifier).window, same(window));
    expect(container.read(feed).requireValue.items, hasLength(40));
    expect(container.read(feed).requireValue.items[1].isRead, isTrue);
    expect(tester.getTopLeft(next), position);
    final list = find.byType(ArticleListItem).first;
    final scroll = Scrollable.of(tester.element(list)).position;
    final top = tester.getTopLeft(list).dy;
    final height =
        tester.getTopLeft(find.byType(ArticleListItem).at(2)).dy - top;
    scroll.jumpTo(height - 2);
    await tester.pumpAndSettle();
    expect(container.read(feed).requireValue.items, hasLength(40));
    scroll.jumpTo(height + 12);
    await tester.pumpAndSettle();
    expect(row, findsNothing);
    expect(tester.getTopLeft(next).dy, closeTo(position.dy - height - 12, .1));
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(row, findsNothing);
    expect(container.read(feed).requireValue.items, hasLength(39));
  });

  testWidgets(
      'return keeps unread overrides, removes read rows on reentry and fades to empty',
      (tester) async {
    await openFeed(tester, count: 2);
    await tester.tap(find.text('Row 2'));
    await tester.pumpAndSettle();
    await container
        .read(articleDetailControllerProvider((2, 'feed_1')).notifier)
        .markAsUnread();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(container.read(feed).requireValue.items.first.isRead, isFalse);
    await tester.tap(find.text('Row 2'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Row 2'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    container.read(appRouterProvider).push('/timeline/feed_1');
    await tester.pumpAndSettle();
    expect(find.text('Row 2'), findsNothing);
    final t = AppLocalizations.of(tester.element(find.text('Story')))!;
    await tester.tap(find.text('Story'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(t.noUnreadArticles), findsOneWidget);
  });

  testWidgets(
      'cancelled edge swipe keeps list unchanged and pop updates only the opened row',
      (tester) async {
    await openFeed(tester);
    final opened = find.text('Row 39');
    final next = find.text('Row 38');
    final controller = container.read(feed.notifier);
    await tester.tap(opened);
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(const Offset(4, 290));
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(8, 0));
      await tester.pump(const Duration(milliseconds: 40));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byType(ArticleHeader), findsOneWidget);
    expect(controller.pendingRemoval, isEmpty);
    expect(container.read(feed).requireValue.items[1].isRead, isFalse);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final sibling =
        find.ancestor(of: next, matching: find.byType(ArticleListItem));
    final original = tester.widget<ArticleListItem>(sibling);
    expect(controller.pendingRemoval, isEmpty);
    await tester.pumpAndSettle();
    expect(controller.pendingRemoval, {39});
    expect(tester.widget<ArticleListItem>(sibling), same(original));
    expect(container.read(feed).requireValue.items[1].content, isNull);
    expect(container.read(feed).requireValue.items[1].isRead, isTrue);
    final scroll = Scrollable.of(tester.element(opened)).position;
    scroll.jumpTo(1500);
    await tester.pumpAndSettle();
    expect(controller.pendingRemoval, isEmpty);
    expect(container.read(feed).requireValue.items.any((row) => row.id == 39),
        isFalse);
    expect(container.read(feed).requireValue.items[1].id, 38);
  });

  testWidgets(
      'removing a whole group above the viewport keeps the following article fixed',
      (tester) async {
    final other = await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Other', feedUrl: 'other', createdAt: now, updatedAt: now));
    for (var i = 2; i <= 20; i++) {
      await insert('Row $i', '<p>Body $i</p>');
    }
    await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
          feedId: other,
          title: 'Solo',
          url: 'https://example.org/solo',
          publishedAt: now,
          fetchedAt: now,
          createdAt: now,
        ));
    await start(tester);
    await container.read(settingsProvider.notifier).toggleGroupByFeed();
    container.read(appRouterProvider).push('/timeline/unread');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Solo'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final list = find.byType(ArticleListItem);
    final scroll = Scrollable.of(tester.element(list.first)).position;
    final before = tester.getTopLeft(find.text('Row 18')).dy;
    final delta = tester.getTopLeft(list.at(1)).dy -
        tester.getTopLeft(list.first).dy +
        40;
    scroll.jumpTo(delta);
    await tester.pumpAndSettle();
    expect(find.text('Solo'), findsNothing);
    expect(
        tester.getTopLeft(find.text('Row 18')).dy, closeTo(before - delta, .1));
  });

  testWidgets(
      'the final read on an exact page boundary checks for remaining unread items',
      (tester) async {
    await openFeed(tester, count: 30);
    final controller = container.read(feed.notifier);
    await db.customStatement('UPDATE feed_items SET is_read = 1');
    for (var i = 1; i <= 30; i++) {
      controller.openedArticle(i);
    }
    await controller.finishReading();
    await tester.pumpAndSettle();
    expect(container.read(feed).requireValue.hasMore, isFalse);
    expect(container.read(feed).requireValue.items, isEmpty);
  });

  testWidgets(
      'return to all articles keeps compact read rows and their position',
      (tester) async {
    await openFeed(tester);
    await container.read(settingsProvider.notifier).toggleHideReadArticles();
    await container.read(settingsProvider.notifier).toggleCompactMode();
    await tester.pumpAndSettle();
    final row = find.text('Row 39');
    final original = tester.getTopLeft(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(row), original);
    final scroll =
        Scrollable.of(tester.element(find.byType(ArticleListItemCompact).first))
            .position;
    scroll.jumpTo(500);
    await tester.pumpAndSettle();
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(row), original);
    expect(container.read(feed).requireValue.items[1].isRead, isTrue);
  });

  testWidgets(
      'bottom tools float over the current paragraph and dismiss on scroll',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await start(tester);
    await open(tester, id);
    final header = find.byType(ArticleHeader);
    final t = AppLocalizations.of(tester.element(header))!;
    final bar = find.byType(ArticleActionBar);
    final tools = find.descendant(of: bar, matching: find.text(t.readingTools));
    expect(find.text(t.openOriginal), findsNothing);
    final button = tester.getCenter(tools);
    final scroll =
        tester.widget<ReadingProgress>(find.byType(ReadingProgress)).controller;
    scroll.jumpTo(1400);
    await tester.pumpAndSettle();
    expect(tester.getCenter(tools), button);
    final before = scroll.offset;
    await tester.tap(tools);
    await tester.pumpAndSettle();
    expect(scroll.offset, before);
    for (final (label, icon) in [
      (t.openOriginal, CupertinoIcons.arrow_up_right_square),
      (t.readAloud, CupertinoIcons.speaker_2),
      (t.chooseVoice, CupertinoIcons.waveform),
    ]) {
      final text = find.text(label);
      final glyph = find.byIcon(icon);
      expect(tester.getCenter(text).dx, closeTo(tester.getCenter(glyph).dx, 1));
      expect(
          tester.getBottomLeft(text).dy, lessThan(tester.getTopLeft(bar).dy));
    }
    await tester.tap(tools);
    await tester.pumpAndSettle();
    expect(find.text(t.readAloud), findsNothing);
    expect(scroll.offset, before);
    await tester.tap(tools);
    await tester.pumpAndSettle();
    await tester.dragFrom(const Offset(100, 180), const Offset(0, -100));
    await tester.pumpAndSettle();
    expect(find.text(t.readAloud), findsNothing);
    expect(scroll.offset, greaterThan(before));
    await tester.tap(tools);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(100, 180));
    await tester.pumpAndSettle();
    expect(find.text(t.readAloud), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Chinese tools fit landscape, back closes the panel and find hides the bar',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(568, 320);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await start(tester);
    await open(tester, id);
    final bar = find.byType(ArticleActionBar);
    final t = AppLocalizations.of(tester.element(bar))!;
    await tester.tap(find.text('阅读工具'));
    await tester.pumpAndSettle();
    expect(find.text(t.bilingual), findsNothing);
    expect(find.text(t.chooseVoice).hitTestable(), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(t.readAloud), findsNothing);
    expect(bar, findsOneWidget);
    await tester.tap(find.text(t.readingTools));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel(t.findInArticle));
    await tester.pumpAndSettle();
    expect(find.byType(ArticleFindBar), findsOneWidget);
    expect(find.text(t.chooseVoice), findsNothing);
    expect(bar, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('article without an original URL keeps the reading tools only',
      (tester) async {
    await db.customStatement("UPDATE feed_items SET url = 'file:///private'");
    await start(tester);
    await open(tester, id);
    final header = find.byType(ArticleHeader);
    final t = AppLocalizations.of(tester.element(header))!;
    await tester.tap(find.text(t.readingTools));
    await tester.pumpAndSettle();
    expect(find.text(t.openOriginal), findsNothing);
    expect(find.text(t.readAloud), findsOneWidget);
    expect(find.text(t.chooseVoice), findsOneWidget);
    expect(find.text(t.bilingual), findsNothing);
  });

  testWidgets('scrolling never hides navigation in normal reading mode',
      (tester) async {
    await start(tester);
    await open(tester, id);
    final view = find.byType(ReadingProgress);
    for (final delta in [-400.0, 180.0]) {
      await tester.timedDrag(
          view, Offset(0, delta), const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(tester.widget<ReederNavBar>(find.byType(ReederNavBar)).opacity, 1);
    }
  });

  testWidgets('fullscreen content extends through the bottom safe area',
      (tester) async {
    tester.view.padding =
        FakeViewPadding(bottom: 34 * tester.view.devicePixelRatio);
    addTearDown(tester.view.resetPadding);
    await start(tester);
    await open(tester, id);
    final view = find.byType(ReadingProgress);
    final t = AppLocalizations.of(tester.element(view))!;
    final height =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    final bar = find.byType(ArticleActionBar);
    expect(tester.getBottomLeft(bar).dy, closeTo(height - 34, 1));
    await tester.tap(find.bySemanticsLabel(t.fullscreenReading));
    await tester.pumpAndSettle();
    expect(bar, findsNothing);
    expect(tester.getBottomLeft(view).dy, closeTo(height, 1));
    final scroll = tester.widget<ReadingProgress>(view).controller;
    for (var i = 0; i < 4 && scroll.position.extentAfter > 1; i++) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
    }
    final next = find.byKey(const ValueKey('next-article-footer'));
    expect(next.hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(next).dy, lessThanOrEqualTo(height - 34));
    await tester.tap(find.bySemanticsLabel(t.exitFullscreen));
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(bar).dy, closeTo(height - 34, 1));
  });

  testWidgets('tapping text reveals the exit button without leaving fullscreen',
      (tester) async {
    await start(tester);
    await open(tester, id);
    final bar = find.byType(ArticleActionBar);
    final t = AppLocalizations.of(tester.element(bar))!;
    await tester.tap(find.bySemanticsLabel(t.fullscreenReading));
    await tester.pumpAndSettle();
    expect(bar, findsNothing);
    final view = find.byType(ReadingProgress);
    await tester.timedDrag(
        view, const Offset(0, -340), const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    final scroll = tester.widget<ReadingProgress>(view).controller;
    final before = scroll.offset;
    final exit = find.bySemanticsLabel(t.exitFullscreen);
    await tester.pump(const Duration(seconds: 4));
    expect(exit, findsNothing);
    await tester.tapAt(const Offset(130, 240));
    await tester.pumpAndSettle();
    expect(bar, findsNothing);
    expect(exit, findsOneWidget);
    expect(scroll.offset, closeTo(before, 1));
    await tester.tap(exit);
    await tester.pumpAndSettle();
    expect(bar, findsOneWidget);
    expect(tester.widget<ReederNavBar>(find.byType(ReederNavBar)).opacity, 1);
    expect(scroll.offset, closeTo(before, 1));
  });

  testWidgets(
      'default fullscreen reveals exit on either scroll direction and back stays in article',
      (tester) async {
    await start(tester);
    await container
        .read(settingsProvider.notifier)
        .toggleDefaultFullscreenReading();
    await open(tester, id);
    final view = find.byType(ReadingProgress);
    final t = AppLocalizations.of(tester.element(view))!;
    final exit = find.bySemanticsLabel(t.exitFullscreen);
    expect(exit, findsOneWidget);
    final scroll = tester.widget<ReadingProgress>(view).controller;
    for (final delta in [-240.0, 120.0]) {
      final offset = scroll.offset;
      await tester.pump(const Duration(seconds: 4));
      expect(exit, findsNothing);
      expect(scroll.offset, offset);
      await tester.timedDrag(
          view, Offset(0, delta), const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(exit, findsOneWidget);
      expect(find.byType(ArticleActionBar), findsNothing);
    }
    await tester.tap(exit);
    await tester.pumpAndSettle();
    expect(tester.widget<ReederNavBar>(find.byType(ReederNavBar)).opacity, 1);
    expect(find.byType(ArticleActionBar), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(t.fullscreenReading));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(ArticleActionBar), findsOneWidget);
    expect(find.byType(ReadingProgress), findsOneWidget);
    expect(container.read(defaultFullscreenReadingProvider), isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(SourceListPage), findsOneWidget);
  });

  testWidgets('Mandarin tracks styled sentences, follows across screens and lets readers scroll away', (tester) async {
    const channel = MethodChannel('flutter_tts');
    final spoken = <String>[];
    final rates = <double>[];
    late Completer<int> done;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getVoices') {
        return [{'name': 'local', 'locale': 'zh-CN'}];
      }
      if (call.method == 'setSpeechRate') rates.add(call.arguments as double);
      if (call.method == 'speak') {
        spoken.add(call.arguments as String);
        done = Completer<int>();
        return done.future;
      }
      if (call.method == 'stop') done.complete(0);
      return 1;
    });
    final item = await insert('Speech', '<p>今天<strong>晴天</strong>。第二句！</p>'
        '${List.generate(40, (i) => '<p>第$i段，${'测试内容' * 16}。</p>').join()}');
    await start(tester);
    await open(tester, item);
    final t = AppLocalizations.of(tester.element(find.byType(ArticleActionBar)))!;
    await tester.tap(find.text(t.readingTools));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.readAloud));
    await tester.pumpAndSettle();
    final scroll = tester.widget<ReadingProgress>(find.byType(ReadingProgress)).controller;
    final player = container.read(narrationProvider.notifier);
    String highlighted() {
      final color = tester.widget<NarrationFocus>(find.byType(NarrationFocus)).color;
      final result = StringBuffer();
      for (final widget in tester.widgetList<RichText>(find.byType(RichText))) {
        widget.text.visitChildren((span) {
          if (span.style?.backgroundColor == color && span is TextSpan) result.write(span.text);
          return true;
        });
      }
      return result.toString();
    }
    expect(find.text(t.mandarinVoice), findsOneWidget);
    expect(spoken.last, '今天晴天。');
    expect(highlighted(), '今天晴天。');
    done.complete(1);
    await tester.pumpAndSettle();
    expect(highlighted(), '第二句！');
    await tester.tap(find.byIcon(CupertinoIcons.forward_end_fill));
    await tester.pumpAndSettle();
    expect(spoken.last, startsWith('第0段'));
    await tester.tap(find.byIcon(CupertinoIcons.backward_end_fill));
    await tester.pumpAndSettle();
    expect(spoken.last, '今天晴天。');
    await tester.tap(find.byIcon(CupertinoIcons.pause_fill));
    await tester.pumpAndSettle();
    expect(container.read(narrationProvider)?.paused, isTrue);
    await tester.tap(find.text('1×'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1.25×'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(CupertinoIcons.play_fill));
    await tester.pumpAndSettle();
    expect(rates.last, .625);
    for (var i = 0; i < 14; i++) {
      done.complete(1);
      await tester.pumpAndSettle();
    }
    expect(highlighted(), spoken.last);
    expect(scroll.offset, greaterThan(500));
    await tester.drag(find.byType(ReadingProgress), const Offset(0, 260));
    await tester.pumpAndSettle();
    expect(find.text(t.returnToNarration), findsOneWidget);
    final stopped = scroll.offset;
    for (var i = 0; i < 9; i++) {
      done.complete(1);
      await tester.pumpAndSettle();
    }
    expect(scroll.offset, stopped);
    await tester.tap(find.text(t.returnToNarration));
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(stopped + 400));
    expect(highlighted(), spoken.last);
    await player.stop();
    await tester.pumpAndSettle();
    expect(find.byType(NarrationFocus), findsNothing);
  });

  testWidgets('switching voice in the reader resumes the same sentence and remembers speed', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final item = await insert('Voice test', '<p>第一句。第二句。第三句。</p>');
    final spoken = <String>[];
    final selected = <String>[];
    Completer<int>? playing;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('flutter_tts'), (call) async {
      if (call.method == 'getVoices') {
        return [
          {'name': 'Tingting', 'locale': 'zh-CN'},
          {'name': 'Li', 'locale': 'zh-CN'},
        ];
      }
      if (call.method == 'setVoice') selected.add(call.arguments['name'] as String);
      if (call.method == 'speak') {
        spoken.add(call.arguments as String);
        playing = Completer<int>();
        return playing!.future;
      }
      if (call.method == 'stop') playing!.complete(0);
      return 1;
    });
    await start(tester);
    await open(tester, item);
    final t = AppLocalizations.of(tester.element(find.byType(ArticleActionBar)))!;
    Future<void> tap(String label) async {
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    await tap(t.readingTools);
    expect(find.text(t.chooseVoice), findsOneWidget);
    await tap(t.readAloud);
    playing!.complete(1);
    await tester.pumpAndSettle();
    await tap('Tingting');
    expect(container.read(narrationProvider)?.paused, isTrue);
    await tap('Li');
    expect(selected.last, 'Li');
    expect(spoken, ['第一句。', '第二句。', '第二句。']);
    await tap('1×');
    await tap('1.5×');
    await tap(t.stopReading);
    await tap(t.readingTools);
    await tap(t.readAloud);
    expect(find.text('1.5×'), findsOneWidget);
    expect(find.text('Li'), findsOneWidget);
    await tap(t.stopReading);
  });

  testWidgets('the middle button stops narration in one tap', (tester) async {
    const channel = MethodChannel('flutter_tts');
    final done = Completer<int>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      if (call.method == 'getVoices') {
        return [
          {'name': 'local', 'locale': 'en-US', 'network_required': '0'}
        ];
      }
      if (call.method == 'speak') return done.future;
      if (call.method == 'stop') done.complete(0);
      return 1;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    await start(tester);
    await open(tester, id);
    final t =
        AppLocalizations.of(tester.element(find.byType(ArticleActionBar)))!;
    await tester.tap(find.text(t.readingTools));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.readAloud));
    await tester.pumpAndSettle();
    expect(find.text(t.chooseVoice), findsNothing);
    expect(find.byIcon(CupertinoIcons.stop_circle), findsOneWidget);
    await tester.tap(find.text(t.stopReading));
    await tester.pumpAndSettle();
    expect(done.isCompleted, isTrue);
    expect(find.text(t.readingTools), findsOneWidget);
  });

  testWidgets('media with only an original link gets a direct shortcut',
      (tester) async {
    await db.customStatement(
        "UPDATE feed_items SET audio_url='https://example.org/sound.mp3', content_type=1");
    await start(tester);
    await open(tester, id);
    final bar = find.byType(ArticleActionBar);
    final t = AppLocalizations.of(tester.element(bar))!;
    expect(find.descendant(of: bar, matching: find.text(t.openOriginal)),
        findsOneWidget);
    expect(find.text(t.readingTools), findsNothing);
    expect(find.text(t.readAloud), findsNothing);
  });

  for (final fail in [false, true]) {
    testWidgets(
        'bilingual opt-in, original fallback and cancel (failure=$fail)',
        (tester) async {
      final content = '<p>First sentence</p><script>secret</script><p hidden>hidden</p>'
          '${List.generate(20, (i) => '<p>Part $i</p>').join()}';
      final item = await insert('Private title', content);
      await start(tester);
      await open(tester, item);
      final context = tester.element(find.byType(ArticleActionBar));
      final t = AppLocalizations.of(context)!;
      Navigator.of(context).push(CupertinoPageRoute<void>(
          builder: (_) => BilingualPage(content: content, account: null)));
      await tester.pumpAndSettle();
      expect(find.text(t.translationConsent), findsOneWidget);
      final requests = <RequestOptions>[];
      final client = container.read(translationClientProvider);
      client.interceptors
          .add(InterceptorsWrapper(onRequest: (options, handler) {
        requests.add(options);
        if (requests.length == 1) {
          handler.resolve(Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'translatedText': fail ? [] : List.generate(8, (i) => '译文 $i')
              }));
        }
      }));
      await tester.enterText(
          find.byType(EditableText), 'http://insecure.test/translate');
      await tester.pump();
      await tester.tap(find.text(t.translateNow));
      await tester.pump();
      await tester.enterText(
          find.byType(EditableText), 'https://service.test/translate');
      await tester.pump();
      expect(requests, isEmpty);
      await tester.tap(find.text(t.translateNow));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(requests.length, fail ? 1 : 2);
      expect(requests.first.followRedirects, isFalse);
      expect(requests.first.data, {
        'q': ['First sentence', for (int i = 0; i < 7; i++) 'Part $i'],
        'source': 'auto',
        'target': 'zh',
        'format': 'text'
      });
      expect(find.text('First sentence'), findsOneWidget);
      expect(find.text(fail ? t.translationFailed : '译文 0'), findsOneWidget);
      Navigator.of(tester.element(find.byType(BilingualPage))).pop();
      await tester.pumpAndSettle();
      expect(requests.last.cancelToken!.isCancelled, isTrue);
      expect(find.text('Private title'), findsOneWidget);
      expect(requests.length, fail ? 1 : 2);
    });
  }

  test(
      'article matches include title and inline emphasis, exclude hidden text and attributes',
      () {
    const body =
        '<p><a href="https://test/a+b">A<b>+</b>b</a> a+b &amp;</p><script>a+b</script><p hidden>a+b</p>';
    final hits = ArticleMatches('A+B', body, 'a+b');
    expect(hits.count, 3);
    expect(hits.inTitle, isTrue);
    hits.move(1);
    expect(hits.content, contains('id="${hits.anchor}"'));
    expect(hits.content, contains('href="https://test/a+b"'));
    expect(hits.content, contains('&amp;'));
    hits.move(-1);
    expect(hits.inTitle, isTrue);
    hits.move(-1);
    expect(hits.index, 2);
    expect(hits.source, body);
  });

  testWidgets(
      'search opens the matching paragraph, previous and next cross the lazy viewport',
      (tester) async {
    await db.customStatement(
        "UPDATE feed_items SET content = '<p>Target</p>' || content || '<p>Target</p>'");
    await start(tester);
    final text =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    await tester.tap(find.bySemanticsLabel(text.search));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'Section 75');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Story', findRichText: true));
    await tester.pumpAndSettle();
    expect(find.text('1/1'), findsOneWidget);
    final scroll =
        tester.widget<ReadingProgress>(find.byType(ReadingProgress)).controller;
    expect(scroll.offset, greaterThan(1000));
    await tester.enterText(find.byType(EditableText), 'target');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('1/2'), findsOneWidget);
    expect(scroll.offset, lessThan(500));
    await tester.tap(find.bySemanticsLabel(text.previousHit));
    await tester.pumpAndSettle();
    expect(find.text('2/2'), findsOneWidget);
    expect(scroll.offset, greaterThan(1000));
    await tester.tap(find.bySemanticsLabel(text.nextHit));
    await tester.pumpAndSettle();
    expect(scroll.offset, lessThan(500));
    expect(await container.read(readingStoreProvider).get(id), isNull);
    await tester.enterText(find.byType(EditableText), 'missing');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text(text.noArticleHit), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(ArticleFindBar),
            matching: find.text(text.openOriginal)),
        findsOneWidget);
    await tester.tap(find.bySemanticsLabel(text.cancel));
    await tester.pumpAndSettle();
    expect(find.byType(ArticleFindBar), findsNothing);
  });

  testWidgets(
      'reader content replacement rechecks the query and keeps the original link',
      (tester) async {
    final interceptor = InterceptorsWrapper(onRequest: (options, handler) {
      handler.resolve(Response<String>(
          requestOptions: options,
          statusCode: 200,
          data: '<article><p>Updated body</p></article>'));
    });
    DioClient.instance.dio.interceptors.add(interceptor);
    addTearDown(() => DioClient.instance.dio.interceptors.remove(interceptor));
    await start(tester);
    final text =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    await open(tester, id);
    await tester.tap(find.bySemanticsLabel(text.findInArticle));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'Section 13');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('1/1'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(text.readerView));
    await tester.pumpAndSettle();
    expect(find.text(text.noArticleHit), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(ArticleFindBar),
            matching: find.text(text.openOriginal)),
        findsOneWidget);
    await tester.tap(find.bySemanticsLabel(text.readerView));
    await tester.pumpAndSettle();
    expect(find.text('1/1'), findsOneWidget);
  });

  testWidgets(
      'long press text to add a private note, reopen, navigate and delete it',
      (tester) async {
    final story = await insert(
        'Highlights', '<p>Selected paragraph</p><p>Original ending.</p>');
    await start(tester);
    final text =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    await open(tester, story);
    final paragraph =
        find.textContaining('Selected paragraph', findRichText: true);
    await tester
        .longPressAt(tester.getTopLeft(paragraph) + const Offset(25, 12));
    await tester.pumpAndSettle();
    await tester.tap(find.text(text.privateNote));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'personal');
    await tester.tap(find.text(text.save));
    await tester.pumpAndSettle();
    final entry = await db.customSelect('SELECT * FROM excerpts').getSingle();
    expect(entry.read<String>('note'), 'personal');
    expect(entry.read<String>('quote'), 'Selected');
    expect(entry.read<String>('context'), contains('paragraph'));
    container.read(appRouterProvider).pop();
    await tester.pumpAndSettle();
    await open(tester, story);
    final button = find.text('${text.myExcerpts} · 1');
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('personal'));
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel(text.delete));
    await tester.pumpAndSettle();
    await tester.tap(find.text(text.delete));
    await tester.pumpAndSettle();
    expect(await db.customSelect('SELECT * FROM excerpts').get(), isEmpty);
    expect(
        (await (db.select(db.feedItems)..where((a) => a.id.equals(story)))
                .getSingle())
            .content,
        '<p>Selected paragraph</p><p>Original ending.</p>');
  });

  test(
      'excerpt keeps its snapshot after removal and matches the original paragraph across markup',
      () async {
    final item = await db.select(db.feedItems).getSingle();
    await saveHighlight(item, 'reading', 'Second reading', 'remember', false);
    final entries = await container.read(excerptsProvider((null, id)).future);
    expect((await container.read(excerptsProvider((3, id)).future)), isEmpty);
    final entry = entries.single;
    final marked = markedArticle(
        '<p>First reading</p><p>Second re<b>ading</b></p>', entries, entry.id);
    expect(marked.$1, startsWith('<p>First reading</p>'));
    expect(marked.$2, isNotNull);
    expect(markedArticle('<p>Changed</p>', entries, entry.id).$2, isNull);
    await db.delete(db.feedItems).go();
    expect(
        (await db.customSelect('SELECT * FROM excerpts').getSingle())
            .read<String>('quote'),
        'reading');
    await db.clearAll();
    expect(await db.customSelect('SELECT * FROM excerpts').get(), isEmpty);
  });

  testWidgets('private notes manage article and podcast notes and export only visible records',
      (tester) async {
    final item = await db.select(db.feedItems).getSingle();
    await saveHighlight(item, 'Section 1', '', '第一行\n第二行', false);
    await saveHighlight(item, 'Highlight only', '', '', false);
    await db.customStatement(
        "INSERT INTO feed_items(id,feed_id,title,url,audio_url,published_at,fetched_at,created_at) VALUES(2,1,'Talk','https://example.com/show','clip',1,1,1)");
    final mark = await saveTimestamp(2, null, 'clip', 1338, 'Interview');
    await updateNote(mark, 'Replay', tags: 'Work');
    await db.customStatement(
        "INSERT INTO excerpts(scope,article_id,title,source,url,quote,context,note,reader,saved_ms) VALUES(7,9,'Other account','','','Hidden','','Secret',0,1)");
    final messenger = tester.binding.defaultBinaryMessenger;
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    const share = MethodChannel('dev.fluttercommunity.plus/share');
    final temp = Directory.systemTemp.createTempSync('reeder-notes-');
    addTearDown(() => temp.deleteSync(recursive: true));
    messenger.setMockMethodCallHandler(paths, (_) async => temp.path);
    messenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
        (_) async => null);
    await start(tester);
    final t = AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    await tester.tap(find.text(t.reading.toUpperCase()));
    await tester.pumpAndSettle();
    expect(find.text(t.unread), findsNothing);
    await tester.tap(find.text(t.privateNotes));
    await tester.pumpAndSettle();
    expect(find.text('第一行\n第二行'), findsOneWidget);
    expect(find.text('Replay'), findsOneWidget);
    expect(find.text('Highlight only'), findsNothing);
    expect(find.text('Secret'), findsNothing);

    Future<String> export(int count) async {
      String? result;
      messenger.setMockMethodCallHandler(share, (call) async {
        final file = File(call.arguments['paths'].single as String);
        result = file.readAsStringSync();
        return 'saved';
      });
      await tester.tap(find.text(t.exportNotes(count)));
      // File I/O uses real time, while platform messages use the test clock.
      for (var i = 0; i < 100 && result == null; i++) {
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      }
      await tester.pumpAndSettle();
      expect(result, isNotNull);
      return result!;
    }

    final all = await export(2);
    for (final value in ['第一行\n第二行', '## Story', 'Section 1', 'Replay',
        '22:18 · Interview', '#Work', '<https://example.com/show>']) {
      expect(all, contains(value));
    }
    expect(all, isNot(contains('Secret')));
    expect(all, isNot(contains('Highlight only')));
    await tester.enterText(find.byType(EditableText), '第二行');
    await tester.pumpAndSettle();
    expect(find.text('Replay'), findsNothing);
    expect(find.text(t.exportNotes(1)), findsOneWidget);
    await tester.enterText(find.byType(EditableText), '');
    await tester.pumpAndSettle();
    await tester.tap(find.text('#Work').first);
    await tester.pumpAndSettle();
    expect(find.text('Section 1'), findsNothing);
    await tester.tap(find.bySemanticsLabel(t.editPrivateNote));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).at(1), 'Listen again');
    await tester.tap(find.text(t.save));
    await tester.pumpAndSettle();
    final filtered = await export(1);
    expect(filtered, contains('Listen again'));
    expect(filtered, isNot(contains('第一行')));
    await tester.tap(find.bySemanticsLabel(t.delete));
    await tester.pumpAndSettle();
    expect(find.text(t.removePrivateNote), findsOneWidget);
    await tester.tap(find.text(t.delete));
    await tester.pumpAndSettle();
    expect(find.text(t.exportNotes(0)), findsOneWidget);
    expect(find.text(t.noResultsFound), findsOneWidget);
    await tester.tap(find.text('✓ Work'));
    await tester.pumpAndSettle();
    expect(find.text(t.exportNotes(1)), findsOneWidget);
    final kept = await container.read(excerptsProvider((null, 2)).future);
    expect(kept.single.note, isEmpty);
    expect(kept.single.tags, ['Work']);
    expect(kept.single.second, 1338);
    await tester.tap(find.bySemanticsLabel(t.editPrivateNote));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).at(1), '  ');
    await tester.tap(find.text(t.save));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.cancel));
    await tester.pumpAndSettle();
    expect(find.text('第一行\n第二行'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(t.delete));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.delete));
    await tester.pumpAndSettle();
    expect(find.text(t.noPrivateNotes), findsOneWidget);
    final highlights = await container.read(excerptsProvider((null, item.id)).future);
    expect(highlights.map((e) => e.quote), contains('Section 1'));
  });

  testWidgets(
      'unified excerpts search, label, export, jump to text and retain missing sources',
      (tester) async {
    final item = await db.select(db.feedItems).getSingle();
    await saveHighlight(
        item, 'Section 75', 'Section 75 reading', 'Saved phrase', false);
    await db.customStatement(
        "INSERT INTO feed_items(id,feed_id,title,url,audio_url,published_at,fetched_at,created_at) VALUES(2,1,'Talk','https://example.com/show','clip',1,1,1)");
    await saveTimestamp(2, null, 'clip', 1338, 'Interview');
    // A later change to the feed default must not move an RSS highlight into the reader copy.
    await db.customStatement('UPDATE feeds SET auto_reader_view=1 WHERE id=1');
    await db.customStatement(
        "INSERT INTO article_cache(article_id,html) VALUES(1,'<p>Different reader copy</p>')");
    await start(tester);
    final t = AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    await tester.tap(find.bySemanticsLabel(t.myExcerpts));
    await tester.pumpAndSettle();
    const audio = '22:18 · Interview';
    expect(tester.getTopLeft(find.text(audio)).dy,
        lessThan(tester.getTopLeft(find.text('Section 75')).dy));
    await tester.enterText(find.byType(EditableText), '22:18');
    await tester.pumpAndSettle();
    expect(find.text('Section 75'), findsNothing);
    await tester.tap(find.bySemanticsLabel(t.editExcerpt));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).at(1), 'listen again');
    await tester.enterText(find.byType(EditableText).last, 'Music，Work,Music');
    await tester.tap(find.text(t.save));
    await tester.pumpAndSettle();
    final entries = await container.read(excerptsProvider((null, null)).future);
    expect(entries.first.tags, ['Music', 'Work']);
    final export = excerptsMarkdown(entries);
    for (final value in [
      '## Talk',
      'Feed',
      '22:18',
      'Interview',
      'listen again',
      '#Music',
      'Section 75',
      'Saved phrase',
      '<https://example.com/show>'
    ]) {
      expect(export, contains(value));
    }
    await tester.enterText(find.byType(EditableText), '');
    await tester.pumpAndSettle();
    await tester.tap(find.text('#Music'));
    await tester.pumpAndSettle();
    expect(find.text('Section 75'), findsNothing);
    await tester.tap(find.text('✓ Music'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'saved phrase');
    await tester.pumpAndSettle();
    expect(find.text(audio), findsNothing);
    await tester.tap(find.text('Section 75'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<ReadingProgress>(find.byType(ReadingProgress))
            .controller
            .offset,
        greaterThan(1000));
    container.read(appRouterProvider).pop();
    await tester.pumpAndSettle();
    await db.delete(db.feedItems).go();
    await tester.tap(find.text('Section 75'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(t.excerptUnavailable), findsOneWidget);
    expect(find.text('Saved phrase'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  for (final enable in [false, true]) {
    testWidgets('reader suggestion waits for consent, enable=$enable',
        (tester) async {
      final response = Completer<String>();
      var calls = 0;
      final interceptor =
          InterceptorsWrapper(onRequest: (options, handler) async {
        calls++;
        handler.resolve(Response<String>(
            requestOptions: options,
            data: await response.future,
            statusCode: 200));
      });
      DioClient.instance.dio.interceptors.add(interceptor);
      addTearDown(
          () => DioClient.instance.dio.interceptors.remove(interceptor));
      final summaries = [
        for (var i = 0; i < 4; i++)
          await insert('Post$i', '<p>Brief summary…</p>')
      ];
      await start(tester);
      final text =
          AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
      await open(tester, summaries.last);
      expect(calls, 0);
      expect(find.text(text.readerSuggestion), findsOneWidget);
      await tester
          .tap(find.text(enable ? text.enableReader : text.ignoreReader));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect((await db.select(db.feeds).getSingle()).autoReaderView, enable);
      expect(calls, enable ? 1 : 0);
      final current =
          articleDetailControllerProvider((summaries.last, 'feed_1'));
      expect(container.read(current).requireValue.displayContent,
          contains('Brief summary'));
      if (enable) {
        expect(container.read(current).requireValue.isReaderLoading, isTrue);
        container.read(appRouterProvider).pop();
        await tester.pumpAndSettle();
        await db.customStatement('UPDATE feeds SET auto_reader_view=0');
        await open(tester, summaries.first);
        response.complete('<article><p>Previous post</p></article>');
        await tester.pumpAndSettle();
        expect(
            container
                .read(articleDetailControllerProvider(
                    (summaries.first, 'feed_1')))
                .requireValue
                .readerContent,
            isNull);
      } else {
        container.read(appRouterProvider).pop();
        await tester.pumpAndSettle();
        await open(tester, summaries.first);
        expect(calls, 0);
      }
      expect(find.text(text.readerSuggestion), findsNothing);
    });
  }

  testWidgets('dragging past the article end keeps the last paragraph still',
      (tester) async {
    await start(tester);
    await open(tester, id);
    final view = find.byType(ReadingProgress);
    final position = tester.widget<ReadingProgress>(view).controller.position;
    for (var i = 0; i < 4 && position.extentAfter > 1; i++) {
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
    }
    expect(position.extentAfter, lessThanOrEqualTo(1));
    final last = find.textContaining('Section 79', findRichText: true);
    final end = tester.getTopLeft(last).dy;
    final drag = await tester.startGesture(tester.getCenter(view));
    for (var i = 0; i < 4; i++) {
      await drag.moveBy(const Offset(0, -40));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getTopLeft(last).dy, closeTo(end, 1));
    }
    await drag.up();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(last).dy, closeTo(end, 1));
    expect(find.byKey(const ValueKey('next-article-footer')).hitTestable(),
        findsOneWidget);
    await tester.drag(view, const Offset(0, 120));
    await tester.pumpAndSettle();
    expect(position.extentAfter, greaterThan(0));
  },
      variant: const TargetPlatformVariant(<TargetPlatform>{
        TargetPlatform.iOS,
        TargetPlatform.android,
      }));

  testWidgets(
      'opening alone does not count, manual scrolling resumes after restart and font change',
      (tester) async {
    await start(tester);
    await open(tester, id);
    final store = container.read(readingStoreProvider);
    final view = find.byType(ReadingProgress);
    expect(await store.get(id), isNull);
    await tester.drag(view, const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(await store.get(id), isNull);
    await tester.drag(view, const Offset(0, -1100));
    await tester.pumpAndSettle();
    final position = (await store.get(id))!;
    expect(position.fraction, greaterThan(.05));
    expect(position.anchor, isNotEmpty);
    expect((await db.select(db.feedItems).getSingle()).isRead, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await container.read(settingsProvider.notifier).setFontSizeLevel(5);
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    container = ProviderContainer();
    await start(tester);
    final text =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    await tester.tap(find.textContaining(text.resumeReading));
    await tester.pumpAndSettle();
    final controller = tester.widget<ReadingProgress>(view).controller;
    expect(controller.offset, greaterThan(0));
    final paragraph =
        find.textContaining(position.anchor!.trim(), findRichText: true);
    expect(paragraph, findsOneWidget);
    expect(tester.getTopLeft(paragraph).dy - tester.getTopLeft(view).dy,
        closeTo(position.anchorOffset, 3));
    expect(await container.read(readingStoreProvider).get(id), position);
    // A lazy sliver refines its extent as the final paragraphs are laid out.
    for (var i = 0; i < 4 && controller.position.extentAfter > 1; i++) {
      await tester.drag(
          view, Offset(0, -controller.position.extentAfter - 100));
      await tester.pumpAndSettle();
    }
    expect(controller.position.extentAfter, lessThanOrEqualTo(1));
    expect(await container.read(readingStoreProvider).get(id), isNull);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.textContaining(text.resumeReading), findsNothing);
  });

  testWidgets(
      'actual visits group by local day, clearing history preserves progress and stars',
      (tester) async {
    final other = await insert('Private', 'Body', 7);
    final articles = await db.select(db.feedItems).get();
    final story = articles.firstWhere((row) => row.id == id);
    await recordVisit(articles.firstWhere((row) => row.id == other), now);
    await start(tester);
    final text =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    await open(tester, id);
    await tester.drag(find.byType(ReadingProgress), const Offset(0, -1000));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(await db.select(db.readingHistory).get(), hasLength(2));
    await recordVisit(story, now);
    final prior = DateTime(now.year, now.month, now.day - 1, 12);
    await recordVisit(story, prior);
    await (db.update(db.feedItems)..where((a) => a.id.equals(id)))
        .write(const FeedItemsCompanion(isStarred: Value(true)));
    await tester.tap(find.bySemanticsLabel(text.readingHistory));
    await tester.pumpAndSettle();
    expect(find.text('Story'), findsNWidgets(2));
    expect(find.text(prior.toIso8601String().split('T').first), findsOneWidget);
    expect(find.text('Private'), findsNothing);
    await tester.tap(find.bySemanticsLabel(text.clearReadingHistory));
    await tester.pumpAndSettle();
    await tester.tap(find.text(text.clear));
    await tester.pumpAndSettle();
    expect(find.text(text.noReadingHistory), findsOneWidget);
    expect((await db.select(db.readingHistory).getSingle()).articleId, other);
    expect(await container.read(readingStoreProvider).get(id), isNotNull);
    final saved = await (db.select(db.feedItems)..where((a) => a.id.equals(id)))
        .getSingle();
    expect(saved.isRead && saved.isStarred, isTrue);
  });

  testWidgets('restores offset after content briefly collapses', (tester) async {
    final article = await db.select(db.feedItems).getSingle();
    final controller = ScrollController();
    final bodyKey = GlobalKey();
    final expanded = ValueNotifier(true);
    addTearDown(controller.dispose);
    addTearDown(expanded.dispose);
    await tester.pumpWidget(ProviderScope(
      child: WidgetsApp(
        color: const Color(0xFF000000),
        pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
          settings: settings,
          pageBuilder: (context, _, __) => builder(context),
        ),
        home: ReederTheme(
          data: lightTheme,
          child: ReadingProgress(
            article: article,
            controller: controller,
            readerView: false,
            bodyKey: bodyKey,
            child: ValueListenableBuilder<bool>(
              valueListenable: expanded,
              builder: (context, value, _) => CustomScrollView(
                controller: controller,
                slivers: [
                  SliverToBoxAdapter(
                    key: bodyKey,
                    child: SizedBox(height: value ? 5000 : 0),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    controller.jumpTo(1200);
    await tester.pump();
    expect(controller.offset, 1200);
    final beforeCollapse =
        tester.widget<FractionallySizedBox>(find.byType(FractionallySizedBox)).widthFactor!;
    expanded.value = false;
    await tester.pump();
    expect(controller.offset, 0);
    expanded.value = true;
    await tester.pump();
    await tester.pump();
    expect(controller.offset, greaterThan(0));
    final afterCollapse =
        tester.widget<FractionallySizedBox>(find.byType(FractionallySizedBox)).widthFactor!;
    expect(afterCollapse, greaterThanOrEqualTo(beforeCollapse));
  });

  testWidgets('missing paragraph falls back to relative position',
      (tester) async {
    await container.read(readingStoreProvider).save(
        ReadingPosition(
          articleId: id,
          fraction: .4,
          anchor: 'Removed paragraph',
          anchorOffset: 0,
          readerView: false,
          updatedMs: 1,
        ),
        null);
    await start(tester);
    await open(tester, id);
    final position = tester
        .widget<ReadingProgress>(find.byType(ReadingProgress))
        .controller
        .position;
    expect(position.pixels / position.maxScrollExtent, closeTo(.4, .03));
  });

  testWidgets('short articles and programmatic scrolls do not create progress',
      (tester) async {
    final short = await insert('Short', '<p>Brief</p>');
    await start(tester);
    await open(tester, short);
    await tester.drag(find.byType(ReadingProgress), const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await open(tester, id);
    tester
        .widget<ReadingProgress>(find.byType(ReadingProgress))
        .controller
        .jumpTo(500);
    await tester.pumpAndSettle();
    expect(await db.select(db.readingPositions).get(), isEmpty);
  });

  testWidgets(
      'the reading list can dismiss one row and resume an older article on a small screen',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final store = container.read(readingStoreProvider);
    for (var i = 0; i < 12; i++) {
      final article = i == 0 ? id : await insert('Article $i', '<p>Body</p>');
      await store.save(
          ReadingPosition(
              articleId: article,
              fraction: .4,
              anchorOffset: 0,
              readerView: false,
              updatedMs: i + 1),
          null);
    }
    await start(tester);
    final text =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    await tester.tap(find.bySemanticsLabel('${text.readingList} (12)'));
    await tester.pumpAndSettle();
    await tester
        .tap(find.bySemanticsLabel(text.dismissReading).hitTestable().first);
    await tester.pumpAndSettle();
    expect(find.text('${text.readingList} (11)'), findsOneWidget);
    expect(find.text('Article 11'), findsNothing);
    await tester.scrollUntilVisible(find.text('Story'), 140,
        scrollable: find
            .descendant(
                of: find.byType(ListView), matching: find.byType(Scrollable))
            .last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Story'));
    await tester.pumpAndSettle();
    final reading =
        tester.widget<ReadingProgress>(find.byType(ReadingProgress));
    expect(reading.article.id, id);
    expect(reading.controller.offset, greaterThan(0));
  });

  testWidgets(
      'home dismisses only the selected article and keeps progress and other accounts',
      (tester) async {
    final older = await insert('Earlier', 'Earlier story');
    final other = await insert('Other', 'Private', 2);
    final store = container.read(readingStoreProvider);
    final progress = ReadingPosition(
        articleId: id,
        fraction: .6,
        anchorOffset: 0,
        readerView: false,
        updatedMs: 1);
    await store.save(progress.copyWith(articleId: older, updatedMs: 0), null);
    await store.save(progress, null);
    await store.save(progress.copyWith(articleId: other, updatedMs: 2), 2);
    await store.save(progress.copyWith(articleId: other, fraction: .1), null);
    await start(tester);
    expect(find.text('Story'), findsOneWidget);
    expect(find.text('Other'), findsNothing);
    final text =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    expect(find.bySemanticsLabel('${text.readingList} (2)'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(text.dismissReading));
    await tester.pumpAndSettle();
    expect(find.text('Story'), findsNothing);
    expect(find.text('Earlier'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('${text.readingList} (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(text.dismissAllResume));
    await tester.pumpAndSettle();
    expect(find.text('Earlier'), findsNothing);
    expect(await store.get(id), progress);
    expect((await store.get(older))!.fraction, .6);
    expect((await store.get(other))!.fraction, .6);
    await store.save(
        progress.copyWith(
            articleId: older,
            updatedMs: DateTime.now().millisecondsSinceEpoch + 1),
        null);
    await tester.pumpAndSettle();
    expect(find.text('Earlier'), findsOneWidget);
    expect(
        (await db.select(db.feedItems).get()).every((a) => !a.isRead), isTrue);
    await db.clearAll();
    expect(await store.get(other), isNull);
  });
}
