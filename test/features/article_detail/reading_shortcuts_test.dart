import 'package:drift/drift.dart' show Value;
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/router/app_router.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/features/article_detail/article_outline.dart';
import 'package:reeder/features/article_detail/widgets/article_find.dart';
import 'package:reeder/features/article_detail/widgets/article_outline_sheet.dart';
import 'package:reeder/features/article_detail/widgets/reading_progress.dart';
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

  Future<int> insert(String content) =>
      db.into(db.feedItems).insert(FeedItemsCompanion.insert(
            feedId: 1,
            title: 'Story',
            content: Value(content),
            url: 'https://example.com/story',
            publishedAt: now,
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

  testWidgets('arrow and page keys scroll the article, then turn pages',
      (tester) async {
    await open(tester, await insert(story));
    final scroll = tester.widget<ReadingProgress>(progress).controller;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    final height = scroll.position.viewportDimension;
    expect(scroll.offset, greaterThan(0));
    // Continuous scrolling is announced by the screen reader, not by the page.
    expect(tester.takeAnnouncements(), isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(scroll.offset, 0);

    await tap(tester, 'Tools');
    await tap(tester, 'Swipe to turn pages');
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(scroll.offset, inInclusiveRange(height * .75, height));
    expect(tester.takeAnnouncements().map((a) => a.message), ['Page 2']);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(scroll.offset, 0);
    expect(tester.takeAnnouncements().map((a) => a.message), ['Page 1']);
  });

  testWidgets('Ctrl+F opens find, the field keeps its keys, Escape closes it',
      (tester) async {
    await open(tester, await insert(story));
    final scroll = tester.widget<ReadingProgress>(progress).controller;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byType(ArticleFindBar), findsOneWidget);

    await tester.enterText(find.byType(CupertinoSearchTextField), 'Paragraph 1');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('1/11'), findsOneWidget);
    // The first hit scrolled into view, so the article already moved.
    expect(scroll.offset, greaterThan(0));
    final anchored = scroll.offset;
    // Page/arrow keys still belong to the text field while it is being edited.
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(scroll.offset, anchored);

    await tester.tap(find.descendant(
        of: find.byType(ArticleFindBar),
        matching: find.byIcon(CupertinoIcons.chevron_down)));
    await tester.pumpAndSettle();
    expect(tester.takeAnnouncements().map((a) => a.message),
        ['Result 2 of 11']);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(ArticleFindBar), findsNothing);
    // Focus returns to the article, so the keys scroll again.
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(anchored));
  });

  testWidgets('Escape leaves fullscreen reading', (tester) async {
    await open(tester, await insert(story));
    final t = AppLocalizations.of(tester.element(progress))!;
    await tester.tap(find.bySemanticsLabel(t.fullscreenReading));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(t.exitFullscreen), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(t.fullscreenReading), findsOneWidget);
  });

  testWidgets('paging controls announce themselves as buttons and as pages',
      (tester) async {
    await open(tester, await insert(story));
    await tap(tester, 'Tools');
    await tap(tester, 'Swipe to turn pages');
    expect(
        tester.getSemantics(find.bySemanticsLabel('Previous page')),
        isSemantics(
            isButton: true,
            hasEnabledState: true,
            isEnabled: false,
            label: 'Previous page'));
    expect(
        tester.getSemantics(find.bySemanticsLabel('Next page')),
        isSemantics(
            isButton: true,
            hasEnabledState: true,
            isEnabled: true,
            label: 'Next page',
            hint: 'PageDown'));
    await tap(tester, 'Next page');
    expect(
        tester.getSemantics(find.bySemanticsLabel('Previous page')),
        isSemantics(isEnabled: true));
    expect(tester.takeAnnouncements().map((a) => a.message), ['Page 2']);
  });

  testWidgets('the outline marks the chapter being read', (tester) async {
    final outline =
        ArticleOutline.parse('<h2>Alpha</h2><p>one</p><h2>Beta</h2><p>two</p>');
    await tester.pumpWidget(CupertinoApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ReederTheme(
        data: lightTheme,
        child: Builder(
          builder: (context) => CupertinoButton(
            onPressed: () => showArticleOutline(context, outline, (_) {},
                currentAnchor: outline.entries.last.anchor),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(
        tester.getSemantics(find.bySemanticsLabel('Beta')),
        isSemantics(
            isButton: true, hasSelectedState: true, isSelected: true));
    expect(
        tester.getSemantics(find.bySemanticsLabel('Alpha')),
        isSemantics(
            isButton: true, hasSelectedState: true, isSelected: false));
  });
}
