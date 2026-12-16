import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart' show Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/app.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/models/feed_item.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import 'package:reeder/features/article_detail/article_detail_controller.dart';
import 'package:reeder/features/article_list/article_list_controller.dart';
import 'package:reeder/features/source_list/source_list_controller.dart';
import 'package:reeder/features/source_list/source_list_page.dart';
import 'package:reeder/features/source_list/widgets/source_item.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/widgets/reeder_more_button.dart';
import 'package:reeder/shared/providers/settings_provider.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late DateTime now;
  final recent = articleListControllerProvider('recent');
  const day = Duration(hours: 24);
  const second = Duration(seconds: 1);

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    now = DateTime.utc(2026, 12, 31, 23, 59, 59);
    for (final account in [null, 1, 2]) {
      await db.into(db.feeds).insert(FeedsCompanion.insert(
            title: 'Feed $account',
            feedUrl: 'https://example.org/feed',
            accountId: Value(account),
            createdAt: now,
            updatedAt: now,
          ));
    }
    container = ProviderContainer(overrides: [
      timelineClockProvider.overrideWithValue(() => now),
    ]);
  });

  tearDown(() async {
    container.dispose();
    await AppDatabase.shutdown();
  });

  Future<int> add(String title, DateTime date,
          {bool read = false,
          int? account,
          int? minutes,
          ContentType type = ContentType.article}) =>
      db.into(db.feedItems).insert(FeedItemsCompanion.insert(
            feedId: (account ?? 0) + 1,
            accountId: Value(account),
            title: title,
            url: 'https://example.org/$title',
            publishedAt: date,
            fetchedAt: now,
            createdAt: now,
            isRead: Value(read),
            readingTimeMinutes: Value(minutes),
            contentType: Value(type),
          ));

  Future<void> openHome(WidgetTester tester) async {
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const ReederApp(),
    ));
    await tester.pumpAndSettle();
  }

  List<String> titles() => container
      .read(recent)
      .requireValue
      .items
      .map((row) => row.title)
      .toList();

  testWidgets(
      'smart lists select exact lengths, saved progress and new favorites',
      (tester) async {
    final long = await add('Weekend', now, minutes: 15, read: true);
    final short = await add('Short', now, minutes: 5);
    await add('Other long', now, minutes: 16);
    await add('Private', now, minutes: 5, account: 2);
    await db.customStatement(
        "INSERT INTO tags(id,name,is_built_in,created_at) VALUES (4,'Later',1,1)");
    await db.customStatement(
        'INSERT INTO tagged_items(tag_id,item_id,tagged_at) VALUES(4,?,1)',
        [long]);
    await db.into(db.readingPositions).insert(ReadingPosition(
        articleId: long,
        fraction: .4,
        anchorOffset: 0,
        readerView: false,
        updatedMs: 1));
    for (final seconds in [899, 900, 2400, 2401]) {
      final id =
          await add('Audio $seconds', now, type: ContentType.audio, read: true);
      await db.customStatement(
          "UPDATE feed_items SET audio_url='audio',audio_duration=? WHERE id=?",
          [seconds, id]);
      if (seconds == 900) {
        await db.into(db.listeningPositions).insert(EpisodeProgress(
            articleId: id,
            positionMs: 10000,
            durationMs: 900000,
            completed: false,
            updatedMs: 1));
      }
    }
    final repo = container.read(articleRepositoryProvider);
    Future<List<String>> names(SmartList list) async =>
        (await repo.getTimelinePage(
                offset: 0,
                limit: 50,
                oldestFirst: false,
                unreadOnly: true,
                smartList: list))
            .map((e) => e.title)
            .toList();
    expect(await names(SmartList.commute), ['Audio 2400', 'Audio 900']);
    expect(await names(SmartList.short), ['Short']);
    expect(await names(SmartList.deep), ['Other long', 'Weekend']);
    expect(await names(SmartList.weekend), ['Weekend']);
    expect(await names(SmartList.resume), ['Audio 900', 'Weekend']);
    await db.delete(db.readingPositions).go();
    await db.customStatement('UPDATE listening_positions SET completed=1');
    expect(await names(SmartList.resume), isEmpty);
    await db.customStatement(
        'UPDATE feed_items SET is_starred=1 WHERE id IN (?,?)', [long, short]);
    expect(await names(SmartList.favorites), ['Short', 'Weekend']);
    await db.customStatement(
        'UPDATE favorite_dates SET saved_at=1 WHERE article_id=?', [short]);
    expect(await names(SmartList.favorites), ['Weekend']);
    await db.customStatement('UPDATE feed_items SET is_starred=0');
    expect(await names(SmartList.favorites), isEmpty);
    await openHome(tester);
    final text =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.bySemanticsLabel(text.smartLists));
    await tap(find.text(text.manageSmartLists));
    await tap(find.text(text.deepReads));
    await tap(find.text(text.ok));
    expect(find.text(text.deepReads), findsNothing);
    await tap(find.text(text.commuteList));
    final rows = container
        .read(articleListControllerProvider(SmartList.commute.timeline))
        .requireValue
        .items;
    expect(rows.map((e) => e.title), ['Audio 2400', 'Audio 900']);
    expect(
        await repo.getNextArticleId(rows.first.id,
            timelineId: SmartList.commute.timeline,
            accountId: null,
            unreadOnly: true),
        rows.last.id);
  });

  testWidgets('home badge, next and re-entry respect exact rolling boundaries',
      (tester) async {
    final edge = await add('Edge', now.subtract(day));
    await add('Past', now.subtract(day + second));
    await add('Read', now.subtract(const Duration(hours: 8)), read: true);
    final latest = await add('Latest', now, type: ContentType.audio);
    await add('Future', now.add(second), type: ContentType.video);
    await add('Inactive', now, account: 1);
    await openHome(tester);
    final text =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    final shortcut = find.widgetWithText(SourceItem, text.last24Hours);
    expect(tester.widget<SourceItem>(shortcut).count, 2);
    await tester.tap(shortcut);
    await tester.pumpAndSettle();
    expect(find.text(text.last24Hours), findsOneWidget);
    expect(titles(), ['Latest', 'Edge']);
    Future<int?> next(int id) => container
        .read(articleDetailControllerProvider((id, 'recent')).notifier)
        .loadNextArticle();
    expect(await next(latest), edge);
    expect(await next(edge), isNull);
    await container.read(settingsProvider.notifier).toggleHideReadArticles();
    await container.read(settingsProvider.notifier).setSortOrder('oldest');
    await tester.pumpAndSettle();
    expect(titles(), ['Edge', 'Read', 'Latest']);
    expect(await next(latest), isNull);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    now = now.add(second);
    await tester.tap(shortcut);
    await tester.pumpAndSettle();
    expect(titles(), ['Read', 'Latest', 'Future']);
  });

  testWidgets('length filters constrain both layouts, next and bulk read',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final first = await add('Short', now, minutes: 5);
    await add('Unknown', now);
    await add('Medium', now, minutes: 6);
    await add('Almost long', now, minutes: 14);
    await add('Audio', now, minutes: 5, type: ContentType.audio);
    await add('Long', now, minutes: 15);
    final last = await add('Quick', now, minutes: 1);
    await openHome(tester);
    final text =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    await tester.tap(find.widgetWithText(SourceItem, text.last24Hours));
    await tester.pumpAndSettle();
    Future<void> filter(String name) async {
      await tester.tap(find.byType(ReederMoreButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
    }

    await filter(text.shortReads);
    expect(titles(), ['Quick', 'Short']);
    expect(find.textContaining(text.readingMinutes(5)), findsOneWidget);
    expect(
        await container
            .read(articleDetailControllerProvider((last, 'recent')).notifier)
            .loadNextArticle(),
        first);
    await container.read(settingsProvider.notifier).toggleCompactMode();
    await tester.pumpAndSettle();
    expect(find.textContaining(text.readingMinutes(5)), findsOneWidget);
    await filter(text.longReads);
    expect(titles(), ['Long']);
    await container.read(recent.notifier).markAllAsRead();
    await tester.pumpAndSettle();
    expect(titles(), isEmpty);
    await tester.tap(find.text(text.longReads));
    await tester.pumpAndSettle();
    expect(titles(),
        ['Quick', 'Audio', 'Almost long', 'Medium', 'Unknown', 'Short']);
  });

  testWidgets('length is applied before pagination on an unrestricted timeline',
      (tester) async {
    for (var i = 0; i < 62; i++) {
      await add('Item $i', now, minutes: i.isEven ? 5 : 6);
    }
    await add('Other', now, account: 1, minutes: 5);
    await openHome(tester);
    final all = articleListControllerProvider('all');
    container.read(readingLengthProvider('all').notifier).state =
        ReadingLength.short;
    container.listen(all, (_, __) {});
    await tester.pumpAndSettle();
    final controller = container.read(all.notifier);
    await controller.loadMore();
    expect(container.read(all).requireValue.items.map((item) => item.title),
        [for (var i = 60; i >= 0; i -= 2) 'Item $i']);
    await controller.markAllAsRead();
    expect((await db.select(db.feedItems).get()).where((row) => !row.isRead),
        hasLength(32));
  });

  testWidgets('above and below respect sort, length, window and pagination',
      (tester) async {
    final ids = [
      for (var i = 0; i < 64; i++) await add('Story $i', now, minutes: 5)
    ];
    await add('Long', now, minutes: 15);
    await add('Outside', now.subtract(day + second), minutes: 5);
    await add('Elsewhere', now, account: 1, minutes: 5);
    await openHome(tester);
    container.read(readingLengthProvider('recent').notifier).state =
        ReadingLength.short;
    container.listen(recent, (_, __) {});
    await tester.pumpAndSettle();
    final newest = container.read(recent.notifier);
    expect(await newest.unreadRange(ids[60], above: true),
        ids.skip(61).toList().reversed);
    expect(await newest.unreadRange(ids[60], above: false),
        ids.take(60).toList().reversed);
    await container.read(settingsProvider.notifier).setSortOrder('oldest');
    await tester.pumpAndSettle();
    final oldest = container.read(recent.notifier);
    final below = await oldest.unreadRange(ids[2], above: false);
    expect(below, ids.skip(3));
    expect(await oldest.unreadRange(ids[2], above: true), ids.take(2));
    await oldest.markRangeAsRead(below, oldest.window);
    expect(titles(), ['Story 0', 'Story 1', 'Story 2']);
    expect((await db.select(db.feedItems).get()).where((row) => !row.isRead),
        hasLength(6));
    expect(await db.select(db.readingHistory).get(), isEmpty);
  });

  testWidgets('range dialog names the current item and cancel changes nothing',
      (tester) async {
    await add('Older', now);
    await add('Middle', now);
    await add('Newest', now);
    await openHome(tester);
    final text =
        AppLocalizations.of(tester.element(find.byType(SourceListPage)))!;
    await tester.tap(find.widgetWithText(SourceItem, text.last24Hours));
    await tester.pumpAndSettle();
    Future<void> choose(String action) async {
      await tester.tap(find.byType(ReederMoreButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text(text.readBelow));
      await tester.pumpAndSettle();
      expect(find.text(text.confirmReadRange('Newest', 2)), findsOneWidget);
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }

    await choose(text.cancel);
    expect(titles(), ['Newest', 'Middle', 'Older']);
    expect((await db.select(db.feedItems).get()).every((item) => !item.isRead),
        isTrue);
    await choose(text.markRead);
    expect(titles(), ['Newest']);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('paging holds its snapshot over midnight and reload advances it',
      (tester) async {
    await add('Boundary', now.subtract(day));
    for (var i = 0; i < 60; i++) {
      await add('Item $i', now);
    }
    await add('Tomorrow', now.add(second));
    await openHome(tester);
    container.listen(recent, (_, __) {});
    await tester.pumpAndSettle();
    final controller = container.read(recent.notifier);
    expect(titles(), hasLength(30));
    now = now.add(second);
    await controller.loadMore();
    await controller.loadMore();
    expect(titles(), [for (var i = 59; i >= 0; i--) 'Item $i', 'Boundary']);
    await controller.reload();
    await controller.loadMore();
    await controller.loadMore();
    expect(titles(), ['Tomorrow', for (var i = 59; i >= 0; i--) 'Item $i']);
  });

  testWidgets(
      'batch read only consumes the active account in the visible window',
      (tester) async {
    await db.into(db.syncAccounts).insert(SyncAccountsCompanion.insert(
          serviceType: 0,
          isActive: const Value(true),
          createdAt: now,
        ));
    for (var i = 0; i < 205; i++) {
      await add('Inside $i', now, account: 1);
    }
    await add('Outside', now.subtract(day + second), account: 1);
    await add('Future', now.add(second), account: 1);
    await add('Other', now, account: 2);
    await add('Local', now);
    container.listen(settingsProvider, (_, __) {});
    container.listen(sourceListControllerProvider, (_, __) {});
    container.listen(recent, (_, __) {});
    await tester.pumpAndSettle();
    expect(titles(), hasLength(30));
    expect(await container.read(recentUnreadCountProvider.future), 205);
    await container.read(recent.notifier).markAllAsRead();
    expect(titles(), isEmpty);
    final rows = await db.select(db.feedItems).get();
    expect(rows.where((row) => !row.isRead).map((row) => row.title),
        unorderedEquals(['Outside', 'Future', 'Other', 'Local']));
    expect(await container.read(recentUnreadCountProvider.future), 0);
    await tester.pumpAndSettle();
  });

  for (final (timeline, type) in [
    ('articles', ContentType.article),
    ('podcasts', ContentType.audio),
    ('videos', ContentType.video),
  ]) {
    testWidgets('$timeline mark all queues only matching unread remote IDs',
        (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity'),
        (_) async => ['none'],
      );
      final account =
          await db.into(db.syncAccounts).insert(SyncAccountsCompanion.insert(
                serviceType: SyncServiceType.reader.index,
                isActive: const Value(true),
                createdAt: now,
              ));
      final ids = [
        for (var i = 0; i < 501; i++)
          await add('Item $i', now, account: account, type: type),
      ];
      final read =
          await add('Read', now, account: account, type: type, read: true);
      final other = await add('Other type', now,
          account: account,
          type: type == ContentType.audio
              ? ContentType.article
              : ContentType.audio);
      await add('Other account', now, account: 2, type: type);
      for (final id in [...ids, read, other]) {
        await db.into(db.remoteIdMappings).insert(
            RemoteIdMappingsCompanion.insert(
                accountId: account,
                localType: 'article',
                localId: id,
                remoteId: 'remote-$id'));
      }
      final list = articleListControllerProvider(timeline);
      container.listen(sourceListControllerProvider, (_, __) {});
      container.listen(list, (_, __) {});
      await tester.pumpAndSettle();
      expect(await container.read(list.notifier).markAllAsRead(), isTrue);
      final queued = await db.select(db.syncQueueItems).get();
      expect(queued, hasLength(2));
      expect(
          queued.every((q) => q.accountId == account && q.action == 'markRead'),
          isTrue);
      expect(queued.expand((q) => jsonDecode(q.itemIds) as List),
          unorderedEquals(ids.map((id) => 'remote-$id')));
      final rows = await db.select(db.feedItems).get();
      expect(rows.where((row) => !row.isRead).map((row) => row.title),
          unorderedEquals(['Other type', 'Other account']));
      await tester.pumpAndSettle();
    });
  }

  testWidgets('bulk read excludes both aged-out items and newly eligible items',
      (tester) async {
    final expired = await add('Aged out', now.subtract(day));
    final visible = await add('Still in range', now);
    final future = await add('Not shown yet', now.add(second));
    await openHome(tester);
    container.listen(recent, (_, __) {});
    await tester.pumpAndSettle();
    expect(titles(), ['Still in range', 'Aged out']);
    now = now.add(second);
    await container.read(recent.notifier).markAllAsRead();
    final rows = await db.select(db.feedItems).get();
    expect({for (final item in rows) item.id: item.isRead},
        {expired: false, visible: true, future: false});
    expect(titles(), ['Not shown yet']);
    await tester.pumpAndSettle();
  });

  testWidgets('only the shortcut badge advances with time, respecting expiry',
      (tester) async {
    await add('Old', now.subtract(const Duration(hours: 4)));
    await add('Later', now.add(second));
    final repo = container.read(articleRepositoryProvider);
    final since = now.subtract(const Duration(hours: 2));
    expect(await repo.recentUnreadCount(now, since: since), 0);
    expect(
        await repo.getTimelinePage(
            offset: 0,
            limit: 30,
            oldestFirst: false,
            unreadOnly: false,
            since: since,
            recentAsOf: now),
        isEmpty);
    await openHome(tester);
    final sources = container.read(sourceListControllerProvider).requireValue;
    expect(await container.read(recentUnreadCountProvider.future), 1);
    now = now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(await container.read(recentUnreadCountProvider.future), 2);
    expect(container.read(sourceListControllerProvider).requireValue,
        same(sources));
  });
}
