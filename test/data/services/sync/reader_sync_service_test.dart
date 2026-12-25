import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/datasources/local/article_local_ds.dart';
import 'package:reeder/data/datasources/local/feed_local_ds.dart';
import 'package:reeder/data/datasources/local/sync_local_ds.dart';
import 'package:reeder/data/models/feed_item.dart';
import 'package:reeder/data/services/article_retention.dart';
import 'package:reeder/data/services/sync/reader_sync_service.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import 'package:reeder/data/services/sync/sync_queue.dart';

class _Reader extends ReaderSyncService {
  _Reader({super.onProgress});
  List<SyncFeed> feeds = [];
  List<SyncArticle> articles = [];
  List<String> unread = [];
  List<String> starred = [];
  List<SyncFolder> folders = const [
    SyncFolder(remoteId: 'a', name: 'Folder A'),
    SyncFolder(remoteId: 'b', name: 'Folder B'),
  ];
  bool foldersUnavailable = false;
  DateTime? lastSince;
  bool articlesUnavailable = false;

  @override
  Future<List<SyncFeed>> getFeeds() async => feeds;

  @override
  Future<List<SyncFolder>> getFolders() async {
    if (foldersUnavailable) throw StateError('Folder list unavailable');
    return folders;
  }

  @override
  Future<List<SyncArticle>> getArticles({DateTime? since, int? limit}) async {
    lastSince = since;
    if (articlesUnavailable) throw StateError('Articles unavailable');
    return articles;
  }

  final batches = <List<String>>[];
  int inFlight = 0;
  int peak = 0;
  String? failPage;

  @override
  Future<List<SyncArticle>> getArticlesByIds(List<String> ids) async {
    batches.add(ids);
    inFlight++;
    if (inFlight > peak) peak = inFlight;
    await Future<void>.delayed(Duration.zero);
    inFlight--;
    if (ids.first == failPage) throw StateError('Unavailable page');
    return [
      for (final id in ids)
        SyncArticle(
          remoteId:
              'tag:google.com,2005:reader/item/${int.parse(id).toRadixString(16).padLeft(16, '0')}',
          feedRemoteId: '55',
          title: 'Old $id',
          url: 'https://example.org/$id',
          isRead: !unread.contains(id),
          isStarred: starred.contains(id),
          publishedAt: DateTime(2020),
        )
    ];
  }

  bool invalidState = false;

  @override
  Future<List<String>> getUnreadArticleIds() async {
    if (invalidState) throw const FormatException('Duplicate Reader item ID');
    return unread;
  }

  @override
  Future<List<String>> getStarredArticleIds() async => starred;
}

void main() {
  setUp(AppDatabase.initializeForTesting);
  tearDown(AppDatabase.shutdown);

  test('empty and renamed Reader categories notify the UI without feed changes',
      () async {
    final reader = _Reader()..bindAccount(1);
    final db = AppDatabase.instance;
    final first = await reader.fullSync();
    expect(first.hasChanges, isTrue);
    expect((await reader.incrementalSync()).hasChanges, isFalse);
    reader.folders = const [
      SyncFolder(remoteId: 'folder/News/Tech', name: 'News/Tech')
    ];
    final changed = await reader.incrementalSync();
    expect(changed.errors, isEmpty);
    expect(changed.hasChanges, isTrue);
    expect((await db.select(db.folders).getSingle()).name, 'News/Tech');
    expect(
        (await SyncLocalDataSource().getMappings(1, 'folder')).single.remoteId,
        'folder/News/Tech');
    reader.folders = [];
    expect((await reader.fullSync()).hasChanges, isTrue);
    expect(await db.select(db.folders).get(), isEmpty);
  });

  test(
      'incremental refresh recovers old unread and starred items once in batches',
      () async {
    final reader = _Reader()..bindAccount(1);
    reader.feeds = const [
      SyncFeed(
          remoteId: 'feed/55',
          title: 'Podcast',
          feedUrl: 'https://example.org/podcast',
          folderId: 'b')
    ];
    final since = DateTime(2026);
    await reader.incrementalSync(since: since);
    reader.unread = List.generate(200, (i) => '${i + 1}');
    reader.starred = ['1', '201'];
    final result = await reader.incrementalSync(since: since);
    expect(result.errors, isEmpty);
    expect(result.newArticles, 201);
    expect(reader.batches.map((ids) => ids.length), [200, 1]);
    expect(
        (await FeedLocalDataSource().getAll(accountId: 1)).single.unreadCount,
        200);
    final next = await reader.incrementalSync(since: since);
    expect(next.errors, isEmpty);
    expect(next.hasChanges, isFalse);
    expect(reader.batches.length, 2);
  });

  test(
      'Reader rebuild repairs content in place and rolls back failed snapshots',
      () async {
    final db = AppDatabase.instance;
    final local = SyncLocalDataSource();
    final id = await local.upsertAccount(SyncAccountsCompanion.insert(
        serviceType: SyncServiceType.reader.index, createdAt: DateTime.now()));
    await local.setActiveAccount(id);
    final reader = _Reader()..bindAccount(id);
    reader.feeds = const [
      SyncFeed(
          remoteId: 'feed/55',
          title: 'Test',
          feedUrl: 'https://example.org/rss')
    ];
    reader.unread = ['1'];
    await reader.fullSync();
    final article = await db.select(db.feedItems).getSingle();
    await db.customStatement("UPDATE feed_items SET title='broken'");
    await local.upsertMapping(RemoteIdMappingsCompanion.insert(
        accountId: id, localType: 'article', localId: 999, remoteId: '2'));
    reader.starred = ['1'];
    reader.unread = ['2'];
    reader.failPage = '2';
    await expectLater(reader.rebuild(id), throwsStateError);
    expect((await db.select(db.feedItems).getSingle()).title, 'broken');
    reader.failPage = null;
    await db.customStatement(
        "CREATE TRIGGER fail_rebuild BEFORE UPDATE ON feed_items BEGIN SELECT RAISE(ABORT,'rollback'); END");
    await expectLater(reader.rebuild(id), throwsA(anything));
    expect((await db.select(db.feedItems).getSingle()).title, 'broken');
    await db.customStatement('DROP TRIGGER fail_rebuild');
    await reader.rebuild(id);
    final repaired = await (db.select(db.feedItems)
          ..where((t) => t.id.equals(article.id)))
        .getSingle();
    expect(repaired.title, 'Old 1');
    expect(await local.getMappings(id, 'article'), hasLength(2));
    expect(repaired.isStarred && repaired.isRead, isTrue);
    expect(await db.select(db.feedItems).get(), hasLength(2));
    await SyncQueue(local).enqueue(id, SyncQueueAction.markUnread, ['1']);
    await expectLater(reader.rebuild(id), throwsStateError);
  });

  test('pruned Reader items return only when unread or starred', () async {
    final db = AppDatabase.instance;
    final reader = _Reader()..bindAccount(1);
    reader.feeds = const [
      SyncFeed(
          remoteId: 'feed/55',
          title: 'Test',
          feedUrl: 'https://example.org/rss')
    ];
    reader.articles = await reader.getArticlesByIds(['1']);
    await reader.fullSync();
    await db.customStatement('UPDATE feed_items SET fetched_at=1');
    final queue = SyncQueue(SyncLocalDataSource());
    await queue.enqueue(1, SyncQueueAction.markRead, ['1']);
    expect(await pruneReadArticles(1, 7), 0);
    await db.delete(db.syncQueueItems).go();
    expect(await pruneReadArticles(1, 7), 1);
    expect((await reader.fullSync()).hasErrors, isFalse);
    expect(await db.select(db.feedItems).get(), isEmpty);
    reader.unread = ['1'];
    expect((await reader.fullSync()).hasErrors, isFalse);
    expect((await db.select(db.feedItems).getSingle()).isRead, isFalse);
    expect(
        await db.customSelect('SELECT * FROM pruned_articles').get(), isEmpty);
  });

  test('incomplete state pages cannot replace existing read or star values',
      () async {
    final reader = _Reader()..bindAccount(1);
    reader.feeds = const [
      SyncFeed(
          remoteId: 'feed/55',
          title: 'Test',
          feedUrl: 'https://example.org/rss')
    ];
    reader.unread = ['1'];
    reader.starred = ['1'];
    expect((await reader.fullSync()).newArticles, 1);
    reader.unread = [];
    reader.starred = [];
    reader.articles = await reader.getArticlesByIds(['1']);
    reader.invalidState = true;
    final failed = await reader.incrementalSync();
    expect(failed.errors, contains('sync_state'));
    final db = AppDatabase.instance;
    final item = await db.select(db.feedItems).getSingle();
    expect(item.isRead, isFalse);
    expect(item.isStarred, isTrue);
  });

  test('bulk state pull separates read and starred changes across SQL batches',
      () async {
    final reader = _Reader()..bindAccount(1);
    reader.feeds = const [
      SyncFeed(
          remoteId: 'feed/55',
          title: 'Batch',
          feedUrl: 'https://example.org/feed',
          folderId: 'a')
    ];
    reader.unread = List.generate(1000, (i) => '${i + 1}');
    expect((await reader.fullSync()).newArticles, 1000);
    expect(reader.peak, 2);
    reader.unread = ['1', '2'];
    reader.starred = ['2', '3'];
    final result = await reader.incrementalSync(since: DateTime(2026));
    expect(result.errors, isEmpty);
    expect(result.updatedArticles, 999);
    final db = AppDatabase.instance;
    final rows = await db.select(db.feedItems).get();
    expect(rows.where((r) => !r.isRead).map((r) => r.title),
        unorderedEquals(['Old 1', 'Old 2']));
    expect(rows.where((r) => r.isStarred).map((r) => r.title),
        unorderedEquals(['Old 2', 'Old 3']));
    expect((await reader.incrementalSync()).hasChanges, isFalse);
    reader.unread = [];
    reader.starred = [];
    final cleared = await reader.incrementalSync();
    expect(cleared.errors, isEmpty);
    expect(cleared.updatedArticles, 3);
    expect(
        (await db.select(db.feedItems).get())
            .every((r) => r.isRead && !r.isStarred),
        isTrue);
    reader.unread = List.generate(1000, (i) => '${i + 1}');
    expect((await reader.incrementalSync()).updatedArticles, 1000);
    expect(reader.batches.expand((batch) => batch), hasLength(1000));
  });

  test('a failed prefetch keeps committed pages and retries only missing IDs',
      () async {
    final progress = <(int, int, int)>[];
    final reader = _Reader(onProgress: (id, count, total) {
      progress.add((id, count, total));
    })
      ..bindAccount(1);
    reader.feeds = const [
      SyncFeed(
          remoteId: 'feed/55',
          title: 'Retry',
          feedUrl: 'https://example.org/retry')
    ];
    reader.unread = List.generate(801, (i) => '${i + 1}');
    reader.failPage = '601';
    final failed = await reader.fullSync();
    expect(failed.errors, contains('sync_state'));
    expect(failed.newArticles, 400);
    expect(progress, [(1, 0, 801), (1, 200, 801), (1, 400, 801), (1, 0, 0)]);
    progress.clear();
    expect(reader.inFlight, 0);
    reader.batches.clear();
    reader.failPage = null;
    final retry = await reader.incrementalSync();
    expect(retry.errors, isEmpty);
    expect(retry.newArticles, 401);
    expect(progress,
        [(1, 0, 401), (1, 200, 401), (1, 400, 401), (1, 401, 401), (1, 0, 0)]);
    expect(reader.batches.expand((batch) => batch), reader.unread.skip(400));
    expect(
        (await FeedLocalDataSource().getAll(accountId: 1)).single.unreadCount,
        801);
  });

  test(
      'large HTML estimates follow new rows after deduplication and skip media',
      () async {
    final reader = _Reader()..bindAccount(1);
    reader.feeds = const [
      SyncFeed(
          remoteId: 'feed/55',
          title: 'Long',
          feedUrl: 'https://example.org/rss')
    ];
    SyncArticle item(int id, String body, {String? audio}) => SyncArticle(
        remoteId: '$id',
        feedRemoteId: '55',
        title: 'Entry $id',
        url: 'https://example.org/$id',
        content: body,
        audioUrl: audio,
        isRead: false,
        isStarred: false,
        publishedAt: DateTime(2026));
    final body = '<p>中文 text</p><script>hidden</script>' * 600;
    reader.articles = [
      item(1, body),
      item(1, 'duplicate'),
      item(2, body, audio: 'https://example.org/audio.mp3'),
      item(3, 'single')
    ];
    reader.unread = ['1', '2', '3'];
    final result = await reader.fullSync();
    expect(result.errors, isEmpty);
    final db = AppDatabase.instance;
    final rows = await db.select(db.feedItems).get();
    expect(rows.map((r) => r.wordCount), [1800, 0, 1]);
    expect(rows.map((r) => r.readingTimeMinutes), [9, null, null]);
    expect((await reader.incrementalSync()).newArticles, 0);
  });

  test(
      'existing Reader accounts repair media on the first successful refresh only',
      () async {
    final now = DateTime(2026);
    final reader = _Reader()..bindAccount(1);
    reader.feeds = const [
      SyncFeed(
          remoteId: 'feed/55',
          title: 'Media',
          feedUrl: 'https://example.org/rss')
    ];
    SyncArticle item(int id, {String? audio, String? video}) => SyncArticle(
        remoteId: '$id',
        feedRemoteId: '55',
        title: 'Entry $id',
        url: 'https://example.org/$id',
        isRead: false,
        isStarred: false,
        publishedAt: now,
        audioUrl: audio,
        videoUrl: video);
    reader.unread = ['1', '2'];
    reader.articles = [item(1), item(2)];
    await reader.fullSync();
    final db = AppDatabase.instance;
    final original = await db.select(db.feedItems).get();
    await SyncLocalDataSource().upsertAccount(SyncAccountsCompanion.insert(
        serviceType: SyncServiceType.reader.index, createdAt: now));
    reader.articles = [
      item(1, audio: 'https://example.org/a.mp3'),
      item(2, video: 'https://example.org/v.mp4')
    ];
    final result = await reader.incrementalSync(since: now);
    expect(result.updatedArticles, 2);
    expect(reader.lastSince, isNull);
    final rows = await db.select(db.feedItems).get();
    expect(rows.map((r) => r.id), original.map((r) => r.id));
    expect(
        rows.map((r) => r.contentType), [ContentType.audio, ContentType.video]);
    expect(rows.first.audioUrl, 'https://example.org/a.mp3');
    expect(rows.last.videoUrl, 'https://example.org/v.mp4');
    expect((await reader.incrementalSync(since: now)).hasChanges, isFalse);
    expect(reader.lastSince, now);
  });

  test('pending writes survive stale subscriptions and read states', () async {
    final reader = _Reader()..bindAccount(1);
    final ds = SyncLocalDataSource();
    final queue = SyncQueue(ds);
    reader.feeds = const [
      SyncFeed(
          remoteId: 'feed/2', title: 'Keep', feedUrl: 'https://example.org/b'),
    ];
    reader.articles = [
      SyncArticle(
          remoteId: '42',
          feedRemoteId: '2',
          title: 'Item',
          url: 'https://example.org/item',
          publishedAt: DateTime(2026))
    ];
    expect((await reader.fullSync()).hasErrors, isFalse);
    reader.feeds = [
      ...reader.feeds,
      const SyncFeed(
          remoteId: 'feed/1',
          title: 'Removed',
          feedUrl: 'https://example.org/a')
    ];
    reader.unread = ['42'];
    await queue.enqueue(1, SyncQueueAction.removeFeed, ['feed/1']);
    await queue.enqueue(1, SyncQueueAction.markRead, ['42']);
    final result = await reader.incrementalSync();
    expect(result.errors.keys, ['pending']);
    expect(await FeedLocalDataSource().count(accountId: 1), 1);
    expect((await ArticleLocalDataSource().getAll(accountId: 1)).single.isRead,
        isTrue);
  });

  test('Reader refresh reconciles feeds and articles under the active account',
      () async {
    const primary = 1;
    const other = 2;
    const feedUrl = 'https://example.com/feed';
    const articleUrl = 'https://example.com/story';
    const removedUrl = 'https://example.com/removed';
    final now = DateTime.utc(2026, 1, 1);
    final reader = _Reader()..bindAccount(primary);
    final feedDs = FeedLocalDataSource();
    final articleDs = ArticleLocalDataSource();
    final syncDs = SyncLocalDataSource();
    for (final accountId in [primary, other]) {
      final insertedId =
          await syncDs.upsertAccount(SyncAccountsCompanion.insert(
        serviceType: SyncServiceType.reader.index,
        createdAt: now,
      ));
      expect(insertedId, accountId);
    }

    final otherFeedId = await feedDs.upsert(
      FeedsCompanion.insert(
          title: 'Other account',
          feedUrl: feedUrl,
          createdAt: now,
          updatedAt: now),
      accountId: other,
    );
    await articleDs.upsert(
      FeedItemsCompanion.insert(
        feedId: otherFeedId,
        title: 'Other account story',
        url: articleUrl,
        publishedAt: now,
        fetchedAt: now,
        createdAt: now,
      ),
      accountId: other,
    );

    reader.feeds = const [
      SyncFeed(
          remoteId: 'feed/1',
          title: 'Original',
          feedUrl: feedUrl,
          folderId: 'a'),
      SyncFeed(remoteId: 'feed/2', title: 'Will remove', feedUrl: removedUrl),
    ];
    final content = '<p>${'Original body ' * 1500}</p>'
        '<img src="https://example.com/1.jpg">'
        '<img src="https://example.com/2.jpg">';
    reader.articles = [
      SyncArticle(
          remoteId: '1',
          feedRemoteId: '1',
          title: 'First',
          url: articleUrl,
          content: content,
          publishedAt: now),
      SyncArticle(
          remoteId: '2',
          feedRemoteId: '2',
          title: 'Duplicate link',
          url: articleUrl,
          publishedAt: now),
    ];
    reader.unread = ['1', '2'];
    final first = await reader.fullSync();
    expect(first.errors, isEmpty);
    expect(first.newFeeds, 2);
    expect(first.newArticles, 2);
    final copies = await articleDs.getAll(accountId: primary);
    expect(copies.map((row) => row.feedId).toSet(), hasLength(2));
    final second = copies.singleWhere((row) => row.title == 'Duplicate link');
    expect(await syncDs.getRemoteId(primary, 'article', second.id), '2');
    final feed = (await feedDs.getByUrl(feedUrl, accountId: primary))!;
    final item = (await articleDs.getByUrl(articleUrl, accountId: primary))!;
    expect(item.imageUrls,
        '["https://example.com/1.jpg","https://example.com/2.jpg"]');
    expect(feed.unreadCount, 1);
    expect(item.feedId, feed.id);
    expect(await syncDs.getRemoteId(primary, 'article', item.id), '1');

    reader.feeds = const [
      SyncFeed(
          remoteId: 'feed/1', title: 'Moved', feedUrl: feedUrl, folderId: 'b'),
      SyncFeed(
          remoteId: 'feed/3',
          title: 'Added',
          feedUrl: 'https://example.com/new'),
    ];
    final oldMapping = (await syncDs.getMappings(primary, 'article'))
        .singleWhere((m) => m.localId == item.id);
    await syncDs.deleteMapping(oldMapping.id);
    reader.unread = [];
    reader.starred = ['1'];
    final incremental = await reader.incrementalSync(since: now);
    expect(incremental.errors, isEmpty);
    expect(incremental.newFeeds, 1);
    expect(incremental.updatedFeeds, 1);
    expect(incremental.removedFeeds, 1);
    final moved = (await feedDs.getByUrl(feedUrl, accountId: primary))!;
    final updated = (await articleDs.getById(item.id, accountId: primary))!;
    expect(moved.id, feed.id);
    expect(moved.title, 'Moved');
    expect(moved.folderId, await syncDs.getLocalId(primary, 'folder', 'b'));
    expect(moved.unreadCount, 0);
    expect(updated.isRead, isTrue);
    expect(updated.isStarred, isTrue);
    expect(updated.content, content);
    expect(updated.readingTimeMinutes, 15);
    expect(await syncDs.getRemoteId(primary, 'article', item.id), '1');
    expect(await syncDs.getRemoteId(primary, 'article', second.id), isNull);
    expect(await articleDs.getById(second.id, accountId: primary), isNull);
    expect(await feedDs.getByUrl(removedUrl, accountId: primary), isNull);
    expect((await feedDs.getByUrl(feedUrl, accountId: other))!.title,
        'Other account');
    expect((await articleDs.getByUrl(articleUrl, accountId: other))!.isStarred,
        isFalse);

    reader.feeds = [];
    reader.foldersUnavailable = true;
    final failed = await reader.incrementalSync(since: now);
    expect(failed.hasErrors, isTrue);
    expect(await feedDs.count(accountId: primary), 2);

    reader.foldersUnavailable = false;
    reader.articlesUnavailable = true;
    final partial = await reader.incrementalSync(since: now);
    expect(partial.hasErrors, isTrue);
    expect(partial.hasChanges, isTrue);
    expect(partial.removedFeeds, 2);
    expect(await feedDs.count(accountId: primary), 0);
    expect(await feedDs.count(accountId: other), 1);
  });
}
