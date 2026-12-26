import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/models/search_options.dart';
import 'package:reeder/data/services/article_mutes.dart';
import 'package:reeder/features/article_list/article_list_controller.dart';
import 'package:reeder/features/source_list/source_list_controller.dart';
import 'package:reeder/shared/providers/account_provider.dart';
import 'package:reeder/shared/providers/settings_provider.dart';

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

  Future<int> addFeed(int id, String title) => db.into(db.feeds).insert(
        FeedsCompanion.insert(
          id: Value(id),
          title: title,
          feedUrl: 'https://example.com/$title.xml',
          createdAt: DateTime(2024, 1, 1),
          updatedAt: DateTime(2024, 1, 1),
        ),
      );

  Future<void> addItem(int feedId, String title,
      {String? summary, String? author, int minutes = 0}) {
    return db.into(db.feedItems).insert(FeedItemsCompanion.insert(
          feedId: feedId,
          title: title,
          summary: Value(summary),
          author: Value(author),
          url: 'https://example.com/$feedId-$minutes.html',
          publishedAt: DateTime(2024, 1, 1).add(Duration(minutes: minutes)),
          fetchedAt: DateTime(2024, 1, 2),
          createdAt: DateTime(2024, 1, 2),
        ));
  }

  group('ArticleMuteStore', () {
    test('keeps mutes per account and survives a reload', () async {
      await ArticleMuteStore.muteSource(1, 7, const Duration(days: 1));
      await ArticleMuteStore.muteKeyword(2, 'flutter', const Duration(days: 7));

      final accountOne = await ArticleMuteStore.rules(1);
      expect(accountOne.feedIds, {7});
      expect(accountOne.keywords, isEmpty);

      final local = await ArticleMuteStore.rules(null);
      expect(local.isEmpty, isTrue);

      final accountTwo = await ArticleMuteStore.list(2);
      expect(accountTwo, hasLength(1));
      expect(accountTwo.single.keyword, 'flutter');
      // 7 days, not 1.
      expect(accountTwo.single.until.difference(DateTime.now()).inHours,
          greaterThan(24 * 6));
    });

    test('drops expired mutes even though the row stays behind', () async {
      await db.into(db.homeEntries).insert(
            HomeEntriesCompanion.insert(
              scope: 0,
              name:
                  'mute:source:3:${DateTime.now().subtract(const Duration(minutes: 1)).millisecondsSinceEpoch}',
            ),
          );
      expect((await ArticleMuteStore.rules(null)).isEmpty, isTrue);
      expect(await ArticleMuteStore.list(null), isEmpty);
    });

    test('trims keywords and matches title, summary and author ignoring case',
        () async {
      await ArticleMuteStore.muteKeyword(
          null, '  RuSt ', const Duration(days: 1));
      expect((await ArticleMuteStore.list(null)).single.keyword, 'RuSt');
      final rules = await ArticleMuteStore.rules(null);
      expect(rules.keywords, ['rust']);

      final feedId = await addFeed(1, 'Daily');
      await addItem(feedId, 'RUST news', minutes: 1);
      await addItem(feedId, 'Weekly', summary: 'all about rust', minutes: 2);
      await addItem(feedId, 'Weekly 2', author: 'Rustacean', minutes: 3);
      await addItem(feedId, 'Flutter news', minutes: 4);
      final items = await db.select(db.feedItems).get();
      expect(rules.blocks(items[0]), isTrue, reason: 'title');
      expect(rules.blocks(items[1]), isTrue, reason: 'summary');
      expect(rules.blocks(items[2]), isTrue, reason: 'author');
      expect(rules.blocks(items[3]), isFalse);
    });

    test('escaping keeps separators and wildcards inside the keyword',
        () async {
      await ArticleMuteStore.muteKeyword(
          null, 'c++: 100%_off', const Duration(days: 1));
      await ArticleMuteStore.muteKeyword(null, 'other', const Duration(days: 1));
      final mutes = await ArticleMuteStore.list(null);
      expect(mutes.map((m) => m.keyword).toSet(), {'c++: 100%_off', 'other'});
      expect((await ArticleMuteStore.rules(null)).keywords,
          containsAll(<String>['c++: 100%_off', 'other']));
    });

    test('re-muting replaces the previous row and unmute removes it',
        () async {
      await ArticleMuteStore.muteSource(null, 5, const Duration(days: 1));
      final first = (await ArticleMuteStore.list(null)).single;
      await ArticleMuteStore.muteSource(null, 5, const Duration(days: 7));
      final second = await ArticleMuteStore.list(null);
      expect(second, hasLength(1));
      expect(second.single.until.isAfter(first.until), isTrue);

      await ArticleMuteStore.unmute(null, second.single);
      expect(await ArticleMuteStore.list(null), isEmpty);
      expect((await ArticleMuteStore.rules(null)).isEmpty, isTrue);
    });
  });

  group('timeline hiding', () {
    late ProviderContainer container;
    late int mutedFeed;
    late int keptFeed;

    setUp(() async {
      mutedFeed = await addFeed(1, 'Muted');
      keptFeed = await addFeed(2, 'Kept');
      // Alternate feeds newest-first so a muted source is spread across pages.
      for (var i = 0; i < 60; i++) {
        await addItem(i.isEven ? mutedFeed : keptFeed, 'Item $i',
            minutes: i);
      }

    });

    tearDown(() => container.dispose());

    /// Builds the container after the test's mutes exist: listening to the
    /// list controller starts its first load immediately.
    Future<void> start() async {
      container = ProviderContainer(overrides: [
        // The real provider needs plugin channels a test has no access to, and
        // the list controllers gate their first load on it.
        activeAccountIdProvider.overrideWith((ref) async => null),
      ]);
      container.listen(articleListControllerProvider('all'), (_, __) {});
      container.listen(settingsProvider, (_, __) {});
      container.listen(sourceListControllerProvider, (_, __) {});
      for (var i = 0;
          i < 100 && container.read(settingsProvider).isLoading;
          i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    AsyncValue<ArticleListState> readList(String timelineId) =>
        container.read(articleListControllerProvider(timelineId));

    /// Polls until the controller publishes data (drift runs off the microtask
    /// queue, so a fixed number of `Future.delayed(Duration.zero)` hops is not
    /// enough).
    Future<ArticleListState> settle(String timelineId) async {
      for (var i = 0; i < 200; i++) {
        final state = readList(timelineId);
        if (state.valueOrNull != null) return state.valueOrNull!;
        if (state.hasError) fail('load failed: ${state.error}');
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      fail('timed out waiting for article list state');
    }

    test('hides a muted source and keeps paging until the page is full',
        () async {
      await ArticleMuteStore.muteSource(
          null, mutedFeed, const Duration(days: 1));
      await start();
      final state = await settle('all');
      expect(state.items, hasLength(30),
          reason: 'the first page must be filled from unmuted rows');
      expect(state.items.every((item) => item.feedId == keptFeed), isTrue);
      expect(state.hasMore, isTrue);

      final controller =
          container.read(articleListControllerProvider('all').notifier);
      await controller.loadMore();
      final after = readList('all').valueOrNull!;
      expect(after.items, hasLength(30),
          reason: 'kept feed has exactly 30 items in total');
      expect(after.items.every((item) => item.feedId == keptFeed), isTrue);
      expect(after.items.map((item) => item.id).toSet(), hasLength(30),
          reason: 'paging must not repeat or stall on muted rows');
      expect(after.hasMore, isFalse);

      final rows = await db.select(db.feedItems).get();
      expect(rows.where((row) => row.isRead), isEmpty,
          reason: 'hiding must not touch read state');
    });

    test('hides a keyword across feeds and restores it after unmute', () async {
      await ArticleMuteStore.muteKeyword(
          null, 'ITEM 3', const Duration(days: 1));
      await start();
      final state = await settle('all');
      expect(state.items, hasLength(30), reason: 'page stays full');
      expect(state.items.any((item) => item.title == 'Item 39'), isFalse);
      expect(state.items.any((item) => item.title == 'Item 29'), isTrue);

      await ArticleMuteStore.unmute(
          null, (await ArticleMuteStore.list(null)).single);
      await container
          .read(articleListControllerProvider('all').notifier)
          .reload();
      final restored = readList('all').valueOrNull!;
      expect(restored.items.any((item) => item.title == 'Item 39'), isTrue);
    });

    test('source list keeps a muted source but stops counting it', () async {
      await start();
      expect(await _feedUnread(container, mutedFeed), 30);
      expect(
          container
              .read(sourceListControllerProvider)
              .valueOrNull!
              .articlesUnreadCount,
          60);
      await ArticleMuteStore.muteSource(
          null, mutedFeed, const Duration(days: 1));
      await container.read(sourceListControllerProvider.notifier).reload();
      expect(await _feedUnread(container, mutedFeed), 0);
      expect(await _feedUnread(container, keptFeed), 30);
      expect(
          container
              .read(sourceListControllerProvider)
              .valueOrNull!
              .articlesUnreadCount,
          30);
    });

    test('saved search filter keeps paging past muted matches', () async {
      final filterId = await db.into(db.filters).insert(FiltersCompanion.insert(
            name: 'All items',
            savedSearch: Value(const SavedSearch(
                    'Item', SearchOptions(field: SearchField.title))
                .encode()),
            createdAt: DateTime(2024, 1, 1),
            updatedAt: DateTime(2024, 1, 1),
          ));
      await ArticleMuteStore.muteSource(
          null, mutedFeed, const Duration(days: 1));
      await start();
      final state = await settle('filter_$filterId');
      expect(state.items, hasLength(30),
          reason: 'muted search matches must not shorten the page');
      expect(state.items.every((item) => item.feedId == keptFeed), isTrue);
    });
  });
}

Future<int> _feedUnread(ProviderContainer container, int feedId) async {
  for (var i = 0; i < 200; i++) {
    final state = container.read(sourceListControllerProvider).valueOrNull;
    if (state != null) {
      return state.feeds.firstWhere((feed) => feed.id == feedId).unreadCount;
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('timed out waiting for source list state');
}
