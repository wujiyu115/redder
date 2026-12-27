// Set FEEDBIN_QA_FILE to a 0600 JSON file for an empty disposable account and
// FEEDBIN_QA_PROXY to HOST:PORT. Run flutter test --no-pub tool/live_feedbin_test.dart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/utils/opml_parser.dart';
import 'package:reeder/data/datasources/local/sync_local_ds.dart';
import 'package:reeder/data/datasources/remote/feedbin_remote_ds.dart';
import 'package:reeder/data/repositories/article_repository.dart';
import 'package:reeder/data/repositories/feed_repository.dart';
import 'package:reeder/data/services/auth/auth_service.dart';
import 'package:reeder/data/services/sync/feedbin_sync_service.dart';
import 'package:reeder/data/services/sync/sync_bridge.dart';
import 'package:reeder/data/services/sync/sync_engine.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import 'package:reeder/data/services/sync/sync_queue.dart';
import 'package:reeder/data/services/sync/sync_service_registry.dart';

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

const _base = 'https://api.feedbin.com/v2/';
const _url = 'https://www.nasa.gov/feed/';
const _type = SyncServiceType.feedbin;

class _Proxy extends HttpOverrides {
  _Proxy(this.address) {
    final match = RegExp(r'^[a-zA-Z0-9.-]+:([0-9]{1,5})$').firstMatch(address);
    final port = match == null ? 0 : int.parse(match[1]!);
    if (port < 1 || port > 65535) {
      throw const FormatException('FEEDBIN_QA_PROXY must be HOST:PORT');
    }
  }

  final String address;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..findProxy = (uri) {
          if (!uri.toString().startsWith(_base)) {
            throw StateError('Blocked destination');
          }
          return 'PROXY $address';
        };
}

void _check(bool ok) {
  if (!ok) throw StateError('Check failed');
}

void main() {
  _LiveBinding();
  test('Feedbin proxy accepts only a single host and port', () {
    _Proxy('proxy.example.org:8080');
    for (final invalid in [
      '',
      '@proxy:80',
      'http://proxy:80',
      'proxy:0',
      'proxy:65536',
      'proxy:80; DIRECT'
    ]) {
      expect(() => _Proxy(invalid), throwsFormatException);
    }
  });

  final path = Platform.environment['FEEDBIN_QA_FILE'];
  test('Feedbin live round trip', () async {
    final proxy = _Proxy(Platform.environment['FEEDBIN_QA_PROXY'] ?? '');
    final original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {};
    addTearDown(() => debugPrint = original);
    await runZoned(
        () => HttpOverrides.runWithHttpOverrides(() => _run(path!), proxy),
        zoneSpecification:
            ZoneSpecification(print: (self, parent, zone, message) {}));
  }, skip: path == null, timeout: const Timeout(Duration(minutes: 5)));
}

Future<void> _run(String path) async {
  var stage = 'credentials';
  final api = Dio(BaseOptions(
      baseUrl: _base,
      followRedirects: false,
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 25)));
  addTearDown(() => api.close(force: true));
  final pages = <int>[];
  final links = <String>{};
  var duplicates = 0;
  var incremental = false;
  api.interceptors.add(InterceptorsWrapper(onResponse: (response, handler) {
    final query = response.requestOptions.queryParameters;
    if (query.containsKey('page') && response.data is List) {
      final items = response.data as List;
      pages.add(items.length);
      incremental = query.containsKey('since');
      for (final item in items) {
        if (!links.add(item['url'] as String)) duplicates++;
      }
    }
    handler.next(response);
  }));
  final remote = FeedbinRemoteDataSource(dio: api);
  Future<List> rows(String endpoint) async =>
      (await api.get<List>('$endpoint.json')).data!;
  try {
    final file = File(path);
    _check(FileSystemEntity.typeSync(path, followLinks: false) ==
            FileSystemEntityType.file &&
        file.statSync().mode & 0x1ff == 0x180);
    final data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final credentials = SyncCredentials(
        serviceType: _type,
        username: data['email'] as String,
        password: data['feedbin'] as String);
    _check(credentials.isBasicAuth);
    final basic = base64Encode(
        utf8.encode('${credentials.username}:${credentials.password}'));
    api.options.headers[HttpHeaders.authorizationHeader] = 'Basic $basic';
    stage = 'preflight';
    _check((await api.get('authentication.json')).statusCode == 200);
    for (final resource in [
      'subscriptions',
      'entries',
      'taggings',
      'starred_entries'
    ]) {
      _check((await rows(resource)).isEmpty);
    }
    stdout.writeln('QA preflight OK');
    stage = 'login';
    await AppDatabase.initializeForTesting();
    addTearDown(AppDatabase.shutdown);
    final db = AppDatabase.instance;
    final local = SyncLocalDataSource();
    final id = await local.upsertAccount(SyncAccountsCompanion.insert(
        serviceType: _type.index,
        username: Value(credentials.username),
        createdAt: DateTime.now()));
    await local.setActiveAccount(id);
    final queue = SyncQueue(local);
    final registry = SyncServiceRegistry()
      ..registerFactory(
          _type, () => FeedbinSyncService(remoteDataSource: remote));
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
    _check(await engine.ensureActiveService());
    final service = registry.activeService!;
    _check(await service.validateCredentials());
    _check((await service.getFeeds()).isEmpty);
    stdout.writeln('QA login OK');
    stage = 'OPML';
    final opml = OpmlParser.flatten(
        OpmlParser.parse('<opml version="2.0"><body><outline text="QA News">'
            '<outline type="rss" text="QA Live" xmlUrl="$_url"/>'
            '</outline></body></opml>'));
    Future<int> importFeed() =>
        bridge.importOpmlWithSync(opml, accountId: id, isCurrent: () => true);
    int? subscriptionId;
    int? starred;
    try {
      final imported = await importFeed();
      final sub = (await rows('subscriptions')).single;
      subscriptionId = sub['id'] as int;
      final feedId = sub['feed_id'] as int;
      _check(feedId != subscriptionId && feedId > 0 && subscriptionId > 0);
      _check(imported == 1 && await importFeed() == 0);
      final source = await db.select(db.feeds).getSingle();
      _check(await local.getRemoteId(id, 'feed', source.id) == '$feedId');
      _check((await service.getFeeds()).single.remoteId == '$feedId');
      Future<void> checkTag(String name) async {
        final tag = (await rows('taggings')).single;
        _check(tag['feed_id'] == feedId && tag['name'] == name);
        final folder = (await db.select(db.feeds).getSingle()).folderId!;
        _check(await local.getRemoteId(id, 'folder', folder) == name);
      }

      await checkTag('QA News');
      stdout.writeln('QA OPML IDs tag duplicate OK');
      stage = 'entries';
      var entries = await rows('entries');
      for (var i = 0; entries.isEmpty && i < 5; i++) {
        await Future<void>.delayed(const Duration(seconds: 2));
        entries = await rows('entries');
      }
      _check(
          entries.isNotEmpty && entries.every((e) => e['feed_id'] == feedId));
      stdout.writeln('QA native entries ${entries.length}');
      stage = 'published date';
      final articles = await service.getArticles();
      final dates = {
        for (final e in entries) '${e['id']}': DateTime.parse(e['published'])
      };
      _check(articles.isNotEmpty &&
          articles.every((a) =>
              a.feedRemoteId == '$feedId' &&
              dates[a.remoteId] == a.publishedAt));
      stdout.writeln('QA publication dates OK');
      stage = 'first refresh';
      final first = await bridge.refreshAccount(id);
      final count = (await db.select(db.feedItems).get()).length;
      stdout.writeln('QA first reported ${first.newArticles} stored $count');
      stdout.writeln(
          'QA first pages ${pages.join(' ')} repeated URLs $duplicates');
      _check(!incremental &&
          pages.isNotEmpty &&
          count > 0 &&
          count == first.newArticles);
      pages.clear();
      links.clear();
      duplicates = 0;
      _check((await local.getAccountById(id))!.lastSyncAt != null);
      final latest = entries.first;
      final key = '${latest['id']}';
      // Create a gap only in the in-memory fixture. Exercise each fetch path
      // against the same upstream entry even when the feed has no new posts.
      Future<void> removeLocalCopy() async {
        final mapping = (await local.getMappings(id, 'article'))
            .singleWhere((m) => m.remoteId == key);
        await local.deleteMapping(mapping.id);
        await (db.delete(db.feedItems)
              ..where((a) => a.id.equals(mapping.localId)))
            .go();
      }

      Future<void> checkCopy() async {
        final itemId = (await local.getLocalId(id, 'article', key))!;
        final article = await (db.select(db.feedItems)
              ..where((a) => a.id.equals(itemId)))
            .getSingle();
        _check(article.accountId == id &&
            article.feedId == source.id &&
            article.url == latest['url']);
        _check(article.publishedAt.difference(dates[key]!).inSeconds == 0);
      }

      await checkCopy();
      stage = 'incremental';
      await removeLocalCopy();
      await local.updateLastSyncAt(id, DateTime.parse(latest['created_at']));
      final refresh = await bridge.refreshAccount(id);
      final after = (await db.select(db.feedItems).get()).length;
      stdout.writeln(
          'QA incremental reported ${refresh.newArticles} stored $after');
      stdout.writeln(
          'QA incremental pages ${pages.join(' ')} repeated URLs $duplicates');
      _check(incremental && refresh.newArticles == 1 && after == count);
      await checkCopy();
      stage = 'repair';
      await removeLocalCopy();
      final added = await engine.repairAccount(id, fetchRecent: true);
      final stored = await db.select(db.feedItems).get();
      stdout.writeln('QA repair added $added stored ${stored.length}');
      _check(added == 1 && stored.length == count);
      await checkCopy();
      _check(await engine.repairAccount(id, fetchRecent: true) == 0);
      stage = 'rename';
      await bridge.renameFeedWithSync(source.id, 'QA Renamed', accountId: id);
      final renamed = (await rows('subscriptions')).single;
      _check(
          renamed['id'] == subscriptionId && renamed['title'] == 'QA Renamed');
      _check((await db.select(db.feeds).getSingle()).title == 'QA Renamed');
      stage = 'move';
      final folder =
          await bridge.createFolderWithSync('QA Reports', accountId: id);
      await bridge.moveFeedWithSync(source.id, folder.id, accountId: id);
      await checkTag('QA Reports');
      stdout.writeln('QA rename move OK');
      stage = 'read star';
      final item =
          stored.firstWhere((a) => !a.isRead, orElse: () => stored.first);
      final entry =
          int.parse((await local.getRemoteId(id, 'article', item.id))!);
      Future<void> checkState(bool read, bool star) async {
        _check((await rows('unread_entries')).contains(entry) == !read);
        _check((await rows('starred_entries')).contains(entry) == star);
        final row = (await db.select(db.feedItems).get())
            .singleWhere((a) => a.id == item.id);
        _check(row.isRead == read && row.isStarred == star);
      }

      if (item.isRead) {
        await bridge.markAsUnreadWithSync([item.id], accountId: id);
      }
      await checkState(false, false);
      await bridge.markAsReadWithSync([item.id], accountId: id);
      await checkState(true, false);
      starred = entry;
      await bridge.markAsStarredWithSync([item.id], accountId: id);
      await checkState(true, true);
      await bridge.markAsUnreadWithSync([item.id], accountId: id);
      await checkState(false, true);
      await bridge.markAsUnstarredWithSync([item.id], accountId: id);
      await checkState(false, false);
      starred = null;
      stdout.writeln('QA read star undo OK');
      stage = 'remote state pull';
      await api.delete('unread_entries.json', data: {
        'unread_entries': [entry]
      });
      starred = entry;
      await api.post('starred_entries.json', data: {
        'starred_entries': [entry]
      });
      await bridge.refreshAccount(id);
      await checkState(true, true);
      await api.post('unread_entries.json', data: {
        'unread_entries': [entry]
      });
      await api.delete('starred_entries.json', data: {
        'starred_entries': [entry]
      });
      await bridge.refreshAccount(id);
      await checkState(false, false);
      starred = null;
      stdout.writeln('QA native changes and reverse sync OK');
      stage = 'unsubscribe';
      await bridge.removeFeedWithSync(source.id, accountId: id);
      _check((await rows('subscriptions')).isEmpty &&
          (await rows('taggings')).isEmpty);
      _check((await db.select(db.feeds).get()).isEmpty);
      stdout.writeln('QA unsubscribe OK');
    } finally {
      if (starred != null &&
          (await rows('starred_entries')).contains(starred)) {
        await api.delete('starred_entries.json', data: {
          'starred_entries': [starred]
        });
      }
      for (final sub in await rows('subscriptions')) {
        if (sub['id'] == subscriptionId || sub['feed_url'] == _url) {
          final owned = sub['id'] as int;
          await api.delete('subscriptions/$owned.json');
        }
      }
      _check((await rows('subscriptions')).isEmpty &&
          (await rows('starred_entries')).isEmpty);
      _check((await api.get('authentication.json')).statusCode == 200);
      stdout.writeln('QA cleanup OK');
    }
  } catch (_) {
    fail('QA failed at $stage');
  }
}
