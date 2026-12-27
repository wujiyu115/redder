import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/datasources/local/article_search.dart';
import 'package:reeder/data/models/feed_item.dart';
import 'package:reeder/data/models/search_options.dart';
import 'package:reeder/data/repositories/article_repository.dart';
import 'package:reeder/data/services/article_mutes.dart';
import 'package:reeder/features/article_list/article_list_controller.dart';
import 'package:reeder/features/source_list/source_list_controller.dart';
import 'package:reeder/shared/providers/account_provider.dart';
import 'package:reeder/shared/providers/settings_provider.dart';

/// Records the source ids the article list pushes into timeline queries.
class _RecordingRepository extends ArticleRepository {
  final calls = <List<int>?>[];

  @override
  Future<List<FeedItem>> getTimelinePage({
    required int offset,
    required int limit,
    required bool oldestFirst,
    required bool unreadOnly,
    int? accountId,
    List<int>? feedIds,
    List<int>? excludeFeedIds,
    ContentType? contentType,
    int? tagId,
    FeedItem? after,
    DateTime? since,
    DateTime? recentAsOf,
    ReadingLength? readingLength,
    SmartList? smartList,
    List<int>? itemIds,
    int? insertedAfter,
    bool includeContent = false,
  }) {
    calls.add(excludeFeedIds);
    return super.getTimelinePage(
      offset: offset,
      limit: limit,
      oldestFirst: oldestFirst,
      unreadOnly: unreadOnly,
      accountId: accountId,
      feedIds: feedIds,
      excludeFeedIds: excludeFeedIds,
      contentType: contentType,
      tagId: tagId,
      after: after,
      since: since,
      recentAsOf: recentAsOf,
      readingLength: readingLength,
      smartList: smartList,
      itemIds: itemIds,
      insertedAfter: insertedAfter,
      includeContent: includeContent,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    await db.delete(db.feedItems).go();
    await db.delete(db.feeds).go();
    await db.delete(db.homeEntries).go();
    await db.delete(db.appSettingsTable).go();
  });

  tearDown(AppDatabase.shutdown);

  Future<int> addFeed(int id, String title,
          {int? folderId, int? accountId}) =>
      db.into(db.feeds).insert(FeedsCompanion.insert(
            id: Value(id),
            title: title,
            feedUrl: 'https://example.com/$title.xml',
            folderId: Value(folderId),
            accountId: Value(accountId),
            createdAt: DateTime(2024, 1, 1),
            updatedAt: DateTime(2024, 1, 1),
          ));

  Future<void> addItem(int feedId, String title,
      {String? summary,
      String? author,
      int? accountId,
      DateTime? publishedAt,
      int minutes = 0}) {
    return db.into(db.feedItems).insert(FeedItemsCompanion.insert(
          feedId: feedId,
          accountId: Value(accountId),
          title: title,
          summary: Value(summary),
          author: Value(author),
          url: 'https://example.com/$feedId-$minutes.html',
          publishedAt:
              publishedAt ?? DateTime(2024, 1, 1).add(Duration(minutes: minutes)),
          fetchedAt: DateTime(2024, 1, 2),
          createdAt: DateTime(2024, 1, 2),
        ));
  }

  Future<ProviderContainer> start({
    List<Override> overrides = const [],
    bool listenList = true,
  }) async {
    final container = ProviderContainer(overrides: [
      activeAccountIdProvider.overrideWith((ref) async => null),
      ...overrides,
    ]);
    addTearDown(container.dispose);
    if (listenList) {
      container.listen(articleListControllerProvider('all'), (_, __) {});
    }
    container.listen(settingsProvider, (_, __) {});
    container.listen(sourceListControllerProvider, (_, __) {});
    for (var i = 0;
        i < 100 && container.read(settingsProvider).isLoading;
        i++) {
      await Future<void>.delayed(Duration.zero);
    }
    return container;
  }

  Future<ArticleListState> settle(
      ProviderContainer container, String timelineId) async {
    for (var i = 0; i < 200; i++) {
      final state = container.read(articleListControllerProvider(timelineId));
      if (state.valueOrNull != null) return state.valueOrNull!;
      if (state.hasError) fail('load failed: ${state.error}');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('timed out waiting for article list state');
  }

  group('query pushdown', () {
    test('ArticleSearch drops muted sources before applying the page limit',
        () async {
      final mutedFeed = await addFeed(1, 'Muted');
      final keptFeed = await addFeed(2, 'Kept');
      for (var i = 0; i < 300; i++) {
        await addItem(mutedFeed, 'Match $i', minutes: i);
      }
      for (var i = 0; i < 40; i++) {
        await addItem(keptFeed, 'Match $i', minutes: 1000 + i);
      }

      final search = ArticleSearch(db);
      for (final field in [SearchField.title, SearchField.all]) {
        final page = await search.find(
            'Match', 30, null, SearchOptions(field: field),
            excludeFeedIds: [mutedFeed]);
        expect(page, hasLength(30), reason: '$field');
        expect(page.every((row) => row.feedId == keptFeed), isTrue,
            reason: '$field');

        final rest = await search.find(
            'Match', 30, null, SearchOptions(field: field),
            after: page.last, excludeFeedIds: [mutedFeed]);
        expect(rest, hasLength(10), reason: '$field');
        expect(rest.every((row) => row.feedId == keptFeed), isTrue,
            reason: '$field');
        expect(
            rest
                .map((row) => row.id)
                .toSet()
                .intersection(page.map((row) => row.id).toSet()),
            isEmpty,
            reason: 'pages must not repeat rows ($field)');
      }
    });

    test('timeline queries receive the muted source ids before paging',
        () async {
      final mutedFeed = await addFeed(1, 'Muted');
      final keptFeed = await addFeed(2, 'Kept');
      // Muted rows are newer, so they would fill the page without pushdown.
      for (var i = 0; i < 60; i++) {
        await addItem(mutedFeed, 'Muted $i', minutes: 100 + i);
      }
      for (var i = 0; i < 40; i++) {
        await addItem(keptFeed, 'Kept $i', minutes: i);
      }
      await ArticleMuteStore.muteSource(
          null, mutedFeed, const Duration(days: 1));
      final repository = _RecordingRepository();
      final container = await start(overrides: [
        articleRepositoryProvider.overrideWithValue(repository),
      ]);

      final state = await settle(container, 'all');
      expect(state.items, hasLength(30));
      expect(state.items.every((item) => item.feedId == keptFeed), isTrue);
      expect(repository.calls, isNotEmpty);
      expect(repository.calls.first, contains(mutedFeed));

      await container
          .read(articleListControllerProvider('all').notifier)
          .loadMore();
      final after = container
          .read(articleListControllerProvider('all'))
          .requireValue;
      expect(after.items, hasLength(40));
      expect(after.items.map((item) => item.id).toSet(), hasLength(40));
      expect(repository.calls.every((ids) => ids!.contains(mutedFeed)), isTrue);
    });

    test('SQL pushdown is capped while Dart filtering still covers every id',
        () async {
      final until =
          DateTime.now().add(const Duration(days: 1)).millisecondsSinceEpoch;
      const total = MuteRules.maxSqlFeedIds + 5;
      await db.batch((batch) {
        for (var feedId = 1; feedId <= total; feedId++) {
          batch.insert(
            db.homeEntries,
            HomeEntriesCompanion.insert(
                scope: 0, name: 'mute:source:$feedId:$until'),
          );
        }
      });
      final rules = await ArticleMuteStore.rules(null);
      expect(rules.feedIds, hasLength(total));
      expect(rules.sqlFeedIds, hasLength(MuteRules.maxSqlFeedIds));
      expect(rules.sqlFeedIds.every(rules.feedIds.contains), isTrue);
    });
  });

  group('saved search paging', () {
    late int mutedFeed;
    late int keptFeed;

    setUp(() async {
      mutedFeed = await addFeed(1, 'Muted');
      keptFeed = await addFeed(2, 'Kept');
    });

    Future<int> addFilter(String query, SearchOptions options) =>
        db.into(db.filters).insert(FiltersCompanion.insert(
              name: query,
              savedSearch: Value(SavedSearch(query, options).encode()),
              createdAt: DateTime(2024, 1, 1),
              updatedAt: DateTime(2024, 1, 1),
            ));

    test('muted source backlog does not shorten or stall saved-search pages',
        () async {
      for (var i = 0; i < 180; i++) {
        await addItem(mutedFeed, 'Item $i', minutes: 1000 + i);
      }
      for (var i = 0; i < 60; i++) {
        await addItem(keptFeed, 'Item $i', minutes: i);
      }
      final filterId = await addFilter(
          'Item', const SearchOptions(field: SearchField.title));
      await ArticleMuteStore.muteSource(
          null, mutedFeed, const Duration(days: 1));
      final container = await start();

      final first = await settle(container, 'filter_$filterId');
      expect(first.items, hasLength(30));
      expect(first.items.every((item) => item.feedId == keptFeed), isTrue);
      expect(first.hasMore, isTrue);

      final controller = container
          .read(articleListControllerProvider('filter_$filterId').notifier);
      await controller.loadMore();
      final second = container
          .read(articleListControllerProvider('filter_$filterId'))
          .requireValue;
      expect(second.items, hasLength(60));
      expect(second.items.every((item) => item.feedId == keptFeed), isTrue);
      expect(second.items.map((item) => item.id).toSet(), hasLength(60));
      expect(second.hasMore, isTrue,
          reason: 'an exactly full page still offers more');

      await controller.loadMore();
      final third = container
          .read(articleListControllerProvider('filter_$filterId'))
          .requireValue;
      expect(third.items, hasLength(60));
      expect(third.hasMore, isFalse);
    });

    test('keyword mutes still filter title, summary and author after paging',
        () async {
      for (var i = 0; i < 35; i++) {
        await addItem(keptFeed, 'Item $i', minutes: i);
      }
      await addItem(keptFeed, 'Item 35',
          summary: 'Secret SUMMARY text', minutes: 35);
      await addItem(keptFeed, 'Item 36', author: 'Secret AUTHOR', minutes: 36);
      await addItem(keptFeed, 'Item 37', minutes: 37);
      final filterId = await addFilter(
          'Item', const SearchOptions(field: SearchField.title));
      await ArticleMuteStore.muteKeyword(
          null, '  sEcReT ', const Duration(days: 1));
      final container = await start();

      final first = await settle(container, 'filter_$filterId');
      expect(first.items, hasLength(30));
      expect(first.items.any((item) => item.title == 'Item 35'), isFalse);
      expect(first.items.any((item) => item.title == 'Item 36'), isFalse);
      expect(first.items.any((item) => item.title == 'Item 37'), isTrue);
      expect(first.hasMore, isTrue);

      final controller = container
          .read(articleListControllerProvider('filter_$filterId').notifier);
      await controller.loadMore();
      final second = container
          .read(articleListControllerProvider('filter_$filterId'))
          .requireValue;
      expect(second.items, hasLength(36),
          reason: '38 matches minus the two keyword-muted rows');
      expect(second.items.any((item) => item.title == 'Item 35'), isFalse);
      expect(second.items.any((item) => item.title == 'Item 36'), isFalse);
      expect(second.items.map((item) => item.id).toSet(), hasLength(36));
      expect(second.hasMore, isFalse);
    });
  });

  group('folder and account consistency', () {
    test('folder timeline pages past muted sources without repeats', () async {
      final folderId = await db.into(db.folders).insert(FoldersCompanion.insert(
            name: 'Tech',
            createdAt: DateTime(2024, 1, 1),
            updatedAt: DateTime(2024, 1, 1),
          ));
      final mutedFeed = await addFeed(1, 'Muted', folderId: folderId);
      final keptFeed = await addFeed(2, 'Kept', folderId: folderId);
      for (var i = 0; i < 60; i++) {
        await addItem(i.isEven ? mutedFeed : keptFeed, 'Item $i', minutes: i);
      }
      await ArticleMuteStore.muteSource(
          null, mutedFeed, const Duration(days: 1));
      final container = await start(listenList: false);

      final first = await settle(container, 'folder_$folderId');
      expect(first.items, hasLength(30));
      expect(first.items.every((item) => item.feedId == keptFeed), isTrue);
      expect(first.hasMore, isTrue);

      await container
          .read(articleListControllerProvider('folder_$folderId').notifier)
          .loadMore();
      final second = container
          .read(articleListControllerProvider('folder_$folderId'))
          .requireValue;
      expect(second.items, hasLength(30));
      expect(second.items.every((item) => item.feedId == keptFeed), isTrue);
      expect(second.items.map((item) => item.id).toSet(), hasLength(30));
      expect(second.hasMore, isFalse);
    });

    test('mutes stay scoped to the account that created them', () async {
      final accountId =
          await db.into(db.syncAccounts).insert(SyncAccountsCompanion.insert(
                serviceType: 0,
                isActive: const Value(true),
                createdAt: DateTime(2024, 1, 1),
              ));
      final mutedFeed = await addFeed(1, 'Muted', accountId: accountId);
      final keptFeed = await addFeed(2, 'Kept', accountId: accountId);
      for (var i = 0; i < 60; i++) {
        await addItem(i.isEven ? mutedFeed : keptFeed, 'Item $i',
            accountId: accountId, minutes: i);
      }
      // A local-mode mute must not hide rows in the account's timeline.
      await ArticleMuteStore.muteSource(
          null, mutedFeed, const Duration(days: 1));
      final container = await start(
        listenList: false,
        overrides: [
          activeAccountIdProvider.overrideWith((ref) async => accountId),
        ],
      );

      final before = await settle(container, 'all');
      expect(before.items, hasLength(30));
      expect(before.items.any((item) => item.feedId == mutedFeed), isTrue);

      await ArticleMuteStore.muteSource(
          accountId, mutedFeed, const Duration(days: 1));
      await container
          .read(articleListControllerProvider('all').notifier)
          .reload();
      final after = await settle(container, 'all');
      expect(after.items, hasLength(30));
      expect(after.items.any((item) => item.feedId == mutedFeed), isFalse);
      expect(after.items.every((item) => item.feedId == keptFeed), isTrue);
    });

    test('mark all as read still covers muted rows', () async {
      final mutedFeed = await addFeed(1, 'Muted');
      final keptFeed = await addFeed(2, 'Kept');
      for (var i = 0; i < 60; i++) {
        await addItem(i.isEven ? mutedFeed : keptFeed, 'Item $i', minutes: i);
      }
      await ArticleMuteStore.muteSource(
          null, mutedFeed, const Duration(days: 1));
      final container = await start(listenList: false);
      final state = await settle(container, 'all');
      expect(state.items.every((item) => item.feedId == keptFeed), isTrue);

      await container
          .read(articleListControllerProvider('all').notifier)
          .markAllAsRead();
      final rows = await db.select(db.feedItems).get();
      expect(rows.where((row) => !row.isRead), isEmpty);
    });
  });

  group('recent 24h badge', () {
    test('deducts muted sources and refreshes after mute and unmute', () async {
      final mutedFeed = await addFeed(1, 'Muted');
      final keptFeed = await addFeed(2, 'Kept');
      final now = DateTime.now();
      for (final hours in [1, 2, 23]) {
        await addItem(mutedFeed, 'Muted $hours',
            publishedAt: now.subtract(Duration(hours: hours)), minutes: hours);
      }
      // A read row and an expired row must not affect the count.
      await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
            feedId: mutedFeed,
            title: 'Muted read',
            url: 'https://example.com/muted-read.html',
            publishedAt: now.subtract(const Duration(hours: 1)),
            fetchedAt: now,
            createdAt: now,
            isRead: const Value(true),
          ));
      await addItem(mutedFeed, 'Muted old',
          publishedAt: now.subtract(const Duration(hours: 25)));
      for (final hours in [1, 2]) {
        await addItem(keptFeed, 'Kept $hours',
            publishedAt: now.subtract(Duration(hours: hours)), minutes: hours);
      }
      await addItem(keptFeed, 'Kept old',
          publishedAt: now.subtract(const Duration(hours: 25)));

      final container = await start(listenList: false);
      container.listen(recentUnreadCountProvider, (_, __) {});
      Future<void> expectRecent(int expected) async {
        for (var i = 0; i < 300; i++) {
          final value =
              container.read(recentUnreadCountProvider).valueOrNull;
          if (value == expected) return;
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(container.read(recentUnreadCountProvider).valueOrNull, expected);
      }

      await expectRecent(5);

      await ArticleMuteStore.muteSource(
          null, mutedFeed, const Duration(days: 1));
      await container.read(sourceListControllerProvider.notifier).reload();
      await expectRecent(2);

      await ArticleMuteStore.unmute(
          null, (await ArticleMuteStore.list(null)).single);
      await container.read(sourceListControllerProvider.notifier).reload();
      await expectRecent(5);

      final until = now.add(const Duration(days: 1)).millisecondsSinceEpoch;
      await db.batch((batch) => batch.insertAll(db.homeEntries, [
            for (var id = 10000; id < 11050; id++)
              HomeEntriesCompanion.insert(scope: 0, name: 'mute:source:$id:$until'),
            HomeEntriesCompanion.insert(
                scope: 0, name: 'mute:source:$mutedFeed:$until'),
            HomeEntriesCompanion.insert(
                scope: 0, name: 'mute:source:$keptFeed:$until'),
          ]));
      await container.read(sourceListControllerProvider.notifier).reload();
      await expectRecent(0);
    });
  });
}
