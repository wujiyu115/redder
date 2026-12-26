import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/datasources/local/article_local_ds.dart';
import 'package:reeder/data/models/feed_item.dart' show ContentType;
import 'package:reeder/data/models/search_options.dart';
import 'package:reeder/data/repositories/article_repository.dart';
import 'package:reeder/data/repositories/feed_repository.dart';
import 'package:reeder/features/search/search_controller.dart';
import 'package:reeder/features/source_list/source_list_controller.dart';
import 'package:reeder/shared/providers/account_provider.dart';

/// A feed repository that never answers feed lookups.
class _NoFeedRepository extends FeedRepository {
  @override
  Future<Map<int, Feed>> getFeedsByIds(Set<int> ids, {int? accountId}) async =>
      const {};
}

/// Article repository whose search calls are completed by the test.
class _ScriptedArticleRepository extends ArticleRepository {
  final calls = <(String, int?, int)>[];
  final responses = <Completer<List<FeedItem>>>[];

  @override
  Future<List<FeedItem>> searchArticles(String query,
      {int limit = 50,
      int? accountId,
      SearchOptions options = const SearchOptions(),
      FeedItem? after}) {
    calls.add((query, after?.id, limit));
    final completer = Completer<List<FeedItem>>();
    responses.add(completer);
    return completer.future;
  }

  @override
  Future<int> pendingSearchCount({int? accountId}) async => 0;
}

/// Account switch state the test can flip without touching sync storage.
class _SwitchNotifier extends AccountSwitchNotifier {
  _SwitchNotifier(super.ref);

  void set(int? id) => state = id;
}

FeedItem _item(int id) => FeedItem(
      id: id,
      feedId: 1,
      title: 'Item $id',
      url: 'https://example.com/$id',
      publishedAt: DateTime(2024, 1, 1).subtract(Duration(minutes: id)),
      fetchedAt: DateTime(2024, 1, 1),
      createdAt: DateTime(2024, 1, 1),
      contentType: ContentType.article,
      isRead: false,
      isStarred: false,
    );

ProviderContainer _container(ArticleRepository repo, {int? accountId}) =>
    ProviderContainer(overrides: [
      activeAccountIdProvider.overrideWith((ref) => accountId),
      accountSwitchProvider.overrideWith((ref) => _SwitchNotifier(ref)),
      articleRepositoryProvider.overrideWithValue(repo),
      feedRepositoryProvider.overrideWithValue(_NoFeedRepository()),
    ]);

void main() {
  test('clearing a search discards a response already in flight', () async {
    final articles = _ScriptedArticleRepository();
    final container = _container(articles);
    addTearDown(container.dispose);
    final controller = container.read(searchControllerProvider.notifier);

    final search = controller.search('old query');
    await pumpEventQueue();
    controller.clear();
    articles.responses.single.complete([]);
    await search;

    final state = container.read(searchControllerProvider);
    expect(state.query, isEmpty);
    expect(state.hasSearched, isFalse);
  });

  test('loadMore appends the next page once, then stops', () async {
    final articles = _ScriptedArticleRepository();
    final container = _container(articles);
    addTearDown(container.dispose);
    final controller = container.read(searchControllerProvider.notifier);

    final search = controller.search('数据库');
    await pumpEventQueue();
    articles.responses.single.complete(
        [for (var id = 1; id <= SearchController.pageSize; id++) _item(id)]);
    await search;

    var state = container.read(searchControllerProvider);
    expect(state.results, hasLength(SearchController.pageSize));
    expect(state.hasMore, isTrue);
    expect(state.isLoadingMore, isFalse);
    expect(articles.calls.single.$3, SearchController.pageSize);

    // Two loadMore calls while the page is in flight only request it once.
    final more = controller.loadMore();
    final second = controller.loadMore();
    await pumpEventQueue();
    expect(articles.calls, hasLength(2));
    expect(articles.calls.last.$2, SearchController.pageSize);
    expect(container.read(searchControllerProvider).isLoadingMore, isTrue);
    // A duplicate of the cursor item must not appear twice.
    articles.responses.last
        .complete([_item(SearchController.pageSize), _item(SearchController.pageSize + 1)]);
    await more;
    await second;

    state = container.read(searchControllerProvider);
    expect(state.results, hasLength(SearchController.pageSize + 1));
    expect(state.results.map((item) => item.id).toSet(),
        hasLength(SearchController.pageSize + 1));
    expect(state.hasMore, isFalse);
    expect(state.isLoadingMore, isFalse);

    await controller.loadMore();
    expect(articles.calls, hasLength(2));
  });

  test('a page that lands after a new query is dropped', () async {
    final articles = _ScriptedArticleRepository();
    final container = _container(articles);
    addTearDown(container.dispose);
    final controller = container.read(searchControllerProvider.notifier);

    final search = controller.search('old');
    await pumpEventQueue();
    articles.responses.single.complete(
        [for (var id = 1; id <= SearchController.pageSize; id++) _item(id)]);
    await search;

    final stale = controller.loadMore();
    await pumpEventQueue();
    final next = controller.search('new');
    await pumpEventQueue();
    articles.responses.last.complete([_item(999)]);
    await next;
    // The superseded page arrives late.
    articles.responses[1].complete([_item(500)]);
    await stale;

    final state = container.read(searchControllerProvider);
    expect(state.query, 'new');
    expect(state.results.map((item) => item.id), [999]);
    expect(state.hasMore, isFalse);
  });

  group('database paging', () {
    late AppDatabase db;
    late ArticleLocalDataSource source;

    setUp(() async {
      await AppDatabase.initializeForTesting();
      db = AppDatabase.instance;
      source = ArticleLocalDataSource(db: db);
      final now = DateTime.now();
      await db.into(db.folders).insert(
          FoldersCompanion.insert(name: 'Tech', createdAt: now, updatedAt: now));
      await db.into(db.feeds).insert(FeedsCompanion.insert(
          title: 'Feed',
          feedUrl: 'feed',
          createdAt: now,
          updatedAt: now));
      for (var i = 0; i < 135; i++) {
        await source.upsert(
            FeedItemsCompanion.insert(
                feedId: 1,
                title: 'Post $i',
                url: 'post$i',
                content: const Value('全文 数据库 内容'),
                publishedAt: now.subtract(Duration(minutes: i)),
                fetchedAt: now,
                createdAt: now),
            accountId: i < 130 ? null : 7);
      }
    });

    tearDown(AppDatabase.shutdown);

    test('pages past 100 results without duplicates or account leaks',
        () async {
      final container = _container(ArticleRepository(localDs: source));
      addTearDown(container.dispose);
      final controller = container.read(searchControllerProvider.notifier);

      await controller.search('数据库');
      var state = container.read(searchControllerProvider);
      expect(state.results, hasLength(100));
      expect(state.hasMore, isTrue);
      expect(state.pendingIndex, greaterThan(0));

      await controller.loadMore();
      state = container.read(searchControllerProvider);
      expect(state.results, hasLength(130));
      expect(state.results.map((item) => item.id).toSet(), hasLength(130));
      expect(state.results.every((item) => item.accountId == null), isTrue);
      expect(state.hasMore, isFalse);

      await controller.loadMore();
      expect(container.read(searchControllerProvider).results, hasLength(130));
    });

    test('account switch resets the paged results', () async {
      final container = _container(ArticleRepository(localDs: source));
      addTearDown(container.dispose);
      final controller = container.read(searchControllerProvider.notifier);

      await controller.search('数据库');
      await controller.loadMore();
      expect(container.read(searchControllerProvider).results, hasLength(130));

      (container.read(accountSwitchProvider.notifier) as _SwitchNotifier)
          .set(7);
      await pumpEventQueue();
      final state = container.read(searchControllerProvider);
      expect(state.results, isEmpty);
      expect(state.hasMore, isFalse);
      expect(state.isLoadingMore, isFalse);
    });
  });
}
