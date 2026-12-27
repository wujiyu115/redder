import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/models/search_options.dart';
import 'package:reeder/features/article_list/article_list_controller.dart';
import 'package:reeder/features/source_list/source_list_controller.dart';
import 'package:reeder/shared/providers/account_provider.dart';
import 'package:reeder/shared/providers/settings_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late ProviderContainer container;
  late int filterId;

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;

    await db.delete(db.feedItems).go();
    await db.delete(db.feeds).go();
    await db.delete(db.filters).go();
    await db.delete(db.appSettingsTable).go();

    final feedId = await db.into(db.feeds).insert(FeedsCompanion.insert(
          title: 'Feed',
          feedUrl: 'https://example.com/feed.xml',
          createdAt: DateTime(2024, 1, 1),
          updatedAt: DateTime(2024, 1, 1),
        ));

    // 45 matching items interleaved with 45 non-matching ones, so the filter
    // has to actually scan instead of taking the first N rows.
    for (var i = 0; i < 90; i++) {
      await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
            feedId: feedId,
            title: i.isEven ? 'Flutter $i' : 'Rust $i',
            url: 'https://example.com/item-$i',
            content: const Value('<p>body</p>'),
            publishedAt: DateTime(2024, 1, 1).add(Duration(minutes: i)),
            fetchedAt: DateTime(2024, 1, 2),
            createdAt: DateTime(2024, 1, 2),
          ));
    }

    filterId = await db.into(db.filters).insert(FiltersCompanion.insert(
          name: 'Flutter only',
          includeKeywords: const Value('["flutter"]'),
          createdAt: DateTime(2024, 1, 1),
          updatedAt: DateTime(2024, 1, 1),
        ));

    container = ProviderContainer(overrides: [
      // The real provider resolves through the sync repository, which needs
      // plugin channels that do not exist in a widget test — it never
      // completes, and the list controller gates its first load on it.
      activeAccountIdProvider.overrideWith((ref) async => null),
    ]);
    container.listen(
      articleListControllerProvider('filter_$filterId'),
      (_, __) {},
    );
    container.listen(settingsProvider, (_, __) {});
    container.listen(sourceListControllerProvider, (_, __) {});
    for (var i = 0;
        i < 100 && container.read(settingsProvider).isLoading;
        i++) {
      await Future<void>.delayed(Duration.zero);
    }
  });

  tearDown(() => container.dispose());

  AsyncValue<ArticleListState> read(String timelineId) =>
      container.read(articleListControllerProvider(timelineId));

  /// Polls until the controller publishes data (drift runs off the microtask
  /// queue, so a fixed number of `Future.delayed(Duration.zero)` hops is not
  /// enough).
  Future<ArticleListState> settle(String timelineId) async {
    for (var i = 0; i < 200; i++) {
      final state = read(timelineId);
      if (state.valueOrNull != null) return state.valueOrNull!;
      if (state.hasError) fail('load failed: ${state.error}');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('timed out waiting for article list state');
  }

  test('filter timeline pages through every match exactly once', () async {
    final key = 'filter_$filterId';
    final controller =
        container.read(articleListControllerProvider(key).notifier);
    await settle(key);

    // Page until the list reports no more.
    var guard = 0;
    while (read(key).valueOrNull!.hasMore) {
      await controller.loadMore();
      await settle(key);
      if (++guard > 10) break;
    }

    final state = read(key).valueOrNull!;

    expect(state.items.length, 45);
    expect(
        state.items.map((i) => i.title).every((t) => t.startsWith('Flutter')),
        isTrue);
    expect(state.items.map((i) => i.id).toSet().length, 45,
        reason: 'a match must never be returned twice across pages');
    // Newest first: item 88 is the newest even index.
    expect(state.items.first.title, 'Flutter 88');
    expect(state.items.last.title, 'Flutter 0');
  });

  test('a damaged saved search blocks bulk reads and pending confirmations',
      () async {
    final key = 'filter_$filterId';
    final rows = await settle(key);
    final controller =
        container.read(articleListControllerProvider(key).notifier);
    final ids = await controller.unreadRange(rows.items.first.id, above: false);
    expect(ids, isNotEmpty);
    await db.update(db.filters).write(const FiltersCompanion(
        savedSearch: Value('{'), includeKeywords: Value('[]')));
    await expectLater(controller.markRangeAsRead(ids, controller.window),
        throwsA(isA<InvalidSavedSearch>()));
    await controller.reload();
    expect(read(key).error, isA<InvalidSavedSearch>());
    await expectLater(
        controller.markAllAsRead(), throwsA(isA<InvalidSavedSearch>()));
    expect((await db.select(db.feedItems).get()).where((item) => item.isRead),
        isEmpty);
  });

  test('mark all as read updates every filter match across pages', () async {
    final key = 'filter_$filterId';
    await settle(key);
    await container
        .read(articleListControllerProvider(key).notifier)
        .markAllAsRead();
    final rows = await db.select(db.feedItems).get();
    expect(rows.where((row) => row.isRead).length, 45);
    expect(rows.every((row) => row.isRead == row.title.startsWith('Flutter')),
        isTrue);
  });

  test('reopening a feed immediately hides rows marked read by scrolling',
      () async {
    final feed = await db.select(db.feeds).getSingle();
    final key = 'feed_${feed.id}';
    final provider = articleListControllerProvider(key);
    final visit = container.listen(provider, (_, __) {});
    final first = await settle(key);
    final ids = first.items.take(3).map((item) => item.id).toList();
    container.read(provider.notifier).markReadOnScroll(ids);
    expect(
        read(key).requireValue.items.take(3).every((row) => row.isRead), isTrue);

    // Leave before the scroll batch timer fires and reuse the same container.
    visit.close();
    container.listen(provider, (_, __) {});
    final reopened = await settle(key);
    expect(reopened.items.first.id, first.items[3].id);
    expect(reopened.items.any((row) => ids.contains(row.id)), isFalse);
    expect(reopened.items.every((row) => !row.isRead), isTrue);
    expect(reopened.items, hasLength(30));
  });

  test('reading the first page does not skip unread rows on the next page',
      () async {
    final first = await settle('unread');
    final controller =
        container.read(articleListControllerProvider('unread').notifier);
    final ids = first.items.take(10).map((item) => item.id).toList();
    controller.markReadOnScroll(ids);
    await container.read(articleRepositoryProvider).markMultipleAsRead(ids);
    await controller.loadMore();
    final items = read('unread').requireValue.items;
    expect(items[30].title, 'Rust 59');
    expect(items.map((item) => item.id).toSet(), hasLength(60));
  });

  test('changing order reloads an existing timeline', () async {
    await settle('all');
    await container.read(settingsProvider.notifier).setSortOrder('oldest');
    expect((await settle('all')).items.first.title, 'Flutter 0');
  });

  test('expiry hides old articles without losing search or saved data',
      () async {
    final settings = container.read(settingsProvider.notifier);
    final repo = container.read(articleRepositoryProvider);
    final key = 'filter_$filterId';
    await settle(key);
    await settings.setContentExpiryDays(7);
    await container.read(sourceListControllerProvider.notifier).reload();
    expect((await settle(key)).items, isEmpty);
    expect((await settle('all')).items, isEmpty);
    expect(
        container
            .read(sourceListControllerProvider)
            .requireValue
            .totalUnreadCount,
        0);
    expect(await repo.searchArticles('Flutter 88'), hasLength(1));
    await container
        .read(articleListControllerProvider('all').notifier)
        .markAllAsRead();
    expect(await repo.getUnreadArticleIds(), hasLength(90));
    await settings.setContentExpiryDays(0);
    expect((await settle(key)).items, hasLength(30));
    expect(await repo.getArticleCount(), 90);
  });

  test(
      'mark unread timeline as read spans batches and leaves expired rows alone',
      () async {
    final feedId = (await db.select(db.feeds).getSingle()).id;
    final now = DateTime.now();
    await db.batch((batch) {
      batch.insertAll(db.feedItems, [
        for (var i = 0; i < 205; i++)
          FeedItemsCompanion.insert(
            feedId: feedId,
            title: 'New $i',
            url: 'https://example.com/new-$i',
            publishedAt: now,
            fetchedAt: now,
            createdAt: now,
          ),
      ]);
    });
    await container.read(settingsProvider.notifier).setContentExpiryDays(7);
    await settle('unread');
    await container
        .read(articleListControllerProvider('unread').notifier)
        .markAllAsRead();
    final rows = await db.select(db.feedItems).get();
    expect(rows.where((row) => row.isRead), hasLength(205));
    expect(rows.every((row) => row.isRead == row.title.startsWith('New ')),
        isTrue);
  });

  test('concurrent loadMore and markAllAsRead do not duplicate filter rows',
      () async {
    final key = 'filter_$filterId';
    await settle(key);
    final controller =
        container.read(articleListControllerProvider(key).notifier);
    await Future.wait([
      controller.loadMore(),
      controller.markAllAsRead(),
    ]);
    await settle(key);
    final items = read(key).requireValue.items;
    expect(items.map((item) => item.id).toSet(), hasLength(items.length));
  });

  test('reload rebuilds the scan cache from scratch', () async {
    final key = 'filter_$filterId';
    final controller =
        container.read(articleListControllerProvider(key).notifier);
    final firstLoad = (await settle(key)).items.map((i) => i.id).toList();

    await controller.reload();
    final secondLoad = (await settle(key)).items.map((i) => i.id).toList();

    expect(secondLoad, firstLoad);
  });
}
