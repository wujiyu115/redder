import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/router/app_router.dart';
import 'package:reeder/data/repositories/tag_repository.dart';
import 'package:reeder/data/services/scroll_position_service.dart';
import 'package:reeder/features/article_detail/article_detail_page.dart';
import 'package:reeder/features/article_detail/narration.dart';
import 'package:reeder/features/article_detail/widgets/article_find.dart';
import 'package:reeder/features/article_detail/widgets/reading_progress.dart';
import 'package:reeder/features/article_list/article_list_page.dart';
import 'package:reeder/shared/providers/scheduled_tasks_provider.dart';
import 'package:reeder/shared/providers/settings_provider.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late SortOrder order;
  late bool unreadOnly;
  final tags = TagRepository();
  const path = '/timeline/feed_1';
  final detail = find.byType(ArticleDetailPage);
  final list = find.byType(ArticleListPage);
  final now = DateTime.now();

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    await tags.initializeBuiltInTags();
    container = ProviderContainer(overrides: [
      scrollPositionServiceProvider.overrideWithValue(ScrollPositionService()),
      sortOrderProvider.overrideWith((ref) => order),
      hideReadArticlesProvider.overrideWith((ref) => unreadOnly),
      scheduledTasksProvider.overrideWith((ref) {}),
    ]);
    await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Feed', feedUrl: 'feed', createdAt: now, updatedAt: now));
    await db.batch((batch) {
      for (var i = 1; i <= 20; i++) {
        batch.insert(
            db.feedItems,
            FeedItemsCompanion.insert(
                feedId: 1,
                title: 'Story $i',
                url: 'https://example.com/$i',
                content: Value('<p>Reading $i</p>' * 40),
                publishedAt: now.subtract(Duration(minutes: i)),
                fetchedAt: now,
                createdAt: now));
      }
    });
  });

  tearDown(() async {
    container.dispose();
    await AppDatabase.shutdown();
  });

  Future<void> open(WidgetTester tester,
      {int? id, bool oldest = false, bool unread = false}) async {
    order = oldest ? SortOrder.oldest : SortOrder.newest;
    unreadOnly = unread;
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const ReederApp()));
    await tester.pumpAndSettle();
    container
        .read(appRouterProvider)
        .push(id == null ? path : '$path/article/$id');
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  int article(WidgetTester tester) =>
      tester.widget<ArticleDetailPage>(detail).articleId;
  ScrollController timeline(WidgetTester tester) => tester
      .widget<ListView>(
          find.descendant(of: list, matching: find.byType(ListView)))
      .controller!;
  Future<bool> favorite(int id) async =>
      (await (db.select(db.feedItems)..where((item) => item.id.equals(id)))
              .getSingle())
          .isStarred;

  testWidgets(
      'J/K follow age in oldest-first order and D/A return to the same list',
      (tester) async {
    await open(tester, oldest: true);
    final scroll = timeline(tester);
    await press(tester, LogicalKeyboardKey.keyK);
    expect(article(tester), 19);
    await press(tester, LogicalKeyboardKey.keyJ);
    expect(article(tester), 20);
    await press(tester, LogicalKeyboardKey.keyK);
    expect(article(tester), 19);
    await press(tester, LogicalKeyboardKey.keyD);
    expect(timeline(tester), same(scroll));
    expect(scroll.position.extentAfter, lessThan(1));
    await press(tester, LogicalKeyboardKey.keyA);
    expect(scroll.offset, 0);
  });

  testWidgets('K respects the unread-only timeline in reverse', (tester) async {
    await open(tester, id: 2, unread: true);
    await press(tester, LogicalKeyboardKey.keyJ);
    expect(article(tester), 3);
    await press(tester, LogicalKeyboardKey.keyK);
    expect(article(tester), 1);
  });

  testWidgets('Tab targets a list row and Space scrolls without opening it',
      (tester) async {
    await open(tester);
    Focus.of(tester.element(find.text('Story 1'))).requestFocus();
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.tab);
    expect(Focus.of(tester.element(find.text('Story 2'))).hasFocus, isTrue);
    await press(tester, LogicalKeyboardKey.keyF);
    expect(await favorite(2), isTrue);
    expect(await favorite(1), isFalse);
    await press(tester, LogicalKeyboardKey.space);
    expect(timeline(tester).offset, greaterThan(0));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await press(tester, LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(timeline(tester).offset, 0);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('S restores a saved item on the original list', (tester) async {
    await open(tester);
    final scroll = timeline(tester);
    await press(tester, LogicalKeyboardKey.keyA);
    final saved = await db.select(db.scrollPositions).getSingle();
    final target = await (db.select(db.feedItems)
          ..where((row) => row.id.equals(8)))
        .getSingle();
    await container.read(scrollPositionServiceProvider).savePosition(
        timelineId: saved.timelineId,
        accountId: saved.accountId,
        item: target,
        itemOffset: 0,
        pixels: 0);
    await press(tester, LogicalKeyboardKey.keyJ);
    await press(tester, LogicalKeyboardKey.keyS);
    expect(timeline(tester), same(scroll));
    expect(tester.getTopLeft(find.byKey(const ValueKey<int>(8))).dy,
        closeTo(tester.getTopLeft(find.byType(ListView)).dy, 1));
  });

  testWidgets('Space pauses and resumes narration without repeating the toggle',
      (tester) async {
    await open(tester, id: 1);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('flutter_tts'), (call) async {
      if (call.method == 'getVoices') {
        return [
          {'name': 'English', 'locale': 'en-US'}
        ];
      }
      if (call.method == 'speak') return Completer<int>().future;
      return 1;
    });
    final player = container.read(narrationProvider.notifier);
    final reading = player.read(1, '<p>Reading.</p>', () async {});
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(container.read(narrationProvider)?.paused, isTrue);
    await press(tester, LogicalKeyboardKey.space);
    expect(container.read(narrationProvider)?.paused, isFalse);
    await player.stop();
    await reading;
    await tester.pumpAndSettle();
  });

  testWidgets(
      'Space scrolls, Shift+Space reverses and only a new forward key goes past the end',
      (tester) async {
    await open(tester, id: 1);
    final scroll =
        tester.widget<ReadingProgress>(find.byType(ReadingProgress)).controller;
    await press(tester, LogicalKeyboardKey.space);
    expect(scroll.offset, greaterThan(0));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await press(tester, LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(scroll.offset, 0);
    scroll.jumpTo(scroll.position.maxScrollExtent - 1);
    await tester.pumpAndSettle();
    final next =
        tester.getSemantics(find.byKey(const ValueKey('next-article-footer')));
    expect(next.flagsCollection.isButton, isTrue);
    expect(next.hint, contains('Down Arrow'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(article(tester), 1);
    await press(tester, LogicalKeyboardKey.space);
    expect(article(tester), 2);
    await press(tester, LogicalKeyboardKey.keyS);
    expect(list, findsOneWidget);
  });

  testWidgets(
      'L/B/F affect the visible row and the opened article, O launches externally',
      (tester) async {
    await open(tester);
    MethodCall? launch;
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      launch = call;
      return true;
    });
    await press(tester, LogicalKeyboardKey.keyO);
    expect(launch?.arguments['url'], 'https://example.com/1');
    final ids = [
      (await tags.getLaterTag())!.id,
      (await tags.getBookmarksTag())!.id
    ];
    for (final id in [1, 2]) {
      if (id == 2) await press(tester, LogicalKeyboardKey.keyJ);
      await press(tester, LogicalKeyboardKey.keyL);
      await press(tester, LogicalKeyboardKey.keyB);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
      await tester.pumpAndSettle();
      expect(await tags.getTagIdsForItem(id), containsAll(ids));
      expect(await favorite(id), isTrue);
    }
    await press(tester, LogicalKeyboardKey.keyO);
    expect(launch?.arguments['url'], 'https://example.com/2');
    await press(tester, LogicalKeyboardKey.keyF);
    expect(await favorite(2), isFalse);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
      'title and find hits have semantics, editing, modifiers and dialogs keep keys',
      (tester) async {
    await open(tester, id: 1);
    expect(
        tester
            .getSemantics(find.bySemanticsLabel('Story 1'))
            .flagsCollection
            .isHeader,
        isTrue);
    for (final key in [
      LogicalKeyboardKey.metaLeft,
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.shiftLeft
    ]) {
      await tester.sendKeyDownEvent(key);
      await press(tester, LogicalKeyboardKey.keyJ);
      await tester.sendKeyUpEvent(key);
    }
    showCupertinoDialog<void>(
        context: tester.element(detail),
        builder: (_) => const CupertinoAlertDialog(title: Text('Dialog')));
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.keyJ);
    await press(tester, LogicalKeyboardKey.keyF);
    Navigator.pop(tester.element(find.text('Dialog')));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await press(tester, LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.enterText(find.byType(CupertinoSearchTextField), 'Reading');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Result 1 of 40'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.keyF);
    await press(tester, LogicalKeyboardKey.keyJ);
    expect(article(tester), 1);
    expect(await favorite(1), isFalse);
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.byType(ArticleFindBar), findsNothing);
  });
}
