import 'package:drift/drift.dart' show Value;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/datasources/local/sync_local_ds.dart';
import 'package:reeder/data/services/background_refresh_service.dart';
import 'package:reeder/features/article_detail/reading_store.dart';
import 'package:reeder/features/article_list/article_list_controller.dart';
import 'package:reeder/features/article_list/article_list_page.dart';
import 'package:reeder/features/podcast_player/listening_progress.dart';
import 'package:reeder/features/source_list/source_list_controller.dart';
import 'package:reeder/features/filter/filter_controller.dart';
import 'package:reeder/features/source_list/home_layout.dart';
import 'package:reeder/features/source_list/source_list_page.dart';
import 'package:reeder/features/source_list/widgets/source_item.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/providers/account_provider.dart';
import 'package:reeder/shared/providers/settings_provider.dart';
import 'package:reeder/shared/widgets/reeder_more_button.dart';
import 'package:reeder/shared/widgets/reeder_popup_menu.dart';
import 'package:reeder/shared/widgets/reeder_section_header.dart';

void main() {
  late AppDatabase db;
  late AppLocalizations text;
  late ProviderContainer container;
  final now = DateTime(2026);

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    await db.into(db.folders).insert(FoldersCompanion.insert(
          name: 'Tech',
          createdAt: now,
          updatedAt: now,
        ));
    await db.into(db.feeds).insert(FeedsCompanion.insert(
          title: 'Daily',
          feedUrl: 'https://example.org/rss',
          folderId: const Value(1),
          createdAt: now,
          updatedAt: now,
        ));
    await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
          feedId: 1,
          title: 'News',
          url: 'https://example.org/1',
          publishedAt: now,
          fetchedAt: now,
          createdAt: now,
        ));
    await db.into(db.filters).insert(FiltersCompanion.insert(
          name: 'Science',
          createdAt: now,
          updatedAt: now,
        ));
  });
  tearDown(AppDatabase.shutdown);

  Future<void> open(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 1200);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester
        .pumpWidget(ProviderScope(key: UniqueKey(), child: const ReederApp()));
    await tester.pumpAndSettle();
    final home = tester.element(find.byType(SourceListPage));
    container = ProviderScope.containerOf(home, listen: false);
    text = AppLocalizations.of(home)!;
  }

  Future<void> tap(WidgetTester tester, String title) async {
    await tester.tap(find.text(title).first);
    await tester.pumpAndSettle();
  }

  Future<void> pin(WidgetTester tester, String title,
      {bool remove = false}) async {
    await tester.longPress(find.text(title).first);
    await tester.pumpAndSettle();
    await tap(tester, remove ? text.unpin : text.pinToHome);
  }

  testWidgets(
      'tapping a feed loads its first page before the route builds and reuses it',
      (tester) async {
    await open(tester);
    final provider = articleListControllerProvider('feed_1');
    expect(container.exists(provider), isFalse);
    await tester.tap(find.text('Daily'));
    expect(container.exists(provider), isTrue);
    final controller = container.read(provider.notifier);
    await tester.pumpAndSettle();
    expect(find.text('News'), findsOneWidget);
    expect(container.read(provider.notifier), same(controller));
    final window = controller.window;
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, 'Daily');
    expect(container.read(provider.notifier).window, same(window));
    expect(find.text('News'), findsOneWidget);
  });

  testWidgets(
      'feed slide starts gently, finishes on time and tracks a cancelled swipe',
      (tester) async {
    await open(tester);
    await tester.tap(find.text('Daily'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final page = find.byType(ArticleListPage);
    expect(tester.getTopLeft(page).dx, inExclusiveRange(290, 360));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getTopLeft(page).dx, closeTo(0, .1));
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(const Offset(4, 250));
    for (var i = 0; i < 5; i++) {
      await gesture.moveBy(const Offset(10, 0));
      await tester.pump(const Duration(milliseconds: 40));
    }
    final start = tester.getTopLeft(page).dx;
    expect(start, greaterThan(0));
    await gesture.moveBy(const Offset(35, 0));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getTopLeft(page).dx - start, closeTo(35, 1));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(page).dx, closeTo(0, .1));
    expect(find.text('News'), findsOneWidget);
  });

  testWidgets('collapsing at the bottom keeps the tapped header in place',
      (tester) async {
    await open(tester);
    tester.view.physicalSize = const Size(360, 568);
    await tester.pumpAndSettle();
    final position =
        tester.state<ScrollableState>(find.byType(Scrollable)).position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    final header = text.feeds.toUpperCase();
    final top = tester.getTopLeft(find.text(header));
    final bottom = position.pixels;
    expect(bottom, greaterThan(0));
    for (final expanded in [false, true, false]) {
      await tap(tester, header);
      expect(find.text('Tech'), expanded ? findsOneWidget : findsNothing);
      expect(tester.getTopLeft(find.text(header)), top);
      expect(position.pixels, bottom);
    }
    // Bouncing past the end must not extend the temporary space.
    position.jumpTo(bottom + 42);
    await tester.pumpAndSettle();
    expect(position.maxScrollExtent, bottom);
    position.jumpTo(0);
    await tester.pumpAndSettle();
    expect(position.maxScrollExtent, lessThan(bottom));
  });

  Future<void> addResumeRows() async {
    await db.into(db.readingPositions).insert(const ReadingPosition(
        articleId: 1,
        fraction: .45,
        anchorOffset: 0,
        readerView: false,
        updatedMs: 1));
    final audio = await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
          feedId: 1,
          title: 'Episode',
          url: 'https://example.org/2',
          audioUrl: const Value('https://example.org/audio'),
          publishedAt: now,
          fetchedAt: now,
          createdAt: now,
        ));
    await db.into(db.listeningPositions).insert(EpisodeProgress(
        articleId: audio,
        positionMs: 15000,
        durationMs: 300000,
        completed: false,
        updatedMs: 1));
  }

  testWidgets(
      'resume shortcuts dismiss independently and only for the current account',
      (tester) async {
    await addResumeRows();
    await open(tester);
    await tester.tap(find.bySemanticsLabel(text.dismissListening));
    await tester.pumpAndSettle();
    expect(find.text('Episode'), findsNothing);
    expect(find.text('News'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(text.dismissReading));
    await tester.pumpAndSettle();
    await open(tester);
    expect(find.text('Episode'), findsNothing);
    expect(find.text('News'), findsNothing);
    final other = await container.read(homeLayoutProvider(2).future);
    expect(other.showResume(ResumeShortcut.reading, 1, 1), isTrue);
    expect(other.showResume(ResumeShortcut.listening, 2, 1), isTrue);
  });

  for (final folder in [false, true]) {
    testWidgets(
        'marking a ${folder ? 'folder' : 'feed'} read keeps resume rows in place during refresh',
        (tester) async {
      await addResumeRows();
      await open(tester);
      final header = find.text('Tech');
      final top = tester.getTopLeft(header);
      final controller = container.read(sourceListControllerProvider.notifier);
      if (folder) {
        await controller.markSourceRead(folderId: 1);
      } else {
        await controller.markSourceRead(feedId: 1);
      }
      // Check the first frame, before the progress queries finish again.
      await tester.pump();
      expect(tester.getTopLeft(header), top);
      expect(find.text('News'), findsOneWidget);
      expect(find.text('Episode'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(header), top);
      final state = container.read(sourceListControllerProvider).requireValue;
      expect(state.folders.single.unreadCount, 0);
      expect(state.feeds.single.unreadCount, 0);
    });
  }

  testWidgets('folder toggles keep resume rows and unread queries stable',
      (tester) async {
    await addResumeRows();
    await open(tester);
    final before = container.read(sourceListControllerProvider).requireValue;
    final top = tester.getTopLeft(find.text('Tech'));
    final reading = container.read(continueReadingProvider(null).future);
    final listening = container.read(continueListeningProvider(null).future);
    final recent = container.read(recentUnreadCountProvider.future);
    expect(find.text('Episode'), findsOneWidget);
    expect(find.text('News'), findsOneWidget);
    for (final expanded in [false, true, false]) {
      await tester.tap(find.bySemanticsLabel(
          expanded ? text.expandFolder : text.collapseFolder));
      await tester.pumpAndSettle();
      final after = container.read(sourceListControllerProvider).requireValue;
      expect(after.feeds, same(before.feeds));
      expect(after.folders.single.isExpanded, expanded);
      expect(after.folders.single.unreadCount, 2);
      expect(
          container.read(continueReadingProvider(null).future), same(reading));
      expect(container.read(continueListeningProvider(null).future),
          same(listening));
      expect(container.read(recentUnreadCountProvider.future), same(recent));
      expect(tester.getTopLeft(find.text('Tech')), top);
      expect(find.text('Daily'), expanded ? findsOneWidget : findsNothing);
    }
    final controller = container.read(sourceListControllerProvider.notifier);
    await Future.wait([
      controller.toggleFolderExpanded(1),
      controller.toggleFolderExpanded(1)
    ]);
    await tester.pumpAndSettle();
    expect(find.text('Daily'), findsNothing);
    await open(tester);
    expect(find.text('Daily'), findsNothing);
  });

  testWidgets(
      'pins keep insertion order and open timelines independently of folders',
      (tester) async {
    await open(tester);
    for (final title in ['Science', 'Daily', 'Tech']) {
      await pin(tester, title);
      expect(find.text(title), findsNWidgets(2));
    }
    await tester.tap(find.bySemanticsLabel(text.collapseFolder));
    await tester.pumpAndSettle();
    await tap(tester, text.feeds.toUpperCase());
    await tap(tester, text.filters.toUpperCase());
    await open(tester);
    double top(String title) => tester.getTopLeft(find.text(title)).dy;
    expect(top('Science'), lessThan(top('Daily')));
    expect(top('Daily'), lessThan(top('Tech')));
    for (final (title, id) in [
      ('Science', 'filter_1'),
      ('Daily', 'feed_1'),
      ('Tech', 'folder_1')
    ]) {
      await tap(tester, title);
      expect(
          tester
              .widget<ArticleListPage>(find.byType(ArticleListPage))
              .timelineId,
          id);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    await tap(tester, text.pinned.toUpperCase());
    expect(find.text('Science'), findsNothing);
    await tap(tester, text.pinned.toUpperCase());
    await pin(tester, 'Daily', remove: true);
    expect(find.text('Daily'), findsNothing);
    await tap(tester, text.feeds.toUpperCase());
    expect(find.text('Daily'), findsNothing);
    await tester.tap(find.bySemanticsLabel(text.expandFolder));
    await tester.pumpAndSettle();
    expect(find.text('Daily'), findsOneWidget);
    final filters = container.read(filtersProvider.notifier);
    await filters.updateFilter(1, name: 'Physics');
    await tester.pumpAndSettle();
    expect(find.text('Physics'), findsOneWidget);
    await filters.deleteFilter(1);
    await tester.pumpAndSettle();
    expect(find.text('Physics'), findsNothing);
    await pin(tester, 'Tech', remove: true);
    expect(find.text(text.pinned.toUpperCase()), findsNothing);
    expect((await db.select(db.homeEntries).get()).map((e) => e.name),
        ['filters']);
  });

  testWidgets(
      'counts can be hidden without changing unread emphasis or losing pins on reset',
      (tester) async {
    await open(tester);
    await pin(tester, 'Daily');
    expect(find.text('1'), findsNWidgets(5));
    final menu = find.descendant(
      of: find.widgetWithText(ReederSectionHeader, text.feeds.toUpperCase()),
      matching: find.byType(ReederMoreButton),
    );
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tap(tester, text.hideHomeCounts);
    for (final title in [text.reading, text.contentTypes, text.tags]) {
      await tap(tester, title.toUpperCase());
    }
    await open(tester);
    expect(find.text(text.unread), findsNothing);
    expect(find.text(text.articles), findsNothing);
    expect(find.text(text.bookmark), findsNothing);
    expect(find.text('1'), findsNothing);
    expect(find.bySemanticsLabel('Daily, 1'), findsNothing);
    expect(tester.widget<Text>(find.text('Daily').first).style!.fontWeight,
        FontWeight.w600);
    await container.read(settingsProvider.notifier).resetToDefaults();
    BackgroundRefreshService.dispose();
    await tester.pumpAndSettle();
    expect(find.text(text.articles), findsOneWidget);
    expect(find.text('Daily'), findsNWidgets(2));
    expect(find.text('1'), findsNWidgets(5));
  });

  testWidgets('switching accounts isolates pins and newly created filters',
      (tester) async {
    final sync = SyncLocalDataSource();
    final account = await sync.upsertAccount(
        SyncAccountsCompanion.insert(serviceType: 0, createdAt: now));
    await open(tester);
    await pin(tester, 'Daily');
    final local = container.read(homeLayoutProvider(null)).requireValue;
    await container.read(accountSwitchProvider.notifier).switchAccount(account);
    await tester.pumpAndSettle();
    expect(find.text(text.pinned.toUpperCase()), findsNothing);
    final filter = await container
        .read(filtersProvider.notifier)
        .createFilter(name: 'Remote');
    expect(filter.accountId, account);
    await tester.pumpAndSettle();
    await pin(tester, 'Remote');
    await local.setPinned('feed_1', true);
    expect(await db.select(db.homeEntries).get(), hasLength(2));
    await container.read(accountSwitchProvider.notifier).clearActiveAccount();
    await tester.pumpAndSettle();
    expect(
        container.read(homeLayoutProvider(null)).requireValue.pins, {'feed_1'});
    await sync.clearAccountData(account);
    expect((await db.select(db.homeEntries).getSingle()).scope, 0);
  });

  testWidgets('removing a pinned feed keeps empty-library setup visible',
      (tester) async {
    await open(tester);
    await pin(tester, 'Daily');
    await tap(tester, text.feeds.toUpperCase());
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Daily'), 180,
        scrollable: find.byType(Scrollable));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Daily'));
    await tester.pumpAndSettle();
    await tap(tester, text.unsubscribe);
    await tester.tap(find.text(text.unsubscribe).last);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text(text.pinned.toUpperCase()), findsNothing);
    expect(find.text(text.addFeed).hitTestable(), findsOneWidget);
    expect((await db.select(db.homeEntries).getSingle()).name, 'feeds');
  });

  testWidgets('home feed and folder menus confirm and scope mark all read',
      (tester) async {
    for (final title in ['Weekly', 'Outside']) {
      final feed = await db.into(db.feeds).insert(FeedsCompanion.insert(
            title: title,
            feedUrl: 'https://example.org/$title',
            folderId: Value(title == 'Weekly' ? 1 : null),
            createdAt: now,
            updatedAt: now,
          ));
      await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
            feedId: feed,
            title: title,
            url: 'https://example.org/$title/story',
            publishedAt: now,
            fetchedAt: now,
            createdAt: now,
          ));
    }
    await open(tester);
    Future<void> choose(String name, {bool cancel = false}) async {
      final y = tester.getCenter(find.text(name).first).dy;
      final button = find.byType(ReederMoreButton).evaluate().singleWhere(
          (e) => (tester.getCenter(find.byWidget(e.widget)).dy - y).abs() < 10);
      await tester.tap(find.byWidget(button.widget));
      await tester.pumpAndSettle();
      await tap(tester, text.markAllAsRead);
      expect(find.text(text.markAsReadInTimeline(name)), findsOneWidget);
      await tester
          .tap(find.text(cancel ? text.cancel : text.markAllAsRead).last);
      await tester.pumpAndSettle();
    }

    Future<List<String>> unread() async => (await db.select(db.feedItems).get())
        .where((row) => !row.isRead)
        .map((row) => row.title)
        .toList();
    await choose('Tech', cancel: true);
    expect(await unread(), hasLength(3));
    await choose('Daily');
    expect(await unread(), unorderedEquals(['Weekly', 'Outside']));
    expect(
        container
            .read(sourceListControllerProvider)
            .requireValue
            .folders
            .single
            .unreadCount,
        1);
    await choose('Tech');
    expect(await unread(), ['Outside']);
    expect(
        container
            .read(sourceListControllerProvider)
            .requireValue
            .folders
            .single
            .unreadCount,
        0);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('new filter menu fits above the bottom safe area',
      (tester) async {
    await open(tester);
    final button = find.descendant(
      of: find.widgetWithText(ReederSectionHeader, text.filters.toUpperCase()),
      matching: find.byType(ReederMoreButton),
    );
    // A menu fits below this anchor only if the home indicator is ignored.
    final height = tester.getBottomRight(button).dy + 56;
    tester.view.physicalSize = Size(360, height);
    tester.view.padding = const FakeViewPadding(bottom: 34);
    addTearDown(tester.view.resetPadding);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    final menu = find.byType(ReederPopupMenu);
    expect(tester.getBottomLeft(menu).dy, lessThanOrEqualTo(height - 34));
    expect(find.text(text.newFilter).hitTestable(), findsOneWidget);
    await tap(tester, text.newFilter);
    expect(find.text(text.newFilterTitle), findsOneWidget);
  });

  testWidgets('large landscape menus keep the last feed action reachable',
      (tester) async {
    await open(tester);
    await tap(tester, text.reading.toUpperCase());
    await tap(tester, text.contentTypes.toUpperCase());
    tester.view.physicalSize = const Size(568, 280);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(SourceItem, 'Daily'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Daily'));
    await tester.pumpAndSettle();
    expect(find.text(text.pinToHome), findsOneWidget);
    await tester.ensureVisible(find.text(text.unsubscribe));
    await tester.pumpAndSettle();
    expect(find.text(text.unsubscribe).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
