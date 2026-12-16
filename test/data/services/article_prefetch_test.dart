import 'dart:async';

import 'package:dio/dio.dart' show InterceptorsWrapper, Response;
import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/network/dio_client.dart';
import 'package:reeder/data/services/article_prefetch.dart';
import 'package:reeder/features/article_detail/article_detail_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late FeedItem item;
  late ProviderContainer container;
  final requests = <String>[];
  var active = true;
  var network = 'wifi';
  var stopOnRequest = false;
  const channel = MethodChannel('dev.fluttercommunity.plus/connectivity');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final interceptor = InterceptorsWrapper(onRequest: (options, handler) {
    requests.add(options.uri.path);
    if (stopOnRequest) active = false;
    handler.resolve(Response<String>(
        requestOptions: options,
        statusCode: 200,
        data: options.uri.path == '/4'
            ? '<title>Just a moment</title>'
            : '<article>Saved ${options.uri.path}<img src="/a.jpg"></article>'));
  });

  setUp(() async {
    network = 'wifi';
    active = true;
    stopOnRequest = false;
    requests.clear();
    messenger.setMockMethodCallHandler(channel, (_) async => [network]);
    DioClient.instance.dio.interceptors.add(interceptor);
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    container = ProviderContainer();
    final now = DateTime.now();
    for (var i = 1; i <= 5; i++) {
      await db.into(db.feeds).insert(FeedsCompanion.insert(
          title: 'News $i', feedUrl: 'feed$i', createdAt: now, updatedAt: now));
      await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
          feedId: i,
          title: 'Post $i',
          url: 'https://example.com/$i',
          content: const Value('Original'),
          publishedAt: now,
          fetchedAt: now,
          createdAt: now,
          isStarred: Value(i == 2 || i == 5),
          accountId: Value(i == 5 ? 7 : null)));
    }
    item = await (db.select(db.feedItems)..where((t) => t.id.equals(1)))
        .getSingle();
    await db.customStatement(
        "INSERT INTO home_entries(scope,name) VALUES(0,'pin:feed_3')");
    await db.customStatement(
        "INSERT INTO tags(id,name,created_at,is_built_in) VALUES (1,'Later',1,1)");
    await db.customStatement(
        'INSERT INTO tagged_items(tag_id,item_id,tagged_at) VALUES(1,1,1)');
  });
  tearDown(() async {
    container.dispose();
    DioClient.instance.dio.interceptors.remove(interceptor);
    messenger.setMockMethodCallHandler(channel, null);
    await AppDatabase.shutdown();
  });

  test('preference defaults off, is scoped, and mobile cannot start a prefetch',
      () async {
    expect(await container.read(prefetchLimitProvider(null).future), 0);
    await setPrefetchLimit(null, 10);
    expect(await container.refresh(prefetchLimitProvider(null).future), 10);
    expect(await container.read(prefetchLimitProvider(7).future), 0);
    network = 'mobile';
    await prefetchArticles(null, 10, active: () => active, wifi: onWifi);
    expect(requests, isEmpty);
    await setPrefetchLimit(null, 0);
    expect(await container.refresh(prefetchLimitProvider(null).future), 0);
  });

  test(
      'priority, limit, account isolation, relative images, failures and deletion',
      () async {
    final images = <String>[];
    await prefetchArticles(null, 3,
        active: () => active,
        wifi: onWifi,
        cacheImage: (url) async {
          images.add(url);
          throw Exception('offline');
        });
    expect(requests, ['/1', '/2', '/3']);
    expect(images.first, 'https://example.com/a.jpg');
    expect(await cachedArticle(item), contains('Saved /1'));
    await prefetchArticles(null, 10, active: () => active, wifi: onWifi);
    expect(requests, ['/1', '/2', '/3', '/4']);
    expect(await db.customSelect('SELECT * FROM article_cache').get(),
        hasLength(3));
    expect(await cachedArticle(item), contains('Saved /1'));
    await db.clearAll();
    expect(await cachedArticle(item), isNull);
  });

  test(
      'switching account or disabling during a fetch discards the late response',
      () async {
    stopOnRequest = true;
    await prefetchArticles(null, 10, active: () => active, wifi: onWifi);
    expect(requests, ['/1']);
    expect(await cachedArticle(item), isNull);
  });

  test(
      'offline open uses the saved body without a request and keeps RSS intact',
      () async {
    await prefetchArticles(null, 1, active: () => active, wifi: onWifi);
    network = 'none';
    final provider = articleDetailControllerProvider((1, 'all'));
    final loaded = Completer<ArticleDetailState>();
    container.listen(provider, (_, value) {
      if (!loaded.isCompleted && !value.isLoading) {
        loaded.complete(value.requireValue);
      }
    });
    final state = await loaded.future;
    expect(state.isReaderView, isTrue);
    expect(state.readerContent, contains('Saved /1'));
    expect(state.displayContent, 'Original');
    expect(requests, ['/1']);
  });
}
