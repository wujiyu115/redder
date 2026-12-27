import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:reeder/data/services/json_feed_auto_publish_service.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/repositories/sync_repository.dart';
import 'package:reeder/data/services/auth/auth_service.dart';
import 'package:reeder/data/services/sync/feedbin_sync_service.dart';
import 'package:reeder/data/services/sync/local_sync_service.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import 'package:reeder/data/services/sync/sync_queue.dart';
import 'package:reeder/data/services/sync/sync_service_registry.dart';
import 'package:reeder/shared/providers/sync_provider.dart';

class _MemoryAuthService extends AuthService {
  final _credentials = <int, SyncCredentials>{};

  @override
  Future<SyncCredentials?> getCredentials(int accountId) async =>
      _credentials[accountId];

  @override
  Future<void> saveCredentials(
      int accountId, SyncCredentials credentials) async {
    _credentials[accountId] = credentials;
  }
}

class _FeedbinSession extends Fake implements FeedbinSyncService {
  late String username;

  @override
  SyncServiceType get serviceType => SyncServiceType.feedbin;

  @override
  String get serviceName => 'Feedbin';

  @override
  Future<bool> authenticate(SyncCredentials credentials) async {
    username = credentials.username!;
    return credentials.password != null;
  }

  @override
  bool matchesLogin(String? username) => this.username == username;

  @override
  Future<List<SyncFolder>> getFolders() async => [];

  @override
  Future<List<SyncFeed>> getFeeds() async => [
        SyncFeed(
            remoteId: username,
            title: username,
            feedUrl: 'https://$username.test/feed'),
      ];

  @override
  Future<FeedbinSyncArticles> getSyncArticles({DateTime? since}) async {
    final id = username == 'alice' ? '1' : '2';
    return (
      articles: [
        SyncArticle(
            remoteId: id,
            feedRemoteId: username,
            title: id,
            url: 'https://$username.test/$id',
            publishedAt: DateTime(2026),
            isRead: false,
            isStarred: true),
      ],
      unread: {id},
      starred: {id},
    );
  }
}

class _ReaderSession extends LocalSyncService {
  String? username;

  @override
  SyncServiceType get serviceType => SyncServiceType.reader;

  @override
  Future<bool> authenticate(SyncCredentials credentials) async {
    username = credentials.username;
    return username != null;
  }

  @override
  Future<SyncResult> fullSync() async => SyncResult.empty();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  setUp(AppDatabase.initializeForTesting);
  tearDown(AppDatabase.shutdown);

  test('Feedbin keeps articles and pending uploads with the original login',
      () async {
    final auth = _MemoryAuthService();
    final repo = SyncRepository(authService: auth);
    var attempts = 0;
    final registry = SyncServiceRegistry()
      ..registerFactory(SyncServiceType.feedbin, () {
        attempts++;
        return _FeedbinSession();
      });
    final container = ProviderContainer(overrides: [
      authServiceProvider.overrideWithValue(auth),
      syncRepositoryProvider.overrideWithValue(repo),
      syncServiceRegistryProvider.overrideWithValue(registry),
    ]);
    addTearDown(container.dispose);
    final accounts = container.read(syncAccountsProvider.notifier);
    final engine = container.read(syncEngineProvider);
    final local = container.read(syncLocalDataSourceProvider);
    const alice = SyncCredentials(
        serviceType: SyncServiceType.feedbin,
        username: 'alice',
        password: 'saved');
    const bob = SyncCredentials(
        serviceType: SyncServiceType.feedbin,
        username: 'bob',
        password: 'other');
    final id =
        await repo.addAccount(SyncServiceType.feedbin, username: 'alice');
    await repo.setActiveAccount(id);
    await expectLater(accounts.updateAccount(id, bob), throwsStateError);
    await auth.saveCredentials(id, alice);
    const replacement = SyncCredentials(
        serviceType: SyncServiceType.feedbin,
        username: 'alice',
        password: 'replacement');
    await accounts.updateAccount(id, replacement, username: 'alice');
    await engine.runExclusive(() async {});
    expect(await auth.getCredentials(id), same(replacement));
    final session = registry.activeService;
    final before = await local.getActiveAccount();
    expect(before!.lastSyncAt, isNotNull);
    final db = AppDatabase.instance;
    final article = await db.select(db.feedItems).getSingle();
    expect((article.isRead, article.isStarred), (false, true));
    await container
        .read(syncQueueProvider)
        .enqueue(id, SyncQueueAction.star, ['1']);
    final pending = await local.getAllQueueItems(id);
    expect(pending, hasLength(1));

    await expectLater(
        accounts.updateAccount(id, bob, username: 'bob'), throwsStateError);
    await expectLater(accounts.updateAccount(id, bob), throwsStateError);
    await expectLater(
        accounts.updateAccount(id, alice, username: 'bob'), throwsStateError);
    await expectLater(
        accounts.updateAccount(
            id,
            const SyncCredentials(
              serviceType: SyncServiceType.reader,
              username: 'alice',
              password: 'replacement',
            )),
        throwsStateError);
    expect(attempts, 1);
    expect(registry.activeService, same(session));
    expect(await auth.getCredentials(id), same(replacement));
    expect(await local.getActiveAccount(), before);

    await expectLater(
        accounts.addAccount(SyncServiceType.feedbin, bob, username: 'alice'),
        throwsStateError);
    await accounts.addAccount(SyncServiceType.feedbin, bob);
    await engine.runExclusive(() async {});
    final added = (await local.getActiveAccount())!;
    expect(added.username, 'bob');
    expect(added.id, isNot(id));
    expect(await local.getLocalId(added.id, 'article', '2'), isNotNull);
    expect(await local.getLocalId(id, 'article', '2'), isNull);
    expect(await local.getLocalId(id, 'article', '1'), article.id);
    expect(
        await (db.select(db.feedItems)..where((t) => t.accountId.equals(id)))
            .getSingle(),
        article);
    expect(await local.getAllQueueItems(id), pending);
  });

  test('only the same server and login can reuse a saved password', () async {
    final auth = _MemoryAuthService();
    final repo = SyncRepository(authService: auth);
    var attempts = 0;
    final registry = SyncServiceRegistry()
      ..registerFactory(SyncServiceType.reader, () {
        attempts++;
        return _ReaderSession();
      });
    final container = ProviderContainer(overrides: [
      authServiceProvider.overrideWithValue(auth),
      syncRepositoryProvider.overrideWithValue(repo),
      syncServiceRegistryProvider.overrideWithValue(registry),
    ]);
    addTearDown(container.dispose);
    const url = 'https://reader.test/api';
    final id = await repo.addAccount(SyncServiceType.reader,
        username: 'alice', serverUrl: url);
    await auth.saveCredentials(
        id,
        const SyncCredentials(
          serviceType: SyncServiceType.reader,
          serverUrl: url,
          username: 'alice',
          password: 'saved',
        ));
    final accounts = container.read(syncAccountsProvider.notifier);
    Future<void> edit(String server, String user, [String? password]) =>
        accounts.updateAccount(
            id,
            SyncCredentials(
              serviceType: SyncServiceType.reader,
              serverUrl: server,
              username: user,
              password: password,
            ),
            serverUrl: server,
            username: user);
    await expectLater(
        edit('https://other.test/api', 'alice'), throwsStateError);
    await expectLater(edit('$url/other', 'alice'), throwsStateError);
    await expectLater(edit(url, 'bob'), throwsStateError);
    expect(attempts, 0);
    const storage = FlutterSecureStorage();
    final publication =
        '${JsonFeedAutoPublishService.keyPrefix}.account-$id.test';
    await storage.write(key: publication, value: 'opted-in');
    await edit(url, 'alice');
    await container.read(syncEngineProvider).runExclusive(() async {});
    expect((await auth.getCredentials(id))!.password, 'saved');
    expect(await storage.read(key: publication), 'opted-in');
    await edit('https://other.test/api', 'bob', 'replacement');
    expect(await storage.read(key: publication), isNull);
    await container.read(syncEngineProvider).runExclusive(() async {});
    expect((await auth.getCredentials(id))!.password, 'replacement');
  });

  test(
      'switching Reader accounts and editing an inactive account isolate sessions',
      () async {
    final auth = _MemoryAuthService();
    final repo = SyncRepository(authService: auth);
    final registry = SyncServiceRegistry()
      ..registerFactory(SyncServiceType.reader, _ReaderSession.new);
    final container = ProviderContainer(overrides: [
      authServiceProvider.overrideWithValue(auth),
      syncRepositoryProvider.overrideWithValue(repo),
      syncServiceRegistryProvider.overrideWithValue(registry),
    ]);
    addTearDown(container.dispose);

    Future<int> createAccount(String name) async {
      final id = await repo.addAccount(SyncServiceType.reader, username: name);
      await auth.saveCredentials(
        id,
        SyncCredentials(serviceType: SyncServiceType.reader, username: name),
      );
      return id;
    }

    final first = await createAccount('first');
    final second = await createAccount('second');
    final accounts = container.read(syncAccountsProvider.notifier);

    await accounts.setActiveAccount(first);
    final firstSession = registry.activeService! as _ReaderSession;
    await expectLater(
      accounts.addAccount(SyncServiceType.reader,
          const SyncCredentials(serviceType: SyncServiceType.reader)),
      throwsStateError,
    );
    expect(registry.activeService, same(firstSession));
    expect(container.read(syncAccountsProvider).requireValue, hasLength(2));
    expect((await repo.getActiveAccount())?.id, first);
    expect(auth._credentials.keys, unorderedEquals([first, second]));
    await accounts.setActiveAccount(second);
    final secondSession = registry.activeService! as _ReaderSession;
    expect(firstSession.username, 'first');
    expect(secondSession.username, 'second');
    expect(secondSession, isNot(same(firstSession)));

    await accounts.updateAccount(
      first,
      const SyncCredentials(
          serviceType: SyncServiceType.reader, username: 'updated'),
    );
    final engine = container.read(syncEngineProvider);
    await engine.runExclusive(() async {});
    expect((await repo.getAccountById(first))?.lastSyncAt, isNotNull);
    expect((await repo.getActiveAccount())?.lastSyncAt, isNull);
    expect(registry.activeService, same(secondSession));
    expect(secondSession.username, 'second');
    expect((await repo.getActiveAccount())?.id, second);
    await expectLater(container.read(syncBridgeProvider).refreshAccount(first),
        throwsStateError);
    expect((await repo.getActiveAccount())?.lastSyncAt, isNull);
    expect(engine.statusAccountId, first);
    expect(engine.currentStatus, SyncStatus.error);
  });
}
