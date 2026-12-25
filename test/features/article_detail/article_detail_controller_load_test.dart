import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/repositories/article_repository.dart';
import 'package:reeder/data/repositories/feed_repository.dart';
import 'package:reeder/data/repositories/tag_repository.dart';
import 'package:reeder/features/article_detail/article_detail_controller.dart';
import 'package:reeder/features/source_list/source_list_controller.dart';

class _StaticArticleRepository extends Fake implements ArticleRepository {
  _StaticArticleRepository(this.item);

  final FeedItem item;

  @override
  Future<FeedItem?> getArticleById(int id, {int? accountId}) async => item;
}

class _GatedFeedRepository extends Fake implements FeedRepository {
  final started = Completer<void>();
  final release = Completer<void>();
  final calls = <int>[];

  @override
  Future<Feed?> getFeedById(int id, {int? accountId}) {
    calls.add(id);
    if (!started.isCompleted) started.complete();
    return release.future.then((_) => null);
  }
}

class _GatedTagRepository extends Fake implements TagRepository {
  static final _now = DateTime(2026, 1, 1);

  final called = <String>[];
  final release = Completer<void>();
  final later = Tag(
      id: 1,
      name: 'Later',
      isBuiltIn: true,
      isShared: false,
      itemCount: 0,
      sortOrder: 0,
      createdAt: _now);
  final bookmarks = Tag(
      id: 2,
      name: 'Bookmarks',
      isBuiltIn: true,
      isShared: false,
      itemCount: 0,
      sortOrder: 1,
      createdAt: _now);
  final favorites = Tag(
      id: 3,
      name: 'Favorites',
      isBuiltIn: true,
      isShared: false,
      itemCount: 0,
      sortOrder: 2,
      createdAt: _now);

  Future<T> _held<T>(String name, T value) {
    called.add(name);
    return release.future.then((_) => value);
  }

  @override
  Future<Tag?> getLaterTag({int? accountId}) => _held('later', later);

  @override
  Future<Tag?> getBookmarksTag({int? accountId}) =>
      _held('bookmarks', bookmarks);

  @override
  Future<Tag?> getFavoritesTag({int? accountId}) =>
      _held('favorites', favorites);

  @override
  Future<List<int>> getTagIdsForItem(int itemId, {int? accountId}) =>
      _held('itemIds', <int>[1]);
}

Future<ArticleDetailState> _load(ProviderContainer container) {
  final provider = articleDetailControllerProvider((1, 'all'));
  final completer = Completer<ArticleDetailState>();
  late ProviderSubscription<AsyncValue<ArticleDetailState>> subscription;
  subscription = container.listen(provider, (_, next) {
    if (completer.isCompleted) return;
    if (next.hasValue) {
      subscription.close();
      completer.complete(next.requireValue);
    } else if (next.hasError) {
      subscription.close();
      completer.completeError(next.error!, next.stackTrace);
    }
  });
  return completer.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ProviderContainer container;
  final now = DateTime(2026, 1, 1);
  const channel = MethodChannel('dev.fluttercommunity.plus/connectivity');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    messenger.setMockMethodCallHandler(channel, (_) async => ['wifi']);
    await db.into(db.feeds).insert(FeedsCompanion.insert(
        title: 'Feed', feedUrl: 'feed', createdAt: now, updatedAt: now));
    await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
        feedId: 1,
        title: 'Post',
        url: 'https://example.com/1',
        publishedAt: now,
        fetchedAt: now,
        createdAt: now,
        isStarred: const Value(true)));
    await db.customStatement(
        "INSERT INTO tags(id,name,created_at,is_built_in,sort_order) VALUES (1,'Later',1,1,0)");
    await db.customStatement(
        "INSERT INTO tags(id,name,created_at,is_built_in,sort_order) VALUES (2,'Bookmarks',1,1,1)");
    await db.customStatement(
        "INSERT INTO tags(id,name,created_at,is_built_in,sort_order) VALUES (3,'Favorites',1,1,2)");
    await db.customStatement(
        'INSERT INTO tagged_items(tag_id,item_id,tagged_at) VALUES(1,1,1)');
    await db.customStatement(
        "INSERT INTO article_cache(article_id,html) VALUES(1,'<p>cached</p>')");
    container = ProviderContainer();
  });

  tearDown(() async {
    container.dispose();
    messenger.setMockMethodCallHandler(channel, null);
    await AppDatabase.shutdown();
  });

  test('loads feed, tag states and cached copy into the first state', () async {
    final state = await _load(container);

    expect(state.article.title, 'Post');
    expect(state.feedTitle, 'Feed');
    expect(state.laterTagId, 1);
    expect(state.bookmarksTagId, 2);
    expect(state.tagStates, {1: true, 2: false, 3: true});
    expect(state.isReaderView, isFalse);
    expect(state.readerContent, '<p>cached</p>');
  });

  test('drops a cached copy owned by another account', () async {
    await db.into(db.syncAccounts).insert(SyncAccountsCompanion.insert(
          serviceType: 1,
          createdAt: now,
          isActive: const Value(true),
        ));
    await (db.update(db.feedItems)..where((t) => t.id.equals(1)))
        .write(const FeedItemsCompanion(accountId: Value(7)));

    final state = await _load(container);

    expect(state.readerContent, isNull);
    expect(state.isReaderView, isFalse);
  });

  test('starts feed, tag reads and cached lookup together', () async {
    final item = await (db.select(db.feedItems)..where((t) => t.id.equals(1)))
        .getSingle();
    final feedRepo = _GatedFeedRepository();
    final tagRepo = _GatedTagRepository();
    container.dispose();
    container = ProviderContainer(overrides: [
      articleRepositoryProvider
          .overrideWithValue(_StaticArticleRepository(item)),
      feedRepositoryProvider.overrideWithValue(feedRepo),
      tagRepositoryProvider.overrideWithValue(tagRepo),
    ]);

    final future = _load(container);
    await feedRepo.started.future;

    expect(tagRepo.called,
        containsAll(['later', 'bookmarks', 'favorites', 'itemIds']));
    expect(feedRepo.calls, [item.feedId]);

    feedRepo.release.complete();
    tagRepo.release.complete();
    final state = await future;
    expect(state.tagStates, {1: true, 2: false, 3: true});
  });
}
