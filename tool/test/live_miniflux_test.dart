import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import 'package:reeder/features/source_list/source_list_controller.dart';
import 'package:reeder/shared/providers/sync_provider.dart';

// Run only with a new, disposable redderqa account and synthetic RSS server.
// The caller provisions Reader access and tears down both resources.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final env = Platform.environment;
  const requiredKeys = [
    'MF_QA_SERVER',
    'MF_QA_USERNAME',
    'MF_QA_PASSWORD',
    'MF_QA_RSS',
    'MF_QA_UID',
  ];
  final missing = requiredKeys.any((key) => (env[key] ?? '').trim().isEmpty);
  test('Miniflux Reader sync, offline replay and selected OPML import',
      () async {
    HttpOverrides.global = null;
    final server = env['MF_QA_SERVER']!;
    final user = env['MF_QA_USERNAME']!;
    final password = env['MF_QA_PASSWORD']!;
    final rss = env['MF_QA_RSS']!;
    expect(RegExp(r'^redderqa[0-9a-f]{12}$').hasMatch(user), isTrue,
        reason: 'Requires a disposable redderqa account');
    final auth = base64Encode(utf8.encode('$user:$password'));
    final native = Dio(BaseOptions(baseUrl: '$server/v1/', headers: {
      'Authorization': 'Basic $auth',
    }));
    addTearDown(native.close);
    Future<List> feeds() async => (await native.get('feeds')).data;
    Future<List> entries() async =>
        (await native.get('entries')).data['entries'];
    final me = (await native.get('me')).data;
    expect(me['username'] == user, isTrue);
    expect(me['id'], int.parse(env['MF_QA_UID']!));
    expect(me['is_admin'], isFalse);
    expect((await feeds()).isEmpty, isTrue);
    expect((await entries()).isEmpty, isTrue);
    final categories = (await native.get('categories')).data as List;
    await native.post('feeds', data: {
      'feed_url': '$rss/seed',
      'category_id': categories.single['id'],
    });
    final seedEntries = await entries();
    expect(seedEntries, hasLength(3));
    debugPrint('QA native account isolated, seed entries=3');

    var online = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('dev.fluttercommunity.plus/connectivity'),
            (_) async => [online ? 'wifi' : 'none']);
    FlutterSecureStorage.setMockInitialValues({});
    await AppDatabase.initializeForTesting();
    addTearDown(AppDatabase.shutdown);
    final db = AppDatabase.instance;
    final container = ProviderContainer();
    addTearDown(container.dispose);
    const reader = SyncServiceType.reader;
    await container.read(syncAccountsProvider.notifier).addAccount(
        reader,
        SyncCredentials(
            serviceType: reader,
            serverUrl: server,
            username: user,
            password: password),
        serverUrl: server,
        username: user);
    final account =
        (await container.read(syncLocalDataSourceProvider).getActiveAccount())!
            .id;
    final bridge = container.read(syncBridgeProvider);
    final queue = container.read(syncQueueProvider);
    final engine = container.read(syncEngineProvider);
    await engine.runExclusive(() async {});
    final articles = await db.select(db.feedItems).get();
    expect(articles.map((a) => a.title),
        unorderedEquals(seedEntries.map((e) => e['title'])));
    expect(articles.every((a) => !a.isRead && !a.isStarred), isTrue);
    final seed = await db.select(db.feeds).getSingle();
    expect(seed.feedUrl, '$rss/seed');
    expect(seed.accountId, account);
    debugPrint('QA Reader login + automatic initial sync: 1 feed, 3 unread');

    final item = articles.first;
    Future<Map> remoteItem() async =>
        (await entries()).singleWhere((e) => e['title'] == item.title);
    await bridge.markAsReadWithSync([item.id], accountId: account);
    await bridge.markAsStarredWithSync([item.id], accountId: account);
    final written = await remoteItem();
    expect(written['status'], 'read');
    expect(written['starred'], isTrue);
    expect(await queue.getQueueSize(account), 0);
    debugPrint('QA native read + starred verified');
    online = false;
    await bridge.markAsUnreadWithSync([item.id], accountId: account);
    expect(await queue.getQueueSize(account), 1);
    expect((await remoteItem())['status'], 'read');
    online = true;
    await bridge.refreshAccount(account);
    expect(await queue.getQueueSize(account), 0);
    final replayed = await remoteItem();
    expect(replayed['status'], 'unread');
    expect(replayed['starred'], isTrue);
    debugPrint(
        'QA offline queue 0 -> 1 -> 0, native read -> unread, star retained');

    final importer = container.read(localOpmlImportProvider);
    expect(importer.accountId, account);
    final preview = await importer.previewOpml('''<opml version="2.0"><body>
      <outline text="QA Group">
        <outline type="rss" text="Seed" xmlUrl="$rss/seed"/>
        <outline type="rss" text="Selected" xmlUrl="$rss/selected"/>
        <outline type="rss" text="Duplicate" xmlUrl="$rss/selected#fragment"/>
        <outline type="rss" text="Skipped" xmlUrl="$rss/skipped"/>
      </outline>
      <outline type="rss" text="Root" xmlUrl="$rss/root"/>
    </body></opml>''');
    expect(preview.skipped, 1);
    expect(
        preview.selectableUrls, {'$rss/selected', '$rss/skipped', '$rss/root'});
    final selection = {'$rss/selected', '$rss/root'};
    final count = await importer.importOpml(preview, selection);
    final after = await feeds();
    debugPrint(
        'QA OPML imported=$count, native feeds=${after.length}, grouped=${after.where((f) => f['category']['title'] == 'QA Group').length}');
    expect(count, 2);
    expect(after.map((f) => f['feed_url']),
        unorderedEquals(['$rss/seed', '$rss/selected', '$rss/root']));
    final root = after.singleWhere((f) => f['feed_url'] == '$rss/root');
    expect(root['category']['id'], categories.single['id']);
    final localRoot = await (db.select(db.feeds)
          ..where((f) => f.feedUrl.equals('$rss/root')))
        .getSingle();
    expect(localRoot.folderId, isNotNull);
    expect(localRoot.folderId, seed.folderId);
    final defaultFolder = await (db.select(db.folders)
          ..where((f) => f.id.equals(localRoot.folderId!)))
        .getSingle();
    expect(defaultFolder.name, root['category']['title']);
    debugPrint('QA ungrouped OPML matched native default category before sync');
    expect(
        after.singleWhere((f) => f['feed_url'] == '$rss/selected')['category']
            ['title'],
        'QA Group');
    expect(await importer.importOpml(preview, selection), 0);
    final folder = await (db.select(db.folders)
          ..where((f) => f.name.equals('QA Group')))
        .getSingle();
    const renamed = 'QA Renamed';
    await bridge.renameFolderWithSync(folder.id, renamed, accountId: account);
    final groupId = after
        .singleWhere((f) => f['feed_url'] == '$rss/selected')['category']['id'];
    final renamedCategories = (await native.get('categories')).data as List;
    expect(renamedCategories.singleWhere((c) => c['id'] == groupId)['title'],
        renamed);
    await bridge.moveFeedWithSync(seed.id, folder.id, accountId: account);
    final moved = await feeds();
    expect(moved, hasLength(3));
    for (final feed in moved) {
      final isRoot = feed['feed_url'] == '$rss/root';
      expect(
          feed['category']['id'], isRoot ? categories.single['id'] : groupId);
      expect(feed['category']['title'], isRoot ? defaultFolder.name : renamed);
    }
    await bridge.refreshAccount(account);
    final localFeeds = await db.select(db.feeds).get();
    expect(localFeeds, hasLength(3));
    for (final feed in localFeeds) {
      expect(feed.folderId,
          feed.id == localRoot.id ? defaultFolder.id : folder.id);
    }
    expect((await db.select(db.folders).get()).map((f) => f.name),
        unorderedEquals([defaultFolder.name, renamed]));
    final remoteEntries = await entries();
    expect(remoteEntries, hasLength(9));
    expect((await db.select(db.feedItems).get()).map((a) => a.title),
        unorderedEquals(remoteEntries.map((e) => e['title'])));
    debugPrint(
        'QA rename + move + resync: 2 categories, 3 feeds, 9 matching entries');
  },
      skip: missing
          ? 'Requires a provisioned MF_QA_* account and RSS server'
          : false,
      timeout: const Timeout(Duration(seconds: 90)));
}
