import 'dart:async';

import 'package:dio/dio.dart' show InterceptorsWrapper, Response;
import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/network/dio_client.dart';
import 'package:reeder/data/services/article_prefetch.dart';
import 'package:reeder/data/services/image_cache_manager.dart';
import 'package:reeder/features/article_detail/article_detail_controller.dart';
import 'package:reeder/shared/providers/account_provider.dart';
import 'package:reeder/shared/providers/settings_provider.dart';

class _Hit extends Fake implements FileInfo {}

class _Images extends Fake implements ReederImageCacheManager {
  final cached = <String>{};
  final downloads = <String>[];
  final limits = <int>[];
  String? failUrl;
  String? evictUrl;

  @override
  Future<FileInfo?> getFileFromCache(String key,
          {bool ignoreMemCache = false}) async =>
      cached.contains(key) ? _Hit() : null;

  @override
  Future<FileInfo> downloadFile(String url,
      {String? key,
      Map<String, String>? authHeaders,
      bool force = false}) async {
    downloads.add(url);
    if (url == failUrl) throw Exception('offline');
    cached.add(url);
    return _Hit();
  }

  @override
  Future<void> enforceSizeCap(int maxBytes) async {
    limits.add(maxBytes);
    cached.remove(evictUrl);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late FeedItem item;
  late ProviderContainer container;
  late _Images images;
  Future<void> Function()? beforeResponse;
  const image = 'https://example.com/a.jpg';
  const cover = 'https://example.com/cover.jpg';
  final requests = <String>[];
  var active = true;
  var network = 'wifi';
  var stopOnRequest = false;
  const channel = MethodChannel('dev.fluttercommunity.plus/connectivity');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final interceptor = InterceptorsWrapper(onRequest: (options, handler) async {
    requests.add(options.uri.path);
    if (stopOnRequest) active = false;
    await beforeResponse?.call();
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
    beforeResponse = null;
    images = _Images();
    container = ProviderContainer(overrides: [
      reederImageCacheManagerProvider.overrideWithValue(images),
    ]);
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

  Future<ArticleDetailController> open(int id, {bool offline = false}) async {
    final provider = articleDetailControllerProvider(
        (id, offline ? 'smart_offline' : 'all'));
    final loaded = Completer<void>();
    container.listen(provider, (_, value) {
      if (loaded.isCompleted || value.isLoading) return;
      if (value.hasError) {
        loaded.completeError(value.error!);
      } else if (!offline || value.requireValue.offlineStatus != null) {
        loaded.complete();
      }
    });
    await loaded.future;
    return container.read(provider.notifier);
  }

  test(
      'manual save retries only missing images and reopens offline without requests',
      () async {
    await db.customStatement(
        'UPDATE feed_items SET image_url = ? WHERE id = 1', [cover]);
    final controller = await open(1);
    images.failUrl = cover;
    final saving = controller.saveOffline();
    expect(controller.saveOffline(), same(saving));
    expect(await saving, OfflineStatus.missingImages);
    expect(controller.state.requireValue.offlineStatus,
        OfflineStatus.missingImages);
    expect(images.downloads, [cover, image]);
    expect(await cachedArticle(item), contains('src="$image"'));
    expect(controller.state.requireValue.displayContent, 'Original');
    images.failUrl = null;
    expect(await controller.saveOffline(), OfflineStatus.available);
    expect(images.downloads, [cover, image, cover]);
    network = 'none';
    final reopened = await open(1, offline: true);
    expect(reopened.state.requireValue.isReaderView, isTrue);
    expect(reopened.state.requireValue.readerContent, contains('Saved /1'));
    expect(reopened.state.requireValue.offlineStatus, OfflineStatus.available);
    images.cached.remove(image);
    await reopened.reload();
    expect(
        reopened.state.requireValue.offlineStatus, OfflineStatus.missingImages);
    expect(await reopened.saveOffline(), OfflineStatus.available);
    expect(images.downloads, [cover, image, cover, image]);
    expect(requests, ['/1']);
  });

  test('quota eviction cannot report a complete image set', () async {
    final controller = await open(1);
    await container.read(settingsProvider.notifier).setMaxCacheSizeMB(64);
    images.evictUrl = image;
    expect(await controller.saveOffline(), OfflineStatus.missingImages);
    expect(images.limits, [64 * 1024 * 1024]);
    expect(images.cached, isEmpty);
    expect(await cachedArticle(item), contains('Saved /1'));
  });

  test('disabling image caching still saves text and skips image downloads',
      () async {
    final controller = await open(1);
    await container.read(settingsProvider.notifier).toggleCacheImages();
    expect(await controller.saveOffline(), OfflineStatus.imagesDisabled);
    expect(images.downloads, isEmpty);
    expect(images.limits, isEmpty);
    expect(await cachedArticle(item), contains('Saved /1'));
    expect((await open(1, offline: true)).state.requireValue.offlineStatus,
        OfflineStatus.imagesDisabled);
  });

  test('manual save rejects another account and an in-flight account switch',
      () async {
    await expectLater((await open(5)).saveOffline(), throwsStateError);
    expect(requests, isEmpty);
    final controller = await open(1);
    beforeResponse =
        () => container.read(accountSwitchProvider.notifier).switchAccount(7);
    await expectLater(controller.saveOffline(), throwsStateError);
    expect(requests, ['/1']);
    expect(images.downloads, isEmpty);
    expect(await cachedArticle(item), isNull);
  });

  test('body and image keys use article identity and safe absolute URLs',
      () async {
    const raw = '<img src="/a.jpg"><img src="//example.com/a.jpg">'
        '<img src="https://user:pass@example.com/secret">'
        '<img src="file:///local"><img src="ftp://example.com/file">';
    final body = await cacheArticleBody(item, raw);
    expect(articleImageUrls(item, body!), {image});
    expect(
        await cachedArticle(item.copyWith(accountId: const Value(7))), isNull);
    expect(await cachedArticle(item.copyWith(url: 'https://other.example/')),
        isNull);
    await db.customStatement('DELETE FROM feed_items WHERE id=1');
    expect(await cacheArticleBody(item, raw), isNull);
    expect(await db.customSelect('SELECT * FROM article_cache').get(), isEmpty);
  });
}
