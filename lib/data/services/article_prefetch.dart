import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:html/parser.dart' as html;

import '../../core/database/app_database.dart';
import '../../core/utils/html_parser.dart';
import '../../features/article_list/article_list_controller.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/providers/settings_provider.dart';
import '../models/feed_item.dart';
import 'storage_cleanup.dart';
import 'image_cache_manager.dart';
import 'reader_view_service.dart';

final prefetchLimitProvider =
    FutureProvider.family<int, int?>((ref, account) async {
  final db = AppDatabase.instance;
  final entry = await (db.select(db.homeEntries)
        ..where(
            (r) => r.scope.equals(account ?? 0) & r.name.like('prefetch:%')))
      .getSingleOrNull();
  return int.tryParse(entry?.name.split(':').last ?? '') ?? 0;
});

Future<void> setPrefetchLimit(int? account, int limit) async {
  final db = AppDatabase.instance;
  await db.transaction(() async {
    await (db.delete(db.homeEntries)
          ..where(
              (r) => r.scope.equals(account ?? 0) & r.name.like('prefetch:%')))
        .go();
    if (limit > 0) {
      await db.into(db.homeEntries).insert(HomeEntriesCompanion.insert(
          scope: account ?? 0, name: 'prefetch:$limit'));
    }
  });
}

Future<String?> cachedArticle(FeedItem item) async {
  final row = await AppDatabase.instance
      .customSelect('''SELECT html FROM article_cache JOIN feed_items ON article_id = feed_items.id
         WHERE article_id = ? AND account_id IS ? AND url = ?''', variables: [
    Variable(item.id),
    Variable<int>(item.accountId),
    Variable(item.url)
  ]).getSingleOrNull();
  return row?.read<String>('html');
}

String? _imageUrl(Uri? base, String src) {
  if (src.trim().isEmpty) return null;
  final uri = Uri.tryParse(src.trim());
  if (uri == null) return null;
  final url = base?.resolveUri(uri) ?? uri;
  if (url.host.isEmpty ||
      url.userInfo.isNotEmpty ||
      !(url.isScheme('http') || url.isScheme('https'))) {
    return null;
  }
  return url.toString();
}

Set<String> articleImageUrls(FeedItem item, String body) {
  final base = Uri.tryParse(item.url);
  return [item.imageUrl, ...HtmlParser.extractImageUrls(body)]
      .whereType<String>()
      .map((src) => _imageUrl(base, src))
      .whereType<String>()
      .toSet();
}

/// A manual save and Wi-Fi prefetch can finish in either order. Both use the
/// winning copy so the cache keys match the HTML the reader will open.
Future<String?> cacheArticleBody(FeedItem item, String raw) async {
  if (raw.trim().isEmpty) return null;
  final base = Uri.tryParse(item.url);
  final document = html.parseFragment(raw);
  for (final image in document.querySelectorAll('img[src]')) {
    final url = _imageUrl(base, image.attributes['src']!);
    if (url != null) image.attributes['src'] = url;
  }
  await AppDatabase.instance.customStatement(
      '''INSERT OR IGNORE INTO article_cache(article_id,html)
         SELECT id,? FROM feed_items WHERE id=? AND account_id IS ? AND url=?''',
      [document.outerHtml, item.id, item.accountId, item.url]);
  return cachedArticle(item);
}

Future<bool> onWifi() async {
  final links = await Connectivity().checkConnectivity();
  return links.contains(ConnectivityResult.wifi) &&
      !links.contains(ConnectivityResult.mobile);
}

final articlePrefetchProvider = FutureProvider<void>((ref) async {
  if (ref.watch(resettingDataProvider)) return;
  final account = ref.watch(activeAccountIdProvider);
  if (account is! AsyncData<int?>) return;
  final limit =
      ref.watch(prefetchLimitProvider(account.value)).asData?.value ?? 0;
  if (limit <= 0) return;
  final settings = ref.watch(settingsProvider.select(
      (s) => (s.asData?.value.cacheImages, s.asData?.value.maxCacheSizeMB)));
  if (settings.$1 == null) return;
  var stopped = false;
  ref.onDispose(() => stopped = true);
  await prefetchArticles(account.value, limit,
      active: () => !stopped,
      wifi: onWifi,
      cacheImage: settings.$1!
          ? (url) async {
              final cache = ReederImageCacheManager.instance;
              if (await cache.getFileFromCache(url) == null &&
                  !stopped &&
                  await onWifi() &&
                  !stopped) {
                await cache.downloadFile(url);
              }
            }
          : null);
  if (!stopped) {
    ref.invalidate(articleListControllerProvider(SmartList.offline.timeline));
  }
  if (!stopped && settings.$1!) {
    await ReederImageCacheManager.instance
        .enforceSizeCap(settings.$2! * 1024 * 1024);
  }
});

Future<void> prefetchArticles(int? account, int limit,
    {required bool Function() active,
    required Future<bool> Function() wifi,
    Future<void> Function(String)? cacheImage}) async {
  if (limit <= 0 || !active() || !await wifi() || !active()) return;
  final db = AppDatabase.instance;
  final ids = await db.customSelect('''SELECT a.id FROM feed_items a
    WHERE a.account_id IS ? AND a.content_type=? AND a.audio_url IS NULL AND a.video_url IS NULL
    AND (a.url LIKE 'https://%' OR a.url LIKE 'http://%')
    ORDER BY a.id IN (SELECT x.item_id FROM tagged_items x JOIN tags t ON x.tag_id=t.id
      WHERE t.is_built_in=1 AND t.name='Later') DESC,
      a.is_starred DESC, EXISTS (SELECT 1 FROM home_entries h WHERE h.scope=? AND h.name='pin:feed_'||a.feed_id) DESC,
      a.published_at DESC, a.id DESC LIMIT ?''', variables: [
    Variable<int>(account),
    Variable(ContentType.article.index),
    Variable(account ?? 0),
    Variable(limit)
  ]).get();
  final reader = ReaderViewService();
  for (final row in ids) {
    if (!active()) return;
    final item = await (db.select(db.feedItems)
          ..where((t) => t.id.equals(row.read<int>('id'))))
        .getSingleOrNull();
    if (item == null || item.accountId != account) continue;
    final uri = Uri.tryParse(item.url);
    if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) continue;
    var body = await cachedArticle(item);
    if (body == null) {
      if (!active() || !await wifi() || !active()) return;
      try {
        final raw =
            await reader.extractContent(item.url, articleTitle: item.title);
        if (!active()) return;
        body = await cacheArticleBody(item, raw);
        if (body == null) continue;
      } catch (_) {
        // The feed copy and its images remain usable after an extraction failure.
      }
    }
    if (cacheImage == null) continue;
    final images =
        articleImageUrls(item, body ?? item.content ?? item.summary ?? '');
    for (final url in images) {
      if (!active() || !await wifi() || !active()) return;
      try {
        await cacheImage(url);
      } catch (_) {
        // A broken image must not prevent subsequent articles from loading.
      }
    }
  }
}
