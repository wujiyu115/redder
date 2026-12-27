import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/datasources/local/sync_local_ds.dart';
import 'package:reeder/data/services/auth/auth_service.dart';
import 'package:reeder/data/services/sync/feedly_sync_service.dart';
import 'package:reeder/data/services/sync/sync_engine.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import 'package:reeder/data/services/sync/sync_queue.dart';
import 'package:reeder/data/services/sync/sync_service.dart';
import 'package:reeder/data/services/sync/sync_service_registry.dart';

class _Credentials extends Fake implements AuthService {
  final stored = <int, SyncCredentials>{};
  final reads = <int>[];

  @override
  Future<SyncCredentials?> getCredentials(int accountId) async {
    reads.add(accountId);
    return stored[accountId];
  }
}

class _Service extends Fake implements SyncService {
  _Service(this.serviceType);
  @override
  final SyncServiceType serviceType;
  Future<void> Function()? onRead;
  bool authenticated = true;
  String? articleOrigin;
  SyncCredentials? used;

  @override
  Future<bool> authenticate(SyncCredentials credentials) async {
    used = credentials;
    return authenticated;
  }

  @override
  Future<List<SyncFolder>> getFolders() async =>
      const [SyncFolder(remoteId: 'group', name: 'News')];

  @override
  Future<List<SyncFeed>> getFeeds() async => const [
        SyncFeed(
            remoteId: 'feed/48',
            title: 'Source',
            feedUrl: 'https://e.org/rss',
            folderId: 'group')
      ];

  @override
  Future<List<SyncArticle>> getArticles({DateTime? since, int? limit}) async {
    expect(limit, 100);
    expect(since, isNull);
    await onRead?.call();
    return [
      for (final n in [1, 2])
        SyncArticle(
            remoteId: '$n',
            feedRemoteId: articleOrigin ??
                (serviceType == SyncServiceType.freshRss ? '48' : 'feed/48'),
            title: 'Remote $n',
            url: 'https://e.org/$n',
            publishedAt: DateTime(2025),
            isRead: false),
    ];
  }
}

class _Feedly extends Fake implements FeedlySyncService {
  _Feedly(this.source);
  final _Service source;
  @override
  SyncServiceType get serviceType => SyncServiceType.feedly;
  @override
  Future<bool> authenticate(SyncCredentials credentials) =>
      source.authenticate(credentials);
  @override
  Future<List<SyncFolder>> getFolders() => source.getFolders();
  @override
  Future<List<SyncFeed>> getFeeds() => source.getFeeds();
  @override
  Future<List<SyncArticle>> getRepairArticles(int limit) =>
      source.getArticles(limit: limit);
}

void main() {
  late AppDatabase db;
  late SyncEngine engine;
  late _Credentials auth;
  late SyncServiceRegistry registry;
  late _Service service;
  final local = SyncLocalDataSource();
  final queue = SyncQueue(local);
  const feedbin = SyncServiceType.feedbin;
  final now = DateTime(2026);

  Future<int> createAccount(SyncServiceType type) async {
    final id = await local.upsertAccount(SyncAccountsCompanion.insert(
        serviceType: type.index, createdAt: now, lastSyncAt: Value(now)));
    auth.stored[id] =
        SyncCredentials(serviceType: type, accessToken: 'token-$id');
    await local.setActiveAccount(id);
    service = _Service(type);
    registry.registerFactory(type, () {
      if (type == SyncServiceType.feedly) return _Feedly(service);
      return service;
    });
    return id;
  }

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    registry = SyncServiceRegistry();
    auth = _Credentials();
    engine = SyncEngine(
        registry: registry,
        localDataSource: local,
        syncQueue: queue,
        authService: auth);
  });
  tearDown(() async {
    engine.dispose();
    await AppDatabase.shutdown();
  });

  for (final type in [
    feedbin,
    SyncServiceType.freshRss,
    SyncServiceType.inoreader,
    SyncServiceType.feedly
  ]) {
    test(
        '${type.displayName} fills only gaps and preserves local state and attachments',
        () async {
      final id = await createAccount(type);
      final account = await local.getActiveAccount();
      final feed = await db.into(db.feeds).insert(FeedsCompanion.insert(
          accountId: Value(id),
          title: 'Custom',
          feedUrl: 'https://e.org/rss',
          createdAt: now,
          updatedAt: now));
      final item = await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
          accountId: Value(id),
          feedId: feed,
          title: 'Local',
          content: const Value('Saved'),
          url: 'https://e.org/1',
          isRead: const Value(true),
          isStarred: const Value(true),
          publishedAt: now,
          fetchedAt: now,
          createdAt: now));
      final original = await db.select(db.feedItems).getSingle();
      await db.into(db.queuedEpisodes).insert(
          QueuedEpisodesCompanion.insert(articleId: Value(item), sortOrder: 3));
      await db.into(db.readingPositions).insert(
          ReadingPositionsCompanion.insert(
              articleId: Value(item),
              fraction: .7,
              anchorOffset: 1,
              readerView: true,
              updatedMs: 42));
      await db.customStatement('''INSERT INTO excerpts
        (scope,article_id,title,source,url,quote,context,note,reader,saved_ms)
        VALUES(?,?,'','','','','','keep',1,1)''', [id, item]);
      expect(await engine.repairAccount(id, fetchRecent: true), 1);
      expect(await engine.repairAccount(id, fetchRecent: true), 0);
      expect(service.used, same(auth.stored[id]));
      expect(await local.getActiveAccount(), account);
      expect(await local.getRemoteId(id, 'article', item), '1');
      expect(await local.getRemoteId(id, 'feed', feed), 'feed/48');
      expect(await db.select(db.remoteIdMappings).get(), hasLength(4));
      final source = await db.select(db.feeds).getSingle();
      expect((source.title, source.totalCount, source.unreadCount),
          ('Custom', 2, 1));
      expect(await db.select(db.feedItems).get(), contains(original));
      expect((await db.select(db.queuedEpisodes).getSingle()).articleId, item);
      expect((await db.select(db.readingPositions).getSingle()).fraction, .7);
      expect(
          (await db
                  .customSelect(
                      'SELECT note FROM excerpts WHERE article_id = $item')
                  .getSingle())
              .read<String>('note'),
          'keep');
    });
  }

  test('pending changes allow only local counts and never require credentials',
      () async {
    final id = await createAccount(feedbin);
    await engine.repairAccount(id, fetchRecent: true);
    await db.customStatement('UPDATE feeds SET unread_count=9, total_count=0');
    await db.customStatement('UPDATE folders SET unread_count=9');
    await queue.enqueue(id, SyncQueueAction.removeFeed, ['feed/48']);
    final pending = await local.getAllQueueItems(id);
    auth.reads.clear();
    await expectLater(
        engine.repairAccount(id, fetchRecent: true), throwsStateError);
    expect(await engine.repairAccount(id, fetchRecent: false), 0);
    expect(auth.reads, isEmpty);
    expect(await local.getAllQueueItems(id), pending);
    final feed = await db.select(db.feeds).getSingle();
    expect((feed.totalCount, feed.unreadCount), (2, 2));
    expect((await db.select(db.folders).getSingle()).unreadCount, 2);
  });

  test(
      'same service and identical URLs keep separate sessions, counts and mappings',
      () async {
    final other = await createAccount(feedbin);
    await engine.repairAccount(other, fetchRecent: true);
    registry.activateService(service);
    final cached = service;
    await queue.enqueue(other, SyncQueueAction.star, ['1']);
    await db.customStatement('UPDATE feeds SET unread_count=9');
    final id = await createAccount(feedbin);
    await expectLater(
        engine.repairAccount(other, fetchRecent: false), throwsStateError);
    expect(await engine.repairAccount(id, fetchRecent: true), 2);
    expect(cached.used, same(auth.stored[other]));
    expect(registry.activeService, same(cached));
    expect(service.used, same(auth.stored[id]));
    expect(await local.getLocalId(other, 'article', '1'),
        isNot(await local.getLocalId(id, 'article', '1')));
    expect(
        (await db.select(db.feeds).get())
            .singleWhere((f) => f.accountId == other)
            .unreadCount,
        9);
    expect(await local.getAllQueueItems(other), hasLength(1));
  });

  test('rechecks owner and pending actions after network requests', () async {
    final other = await createAccount(feedbin);
    final id = await createAccount(feedbin);
    service.onRead = () => queue.enqueue(id, SyncQueueAction.markRead, ['1']);
    await expectLater(
        engine.repairAccount(id, fetchRecent: true), throwsStateError);
    expect(await local.getAllQueueItems(id), hasLength(1));
    await local.deleteQueueItemsByAccountId(id);
    service.onRead = () => local.setActiveAccount(other);
    await expectLater(
        engine.repairAccount(id, fetchRecent: true), throwsStateError);
    expect((await local.getActiveAccount())?.id, other);
    expect(await db.select(db.feeds).get(), isEmpty);
  });

  test(
      'unknown sources and conflicting mappings roll back without redirecting actions',
      () async {
    final id = await createAccount(feedbin);
    service.articleOrigin = 'feed/unsubscribed';
    await expectLater(
        engine.repairAccount(id, fetchRecent: true), throwsStateError);
    expect(await db.select(db.feeds).get(), isEmpty);
    service.articleOrigin = null;
    await local.upsertMapping(RemoteIdMappingsCompanion.insert(
        accountId: id, localType: 'article', localId: 999, remoteId: '1'));
    await expectLater(
        engine.repairAccount(id, fetchRecent: true), throwsStateError);
    expect(await local.getLocalId(id, 'article', '1'), 999);
    expect(await db.select(db.remoteIdMappings).get(), hasLength(1));
    expect(await db.select(db.feedItems).get(), isEmpty);
    expect(await db.select(db.feeds).get(), isEmpty);
    expect(await db.select(db.folders).get(), isEmpty);
  });

  test('authentication, network and late SQL failures leave no partial results',
      () async {
    final id = await createAccount(SyncServiceType.feedly);
    final account = await local.getActiveAccount();
    service.authenticated = false;
    await expectLater(
        engine.repairAccount(id, fetchRecent: true), throwsStateError);
    service.authenticated = true;
    service.onRead = () async => throw StateError('offline');
    await expectLater(
        engine.repairAccount(id, fetchRecent: true), throwsA(anything));
    service.onRead = null;
    await db.customStatement(
        "CREATE TRIGGER fail_counts BEFORE UPDATE ON folders BEGIN SELECT RAISE(ABORT,'rollback'); END");
    await expectLater(
        engine.repairAccount(id, fetchRecent: true), throwsA(anything));
    expect(engine.currentStatus, SyncStatus.error);
    expect(await local.getActiveAccount(), account);
    expect(await db.select(db.folders).get(), isEmpty);
    expect(await db.select(db.feeds).get(), isEmpty);
    expect(await db.select(db.feedItems).get(), isEmpty);
    expect(await db.select(db.remoteIdMappings).get(), isEmpty);
    await db.customStatement('DROP TRIGGER fail_counts');
    expect(await engine.repairAccount(id, fetchRecent: true), 2);
    expect(engine.currentStatus, SyncStatus.idle);
  });
}
