import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/datasources/local/sync_local_ds.dart';
import 'package:reeder/data/services/sync/account_repair.dart';
import 'package:reeder/data/services/sync/feedbin_sync_service.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import 'package:reeder/data/services/sync/sync_queue.dart';

class _Feedbin extends Fake implements FeedbinSyncService {
  String title = 'Source';
  String folder = 'News';
  List<String> window = ['1', '2', '3'];
  Set<String> unread = {'1', '3'};
  Set<String> starred = {'1'};
  final requests = <DateTime?>[];
  Future<void> Function()? onRead;

  @override
  Future<List<SyncFolder>> getFolders() async => const [
        SyncFolder(remoteId: 'News', name: 'News'),
        SyncFolder(remoteId: 'Tech', name: 'Tech'),
      ];

  @override
  Future<List<SyncFeed>> getFeeds() async => [
        SyncFeed(
            remoteId: '48',
            title: title,
            feedUrl: 'https://e.org/rss',
            folderId: folder),
      ];

  @override
  Future<FeedbinSyncArticles> getSyncArticles({DateTime? since}) async {
    requests.add(since);
    await onRead?.call();
    return (
      articles: [
        for (final id in window)
          SyncArticle(
              remoteId: id,
              feedRemoteId: '48',
              title: 'Article $id',
              url: 'https://e.org/$id',
              publishedAt: DateTime(2025),
              isRead: !unread.contains(id),
              isStarred: starred.contains(id)),
      ],
      unread: unread,
      starred: starred,
    );
  }
}

void main() {
  late AppDatabase db;
  late _Feedbin service;
  late SyncAccount account;
  final local = SyncLocalDataSource();
  final queue = SyncQueue(local);
  final since = DateTime(2026);

  Future<SyncAccount> createAccount() async {
    final id = await local.upsertAccount(SyncAccountsCompanion.insert(
        serviceType: SyncServiceType.feedbin.index, createdAt: since));
    await local.setActiveAccount(id);
    return (await local.getActiveAccount())!;
  }

  Future<SyncResult> refresh([DateTime? since]) =>
      syncFeedbinAccount(account, local, service, since);

  Future<Folder> folder(String name) => (db.select(db.folders)
        ..where((f) => f.accountId.equals(account.id))
        ..where((f) => f.name.equals(name)))
      .getSingle();

  Future<(bool, bool)> state(String remoteId) async {
    final id = await local.getLocalId(account.id, 'article', remoteId);
    final item = await (db.select(db.feedItems)..where((a) => a.id.equals(id!)))
        .getSingle();
    return (item.isRead, item.isStarred);
  }

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    service = _Feedbin();
    account = await createAccount();
  });
  tearDown(AppDatabase.shutdown);

  test('first Feedbin refresh creates mappings, article state and counts',
      () async {
    final result = await refresh();
    expect(service.requests, [null]);
    expect((result.newFeeds, result.newArticles), (1, 3));
    final feed = await db.select(db.feeds).getSingle();
    final news = await folder('News');
    expect((feed.accountId, feed.title, feed.folderId),
        (account.id, 'Source', news.id));
    expect((feed.totalCount, feed.unreadCount, news.unreadCount), (3, 2, 2));
    expect(await local.getRemoteId(account.id, 'feed', feed.id), '48');
    expect(await local.getRemoteId(account.id, 'folder', news.id), 'News');
    final items = await db.select(db.feedItems).get();
    expect(items, hasLength(3));
    for (final item in items) {
      expect((item.accountId, item.feedId), (account.id, feed.id));
      final remoteId = await local.getRemoteId(account.id, 'article', item.id);
      expect(item.url, 'https://e.org/$remoteId');
    }
    expect(await state('1'), (false, true));
    expect(await state('2'), (true, false));
    expect(await state('3'), (false, false));
  });

  test('an overlapping incremental window adds only the new article once',
      () async {
    await refresh();
    service.window = ['3', '4'];
    service.unread.add('4');
    final added = await refresh(since);
    expect((added.newFeeds, added.newArticles), (0, 1));
    expect(await state('4'), (false, false));
    expect((await folder('News')).unreadCount, 3);
    final mappings = await db.select(db.remoteIdMappings).get();
    final result = await refresh(since);
    expect(service.requests, [null, since, since]);
    expect((result.newFeeds, result.newArticles), (0, 0));
    expect(
        await db.select(db.remoteIdMappings).get(), unorderedEquals(mappings));
    expect(await db.select(db.feedItems).get(), hasLength(4));
    final feed = await db.select(db.feeds).getSingle();
    expect((feed.totalCount, feed.unreadCount), (4, 3));
  });

  test('reconciles read and starred in both directions outside the window',
      () async {
    await refresh();
    service.window = [];
    service.unread = {'2'};
    service.starred = {'2'};
    final result = await refresh(since);
    expect((result.newArticles, result.updatedArticles), (0, 3));
    expect(await state('1'), (true, false));
    expect(await state('2'), (false, true));
    expect(await state('3'), (true, false));
    final feed = await db.select(db.feeds).getSingle();
    expect((feed.totalCount, feed.unreadCount), (3, 1));
    expect((await folder('News')).unreadCount, 1);
  });

  test('moving and renaming a subscription preserves its ID and moves counts',
      () async {
    await refresh();
    final original = await db.select(db.feeds).getSingle();
    service.window = [];
    service.title = 'Renamed';
    service.folder = 'Tech';
    final result = await refresh(since);
    expect((result.newFeeds, result.updatedFeeds), (0, 1));
    final feed = await db.select(db.feeds).getSingle();
    final tech = await folder('Tech');
    expect((feed.id, feed.title, feed.folderId),
        (original.id, 'Renamed', tech.id));
    expect((await folder('News')).unreadCount, 0);
    expect(tech.unreadCount, 2);
  });

  test('identical Feedbin IDs and URLs stay isolated across accounts',
      () async {
    await refresh();
    final other = account.id;
    final original = await db.select(db.feeds).getSingle();
    final articles = await db.select(db.feedItems).get();
    final news = await folder('News');
    await queue.enqueue(other, SyncQueueAction.star, ['1']);
    account = await createAccount();
    service.title = 'Second';
    service.unread = {};
    service.starred = {};
    final result = await refresh();
    expect((result.newFeeds, result.newArticles), (1, 3));
    expect(await state('1'), (true, false));
    expect((await folder('News')).unreadCount, 0);
    final feed = await (db.select(db.feeds)
          ..where((f) => f.accountId.equals(account.id)))
        .getSingle();
    expect((feed.title, feed.totalCount, feed.unreadCount), ('Second', 3, 0));
    expect(await db.select(db.feeds).get(), contains(original));
    expect(await db.select(db.folders).get(), contains(news));
    expect(await db.select(db.feedItems).get(), containsAll(articles));
    expect(await local.getLocalId(other, 'article', '1'),
        articles.singleWhere((item) => item.url == 'https://e.org/1').id);
    expect(await local.getAllQueueItems(other), hasLength(1));
  });

  test(
      'pending Feedbin actions prevent remote state from overwriting local data',
      () async {
    await refresh();
    await queue.enqueue(account.id, SyncQueueAction.star, ['1']);
    final pending = await local.getAllQueueItems(account.id);
    final articles = await db.select(db.feedItems).get();
    final feed = await db.select(db.feeds).getSingle();
    service.title = 'Remote rename';
    service.starred = {};
    service.window = ['4'];
    await expectLater(refresh(since), throwsStateError);
    expect(await local.getAllQueueItems(account.id), pending);
    expect(await db.select(db.feedItems).get(), unorderedEquals(articles));
    expect(await db.select(db.feeds).getSingle(), feed);
  });

  test('a concurrent star does not hide a remote read change', () async {
    await refresh();
    final id = await local.getLocalId(account.id, 'article', '3');
    service.window = [];
    service.unread.remove('3');
    service.onRead = () async {
      await db.customStatement(
          'UPDATE feed_items SET is_starred=1 WHERE id=?', [id]);
    };
    await refresh(since);
    expect(await state('3'), (true, true));
  });

  test('a restored mapping reconciles both flags immediately', () async {
    await refresh();
    final mappings = await local.getMappings(account.id, 'article');
    await local
        .deleteMapping(mappings.singleWhere((m) => m.remoteId == '1').id);
    service.unread.remove('1');
    service.starred.clear();
    final result = await refresh(since);
    expect(result.newArticles, 0);
    expect(await state('1'), (true, false));
  });

  test('resubscription replaces orphan mappings only for this account',
      () async {
    await refresh();
    final old = await local.getLocalId(account.id, 'feed', '48');
    await db.delete(db.feedItems).go();
    await db.delete(db.feeds).go();
    final result = await refresh();
    expect(result.newFeeds, 1);
    expect(result.newArticles, 3);
    expect(await local.getLocalId(account.id, 'feed', '48'), isNot(old));
    expect(await local.getMappings(account.id, 'article'), hasLength(3));
  });

  test('a local action queued during the request blocks reconciliation',
      () async {
    await refresh();
    service.window = [];
    service.starred = {};
    service.onRead =
        () => queue.enqueue(account.id, SyncQueueAction.star, ['1']);
    await expectLater(refresh(since), throwsStateError);
    expect(await state('1'), (false, true));
    expect(await local.getAllQueueItems(account.id), hasLength(1));
  });
}
