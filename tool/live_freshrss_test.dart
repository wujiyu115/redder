// Run with flutter test --no-pub tool/live_freshrss_test.dart against a disposable
// local SQLite instance. Set FRESHRSS_ROOT, FRESHRSS_PHP, FRESHRSS_PORT,
// FRESHRSS_USER, FRESHRSS_API_PASSWORD and FRESHRSS_RSS_PORT. Use an empty
// ordinary account, allowlist 127.0.0.1:<RSS port> and set the instance's
// limits.cache_duration, cache_duration_min and cache_duration_max to 1 second.
// This test writes article tags and feed visibility in the disposable SQLite DB.
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/utils/opml_parser.dart';
import 'package:reeder/data/datasources/local/sync_local_ds.dart';
import 'package:reeder/data/datasources/remote/google_reader_api.dart';
import 'package:reeder/data/repositories/article_repository.dart';
import 'package:reeder/data/repositories/feed_repository.dart';
import 'package:reeder/data/services/auth/auth_service.dart';
import 'package:reeder/data/services/sync/freshrss_sync_service.dart';
import 'package:reeder/data/services/sync/sync_bridge.dart';
import 'package:reeder/data/services/sync/sync_engine.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import 'package:reeder/data/services/sync/sync_queue.dart';
import 'package:reeder/data/services/sync/sync_service_registry.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

class _LiveBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

class _Online extends Fake implements Connectivity {
  @override
  Future<List<ConnectivityResult>> checkConnectivity() async =>
      [ConnectivityResult.ethernet];
}

class _Credentials extends Fake implements AuthService {
  _Credentials(this.value);
  final SyncCredentials value;

  @override
  Future<SyncCredentials> getCredentials(int accountId) async => value;
}

void main() {
  _LiveBinding();
  final env = Platform.environment;
  test('FreshRSS live SQLite account round trip', () async {
    final root = env['FRESHRSS_ROOT']!;
    final user = env['FRESHRSS_USER']!;
    final upstream = sqlite.sqlite3.open('$root/data/users/$user/db.sqlite',
        mode: sqlite.OpenMode.readWrite);
    addTearDown(upstream.dispose);
    expect(upstream.select('SELECT id FROM feed'), isEmpty);
    expect(upstream.select('SELECT id FROM entry'), isEmpty);
    expect(upstream.select('SELECT id FROM tag'), isEmpty);
    final server = await HttpServer.bind(
        InternetAddress.loopbackIPv4, int.parse(env['FRESHRSS_RSS_PORT']!));
    addTearDown(() => server.close(force: true));
    final host = 'http://127.0.0.1:${server.port}';
    final url = '$host/${DateTime.now().microsecondsSinceEpoch}.xml';
    var count = 1;
    server.listen((request) async {
      request.response.headers.contentType =
          ContentType('application', 'rss+xml');
      request.response.write('<rss version="2.0"><channel><title>Live</title>'
          '<link>$host/</link><description>Live test</description>');
      for (var i = count; i > 0; i--) {
        request.response.write(
            '<item><guid>$host/$i</guid><link>$host/$i</link>'
            '<title>Article $i</title><description>Body $i</description></item>');
      }
      request.response.write('</channel></rss>');
      await request.response.close();
    });
    await AppDatabase.initializeForTesting();
    addTearDown(AppDatabase.shutdown);
    final db = AppDatabase.instance;
    const type = SyncServiceType.freshRss;
    final local = SyncLocalDataSource();
    final id = await local.upsertAccount(SyncAccountsCompanion.insert(
        serviceType: type.index, createdAt: DateTime.now()));
    await local.setActiveAccount(id);
    final queue = SyncQueue(local);
    final registry = SyncServiceRegistry()
      ..registerFactory(type, FreshRssSyncService.new);
    final credentials = SyncCredentials(
        serviceType: type,
        serverUrl: 'http://127.0.0.1:${int.parse(env['FRESHRSS_PORT']!)}',
        username: user,
        password: env['FRESHRSS_API_PASSWORD']!);
    final engine = SyncEngine(
        registry: registry,
        localDataSource: local,
        syncQueue: queue,
        connectivity: _Online(),
        authService: _Credentials(credentials));
    addTearDown(engine.dispose);
    final bridge = SyncBridge(
        feedRepo: FeedRepository(),
        articleRepo: ArticleRepository(),
        syncLocalDs: local,
        syncEngine: engine,
        registry: registry,
        syncQueue: queue);
    expect(await engine.ensureActiveService(), isTrue);
    final service = registry.activeService! as FreshRssSyncService;
    expect(service.serviceType, type);
    expect(await service.validateCredentials(), isTrue);
    expect(await service.getFeeds(), isEmpty);

    final opml = OpmlParser.flatten(OpmlParser.parse(
        '<opml version="2.0"><body>'
        '<outline text="News"><outline type="rss" text="Live" xmlUrl="$url"/>'
        '</outline></body></opml>'));
    expect(
        await bridge.importOpmlWithSync(opml,
            accountId: id, isCurrent: () => true),
        1);
    expect(
        await bridge.importOpmlWithSync(opml,
            accountId: id, isCurrent: () => true),
        0);
    final remote = (await service.getFeeds()).single;
    final feed = upstream.select('SELECT id, url FROM feed').single;
    expect(feed['url'], url);
    expect(remote.remoteId, 'feed/${feed['id']}');
    expect((await bridge.refreshAccount(id)).newArticles, 1);
    final item = await db.select(db.feedItems).getSingle();
    final source = await db.select(db.feeds).getSingle();
    expect(item.accountId, id);
    expect(item.title, 'Article 1');
    expect(item.feedId, source.id);
    final first = (await service.getArticles()).single;
    final entry = upstream.select('SELECT id, id_feed FROM entry').single;
    final hex = (entry['id'] as int).toRadixString(16).padLeft(16, '0');
    expect(first.remoteId, 'tag:google.com,2005:reader/item/$hex');
    expect(await local.getRemoteId(id, 'article', item.id), first.remoteId);
    expect(await local.getRemoteId(id, 'feed', source.id), remote.remoteId);
    expect(entry['id_feed'], feed['id']);

    Future<void> checkFolder(String? name) async {
      final category = upstream
          .select(
              'SELECT id, name FROM category WHERE id = (SELECT category FROM feed)')
          .single;
      if (name == null) {
        expect(category['id'], 1);
      } else {
        expect(category['name'], name);
      }
      final localFeed = await db.select(db.feeds).getSingle();
      final localFolder = (await db.select(db.folders).get())
          .singleWhere((f) => f.id == localFeed.folderId);
      expect(localFolder.name, category['name']);
      expect(await local.getRemoteId(id, 'folder', localFolder.id),
          'folder/${category['name']}');
    }

    await checkFolder('News');
    await bridge.renameFeedWithSync(source.id, 'Renamed', accountId: id);
    expect(upstream.select('SELECT name FROM feed').single['name'], 'Renamed');
    // Allow one full second between crawl timestamps and expire SimplePie's cache.
    final since = DateTime.now().add(const Duration(seconds: 1));
    await Future<void>.delayed(const Duration(seconds: 2));
    count++;
    final refresh = await Process.run(env['FRESHRSS_PHP']!,
        ['cli/actualize-user.php', '--user=$user', '--feed-id=${feed['id']}'],
        workingDirectory: root);
    expect(refresh.exitCode, 0);
    expect(upstream.select('SELECT id FROM entry'), hasLength(2));
    expect((await service.getArticles(since: since)).map((a) => a.title),
        ['Article 2']);
    expect((await bridge.refreshAccount(id)).newArticles, 1);
    expect((await db.select(db.feedItems).get()).map((a) => a.title),
        unorderedEquals(['Article 1', 'Article 2']));

    // FreshRSS exposes both roles as user/-/label/News on the wire.
    final folder = source.folderId!;
    upstream.execute("INSERT INTO tag (name) VALUES ('News')");
    final tag = upstream.lastInsertRowId;
    addTearDown(() {
      upstream.execute('DELETE FROM entrytag WHERE id_tag = ?', [tag]);
      upstream.execute('DELETE FROM tag WHERE id = ?', [tag]);
    });
    upstream.execute('INSERT INTO entrytag (id_tag, id_entry) VALUES (?, ?)',
        [tag, entry['id']]);
    final api =
        GoogleReaderApi(baseUrl: '${credentials.serverUrl}/api/greader.php');
    await api.clientLogin(user, credentials.password!);
    final labels = await api.getTagList();
    expect(labels.where((t) => t.id == 'user/-/label/News').map((t) => t.type),
        unorderedEquals(['folder', 'tag']));
    expect((await service.getFolders()).where((f) => f.name == 'News'),
        hasLength(1));
    await expectLater(
        bridge.renameFolderWithSync(folder, 'Blocked', accountId: id),
        throwsStateError);
    await expectLater(
        bridge.deleteFolderWithSync(folder, accountId: id), throwsStateError);
    await checkFolder('News');
    expect(upstream.select('SELECT name FROM tag').single['name'], 'News');

    // With no matching category, FreshRSS would apply folder writes to the tag.
    upstream.execute("UPDATE tag SET name='Personal' WHERE id=?", [tag]);
    expect((await service.getFolders()).map((f) => f.name),
        isNot(contains('Personal')));
    await expectLater(
        service.renameFolder('folder/Personal', 'Blocked'), throwsStateError);
    await expectLater(
        service.deleteFolder('folder/Personal'), throwsStateError);
    expect(upstream.select('SELECT name FROM tag').single['name'], 'Personal');
    expect(
        upstream.select('SELECT id_entry FROM entrytag WHERE id_tag=?',
            [tag]).single['id_entry'],
        entry['id']);

    await bridge.renameFolderWithSync(folder, 'Reports', accountId: id);
    expect(await local.getRemoteId(id, 'folder', folder), 'folder/Reports');
    await checkFolder('Reports');
    expect(await local.getLocalId(id, 'folder', 'folder/News'), isNull);
    for (final target in [null, null, folder]) {
      await bridge.moveFeedWithSync(source.id, target, accountId: id);
      await checkFolder(target == null ? null : 'Reports');
    }
    expect(
        upstream.select("SELECT id FROM category WHERE name='News'"), isEmpty);
    await bridge.refreshAccount(id);
    await checkFolder('Reports');
    expect((await db.select(db.folders).get()).map((f) => f.name),
        isNot(anyOf(contains('News'), contains('Personal'))));

    void checkState(int read, int star) {
      final row = upstream.select(
          'SELECT is_read, is_favorite FROM entry WHERE title = ?',
          ['Article 1']).single;
      expect([row['is_read'], row['is_favorite']], [read, star]);
    }

    checkState(0, 0);
    await bridge.markAsReadWithSync([item.id], accountId: id);
    checkState(1, 0);
    await bridge.markAsStarredWithSync([item.id], accountId: id);
    checkState(1, 1);
    final marked = (await service.getArticles())
        .singleWhere((article) => article.remoteId == first.remoteId);
    expect(marked.isRead && marked.isStarred, isTrue);
    await bridge.markAsUnreadWithSync([item.id], accountId: id);
    checkState(0, 1);

    // FreshRSS_Feed::PRIORITY_HIDDEN excludes this feed from subscription/list.
    final priority =
        upstream.select('SELECT priority FROM feed').single['priority'];
    final before = await db.select(db.feedItems).get();
    final unread = before.singleWhere((a) => a.id == item.id);
    expect([unread.isRead, unread.isStarred], [false, true]);
    upstream
        .execute('UPDATE feed SET priority = -10 WHERE id = ?', [feed['id']]);
    try {
      expect(await service.getFeeds(), isEmpty);
      await bridge.refreshAccount(id);
      final hidden = await db.select(db.feeds).getSingle();
      expect(hidden.id, source.id);
      expect(hidden.unreadCount, before.where((a) => !a.isRead).length);
      expect(await local.getRemoteId(id, 'feed', source.id), remote.remoteId);
      expect(await local.getRemoteId(id, 'article', item.id), first.remoteId);
      expect(await db.select(db.feedItems).get(), unorderedEquals(before));
      checkState(0, 1);
    } finally {
      upstream.execute(
          'UPDATE feed SET priority = ? WHERE id = ?', [priority, feed['id']]);
    }
    expect((await service.getFeeds()).single.remoteId, remote.remoteId);
    await service.markAsRead([first.remoteId]);
    await bridge.refreshAccount(id);
    final visible = (await db.select(db.feedItems).get())
        .singleWhere((a) => a.id == item.id);
    expect([visible.feedId, visible.isRead, visible.isStarred],
        [source.id, true, true]);
    checkState(1, 1);
    await bridge.markAsUnreadWithSync([item.id], accountId: id);
    await bridge.markAsUnstarredWithSync([item.id], accountId: id);
    checkState(0, 0);
    await bridge.removeFeedWithSync(source.id, accountId: id);
    expect(upstream.select('SELECT id FROM feed'), isEmpty);

    // Create a remote-only subscription to exercise online account repair.
    count = 101;
    final missing =
        await service.addFeed('$url-repair', folderId: 'folder/Repair');
    expect(await db.select(db.feeds).get(), isEmpty);
    expect(upstream.select('SELECT id FROM entry'), hasLength(101));
    expect(await engine.repairAccount(id, fetchRecent: true), 100);
    final restored = await db.select(db.feeds).getSingle();
    expect(await local.getRemoteId(id, 'feed', restored.id), missing.remoteId);
    final repaired = await db.select(db.feedItems).get();
    expect(repaired, hasLength(100));
    expect(repaired.every((a) => a.feedId == restored.id), isTrue);
    final recent =
        upstream.select('SELECT link FROM entry ORDER BY id DESC LIMIT 100');
    expect(repaired.map((a) => a.url),
        unorderedEquals(recent.map((r) => r['link'])));
    await checkFolder('Repair');
    expect(await engine.repairAccount(id, fetchRecent: true), 0);
    expect((await bridge.refreshAccount(id)).newArticles, 1);
    expect(await db.select(db.feedItems).get(), hasLength(101));
    await bridge.removeFeedWithSync(restored.id, accountId: id);
    expect(upstream.select('SELECT id FROM feed'), isEmpty);

    count = 1;
    final flat =
        OpmlParser.flatten(OpmlParser.parse('<opml version="2.0"><body>'
            '<outline type="rss" text="Flat" xmlUrl="$url-flat"/>'
            '</body></opml>'));
    expect(
        await bridge.importOpmlWithSync(flat,
            accountId: id, isCurrent: () => true),
        1);
    final uncategorized = await db.select(db.feeds).getSingle();
    final flatFeed = upstream.select('SELECT id FROM feed').single;
    await checkFolder(null);
    expect(await local.getRemoteId(id, 'feed', uncategorized.id),
        'feed/${flatFeed['id']}');
    await bridge.removeFeedWithSync(uncategorized.id, accountId: id);
    expect(upstream.select('SELECT id FROM feed'), isEmpty);

    expect(await local.getAllQueueItems(id), isEmpty);
    await service.logout();
    expect(service.isAuthenticated, isFalse);
  }, skip: !env.containsKey('FRESHRSS_ROOT'));
}
