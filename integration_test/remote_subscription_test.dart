import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/datasources/local/article_local_ds.dart';
import 'package:reeder/data/datasources/local/feed_local_ds.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import 'package:reeder/features/article_list/article_list_controller.dart';
import 'package:reeder/features/source_list/source_list_controller.dart';
import 'package:reeder/shared/providers/sync_provider.dart';

class ReaderServer {
  ReaderServer(this.server, this.numericIds) {
    server.listen(handle);
  }

  final HttpServer server;
  final bool numericIds;
  final subscriptions = <String, (String, String)>{};
  final edits = <(String, String)>[];
  int logins = 0;
  bool articleRead = false;
  String? initialFolder;
  final incrementalWindows = <int>[];
  String get base => 'http://127.0.0.1:${server.port}';
  String get initialUrl => '$base/initial.xml';
  String get newUrl => '$base/new.xml';
  String get newId => numericIds ? 'feed/42' : 'feed/$newUrl';

  Future<void> handle(HttpRequest request) async {
    final response = request.response;
    final path = request.uri.path;
    final folder = initialFolder;
    final folderId = 'user/1/label/$folder';
    void json(Object data) {
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode(data));
    }

    try {
      if (path == '/accounts/ClientLogin') {
        final data =
            Uri.splitQueryString(await utf8.decoder.bind(request).join());
        if (request.method != 'POST' ||
            data['Email'] != 'mumu' ||
            data['Passwd'] != 'fixture-password') {
          response.statusCode = 403;
          return;
        }
        logins++;
        response.write('SID=fixture\nLSID=fixture\nAuth=fixture-token\n');
        return;
      }
      if (path == '/new.xml') {
        response.headers.contentType = ContentType('application', 'rss+xml');
        response.write(
            '<rss version="2.0"><channel><title>New Remote Feed</title><link>$base/</link><description>Fixture</description></channel></rss>');
        return;
      }
      if (request.headers.value(HttpHeaders.authorizationHeader) !=
          'GoogleLogin auth=fixture-token') {
        response.statusCode = 401;
        return;
      }
      switch (path) {
        case '/reader/api/0/tag/list':
          json({
            'tags': [
              if (folder != null) {'id': folderId}
            ]
          });
        case '/reader/api/0/subscription/list':
          json({
            'subscriptions': [
              for (final entry in subscriptions.entries)
                {
                  'id': entry.key,
                  'url': entry.value.$1,
                  'title': entry.value.$2,
                  if (folder != null && entry.key == 'feed/17')
                    'categories': [
                      {'id': folderId, 'label': folder}
                    ],
                }
            ]
          });
        case '/reader/api/0/subscription/edit':
          final data =
              Uri.splitQueryString(await utf8.decoder.bind(request).join());
          final id = data['s']!;
          final action = data['ac']!;
          edits.add((action, id));
          if (action == 'subscribe' && id == 'feed/$newUrl') {
            subscriptions[newId] = (newUrl, 'New Remote Feed');
          } else if (action != 'unsubscribe' ||
              subscriptions.remove(id) == null) {
            response.statusCode = 400;
          }
          response.write('OK');
        case '/reader/api/0/stream/contents/user/-/state/com.google/reading-list':
          final since = request.uri.queryParameters['ot'];
          if (since != null) incrementalWindows.add(int.parse(since));
          json({
            'id': 'reading-list',
            'items': [
              if (subscriptions.containsKey('feed/17'))
                {
                  'id': 'tag:google.com,2005:reader/item/0000000000000001',
                  'title': 'Imported article',
                  'published': 1700000000,
                  'alternate': [
                    {'href': '$base/article'}
                  ],
                  'origin': {'streamId': 'feed/17'},
                },
            ]
          });
        case '/reader/api/0/mark-all-as-read':
          final form =
              Uri.splitQueryString(await utf8.decoder.bind(request).join());
          if (form['s'] != 'feed/17') {
            response.statusCode = 400;
            break;
          }
          articleRead = true;
          response.write('OK');
        case '/reader/api/0/stream/items/ids':
          final stream = request.uri.queryParameters['s'];
          json({
            'itemRefs': [
              if (!articleRead && stream?.endsWith('/reading-list') == true)
                {'id': '1'},
            ]
          });
        default:
          response.statusCode = 404;
      }
    } finally {
      await response.close();
    }
  }
}

Future<void> eventually(Future<bool> Function() condition) async {
  for (var attempt = 0; attempt < 40; attempt++) {
    if (await condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  fail('Timed out waiting for remote subscription or ID mapping');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final numericIds in [false, true]) {
    testWidgets(
        'Reader login, pull, subscribe and unsubscribe (numeric IDs: $numericIds)',
        (tester) async {
      final server = ReaderServer(
          await HttpServer.bind(InternetAddress.loopbackIPv4, 0), numericIds);
      server.subscriptions['feed/17'] =
          (server.initialUrl, 'Existing Remote Feed');
      await AppDatabase.initializeForTesting();
      final container = ProviderContainer();
      addTearDown(() async {
        container.dispose();
        await AppDatabase.shutdown();
        await server.server.close(force: true);
      });
      final notifier = container.read(syncAccountsProvider.notifier);
      await notifier.addAccount(
          SyncServiceType.reader,
          SyncCredentials(
              serviceType: SyncServiceType.reader,
              serverUrl: server.base,
              username: 'mumu',
              password: 'fixture-password'),
          serverUrl: server.base,
          username: 'mumu');
      final account =
          (await container.read(syncRepositoryProvider).getActiveAccount())!;
      await eventually(() async =>
          (await container.read(syncRepositoryProvider).getActiveAccount())
              ?.lastSyncAt != null);
      expect(server.logins, 1);
      expect(
          (await FeedLocalDataSource().getAll(accountId: account.id))
              .single
              .title,
          'Existing Remote Feed');
      expect(
          (await ArticleLocalDataSource().getAll(accountId: account.id))
              .single
              .title,
          'Imported article');

      final bridge = container.read(syncBridgeProvider);
      container.read(syncServiceRegistryProvider).clearActiveService();
      final sync = await bridge.refreshAccount(account.id);
      expect(sync.errors, isEmpty);
      expect(server.logins, 2);
      server.initialFolder = 'Moved on server';
      final incremental = await bridge.refreshAccount(account.id);
      expect(incremental.errors, isEmpty);
      expect(incremental.updatedFeeds, 1);
      expect(server.incrementalWindows, isNotEmpty);
      final movedFeed =
          (await FeedLocalDataSource().getAll(accountId: account.id)).single;
      final movedFolder = (await AppDatabase.instance
              .select(AppDatabase.instance.folders)
              .get())
          .single;
      expect(movedFeed.folderId, movedFolder.id);
      expect(movedFolder.name, server.initialFolder);
      expect(movedFolder.accountId, account.id);

      await eventually(() async =>
          container.read(articleListControllerProvider('all')).hasValue);
      await container
          .read(articleListControllerProvider('all').notifier)
          .markAllAsRead();
      await eventually(() async => server.articleRead);
      expect((await bridge.refreshAccount(account.id)).errors, isEmpty);
      expect(
          (await ArticleLocalDataSource().getAll(accountId: account.id))
              .single
              .isRead,
          isTrue);

      await eventually(
          () async => container.read(sourceListControllerProvider).hasValue);
      final sources = container.read(sourceListControllerProvider.notifier);
      final added = await sources.addFeed(server.newUrl);
      expect(added.accountId, account.id);
      final ids = container.read(syncLocalDataSourceProvider);
      await eventually(() async =>
          await ids.getRemoteId(account.id, 'feed', added.id) == server.newId);
      expect(server.subscriptions[server.newId]?.$1, server.newUrl);

      await sources.deleteFeed(added.id);
      await eventually(
          () async => !server.subscriptions.containsKey(server.newId));
      expect(await FeedLocalDataSource().getById(added.id), isNull);
      expect(server.edits, [
        ('subscribe', 'feed/${server.newUrl}'),
        ('unsubscribe', server.newId)
      ]);
      expect(server.subscriptions.keys, ['feed/17']);
    });
  }
}
