import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/services/article_archive_service.dart';
import 'package:reeder/data/services/article_retention.dart';
import 'package:reeder/data/services/webdav_backup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late ArticleArchiveService service;
  late FeedItem item;
  const text = '归档快照\n\nOffline body';

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('article_archive_test');
    service = ArticleArchiveService(directory: directory);
    await AppDatabase.initializeForTesting();
    final db = AppDatabase.instance;
    await db.customStatement(
        "INSERT INTO feeds(id,title,feed_url,created_at,updated_at) VALUES(1,'Feed','rss',1,1)");
    await db.customStatement(
        "INSERT INTO feed_items(id,feed_id,title,url,is_read,published_at,fetched_at,created_at) VALUES(1,1,'Article','https://example.test/a',1,1,1,1)");
    item = await db.select(db.feedItems).getSingle();
  });

  tearDown(() async {
    await AppDatabase.shutdown();
    await directory.delete(recursive: true);
  });

  test(
      'first snapshot persists through concurrent taps, retention, feed removal and restart',
      () async {
    expect(
        await Future.wait([
          service.save(null, item, text, source: 'Feed'),
          service.save(null, item, 'Changed'),
        ]),
        [true, false]);
    expect(await pruneArticles(null, 30), 1);
    await AppDatabase.instance.delete(AppDatabase.instance.feeds).go();
    final reopened = ArticleArchiveService(directory: directory);
    final entry = (await reopened.list(null)).single;
    expect(entry.title, 'Article');
    expect(entry.source, 'Feed');
    expect(await reopened.read(null, entry), text);
    final file = (await directory
        .list(recursive: true)
        .where((e) => e is File)
        .single) as File;
    expect(entry.bytes, await file.length());
    expect(entry.bytes, greaterThan(utf8.encode(text).length));
    await reopened.delete(null, entry);
    expect(await reopened.list(null), isEmpty);
    expect(await file.exists(), isFalse);
  });

  test('identical article keys stay isolated, including deletion and reset',
      () async {
    await expectLater(service.save(null, item, '  '), throwsFormatException);
    await expectLater(service.save(5, item, text), throwsStateError);
    await service.save(null, item, text);
    await service.save(
        5, item.copyWith(accountId: const Value(5)), 'Account five');
    final local = (await service.list(null)).single;
    await expectLater(service.read(5, local), throwsStateError);
    await expectLater(service.delete(5, local), throwsStateError);
    expect(await service.list(6), isEmpty);
    expect(
        await service.read(5, (await service.list(5)).single), 'Account five');
    await service.clearAccount(5);
    expect(await service.list(5), isEmpty);
    expect(await service.read(null, local), text);
    await service.clearAll();
    expect(await service.list(null), isEmpty);
  });

  test('WebDAV backup has no snapshot or its metadata', () async {
    await service.save(null, item, text, source: 'private-snapshot-source');
    final dio = Dio();
    late String body;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      body = utf8.decode(request.data as List<int>);
      handler.resolve(Response(requestOptions: request, statusCode: 200));
    }));
    await WebDavBackupService(dio: dio)
        .backup(config: const WebDavConfig(url: 'https://example.test/'));
    expect(body, contains('Article'));
    expect(body, isNot(contains('private-snapshot-source')));
    expect(body, isNot(contains('Offline body')));
  });

  test('uses native directory only and refuses unavailable or relative paths',
      () async {
    const channel = MethodChannel('reeder/article_archive');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final archive = ArticleArchiveService();
    await expectLater(
        archive.save(null, item, text), throwsA(isA<MissingPluginException>()));
    String? path;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'directory');
      return path;
    });
    await expectLater(archive.save(null, item, text), throwsStateError);
    path = 'relative';
    await expectLater(archive.save(null, item, text), throwsStateError);
    expect(await directory.list().toList(), isEmpty);
    path = directory.path;
    await archive.save(null, item, text);
    expect(await service.read(null, (await service.list(null)).single), text);
  });
}
