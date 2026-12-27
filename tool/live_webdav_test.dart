// Run with tool/run_live_webdav.py. Only the temporary loopback server is used.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/repositories/tag_repository.dart';
import 'package:reeder/data/services/reading_position_sync.dart';
import 'package:reeder/data/services/webdav_backup.dart';

import '../test/test_mocks.mocks.dart';

final _time = DateTime.utc(2025, 1, 1);
const _feedUrl = 'https://example.test/news';

Future<void> _seed(AppDatabase db, int account,
    {String user = 'reader'}) async {
  await db.into(db.syncAccounts).insert(SyncAccountsCompanion.insert(
        id: Value(account),
        serviceType: 1,
        serverUrl: const Value('https://example.test'),
        username: Value(user),
        createdAt: _time,
      ));
  await db.into(db.feeds).insert(FeedsCompanion.insert(
        id: Value(account * 10),
        title: 'Feed for $user',
        feedUrl: user == 'reader' ? _feedUrl : 'https://other.test/rss',
        accountId: Value(account),
        createdAt: _time,
        updatedAt: _time,
      ));
  for (final n in [1, 2]) {
    await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
          id: Value(account * 100 + n),
          feedId: account * 10,
          title: 'Private article $n',
          url: 'https://example.test/$n',
          publishedAt: _time.add(Duration(minutes: n)),
          fetchedAt: _time,
          createdAt: _time,
          accountId: Value(account),
        ));
  }
}

Future<void> _progress(AppDatabase db, int account, double value, int tick) =>
    db.into(db.readingPositions).insertOnConflictUpdate(ReadingPosition(
          articleId: account * 100 + 1,
          fraction: value,
          anchor: 'Private paragraph',
          anchorOffset: 42,
          readerView: true,
          updatedMs: _time.millisecondsSinceEpoch + tick,
        ));

Future<void> _scroll(AppDatabase db, int account, int item, int tick) =>
    db.into(db.scrollPositions).insert(
          ScrollPositionsCompanion.insert(
            accountId: Value(account),
            timelineId: '$account/feed_${account * 10}/oldest/true/short/false',
            lastItemId: Value(account * 100 + item),
            savedAt: _time.add(Duration(seconds: tick)),
            itemOffset: const Value(-42),
          ),
          mode: InsertMode.insertOrReplace,
        );

ReadingPositionSyncService _service(AppDatabase db, Dio dio) {
  final storage = MockFlutterSecureStorage();
  final values = <String, String?>{};
  when(storage.read(key: anyNamed('key')))
      .thenAnswer((call) async => values[call.namedArguments[#key]]);
  when(storage.write(key: anyNamed('key'), value: anyNamed('value')))
      .thenAnswer((call) async {
    values[call.namedArguments[#key]] = call.namedArguments[#value];
  });
  return ReadingPositionSyncService(db: db, dio: dio, storage: storage);
}

// Pause one outgoing PUT while the other device writes against the same ETag.
Future<void> _race(
    Dio dio,
    File file,
    Future<ReadingPositionSyncResult> Function() first,
    Future<ReadingPositionSyncResult> Function() second) async {
  final etag = '"${sha256.convert(file.readAsBytesSync())}"';
  final paused = Completer<String?>();
  final resume = Completer<void>();
  final conflicts = <int?>[];
  final interceptor = InterceptorsWrapper(onRequest: (options, handler) async {
    if (!paused.isCompleted &&
        options.method == 'PUT' &&
        options.uri.pathSegments.last == file.uri.pathSegments.last) {
      paused.complete(options.headers[HttpHeaders.ifMatchHeader]);
      await resume.future;
    }
    handler.next(options);
  }, onError: (error, handler) {
    conflicts.add(error.response?.statusCode);
    handler.next(error);
  });
  dio.interceptors.add(interceptor);
  try {
    await Future.wait([
      first(),
      () async {
        try {
          expect(await paused.future.timeout(const Duration(seconds: 5)), etag);
          await second();
        } finally {
          resume.complete();
        }
      }(),
    ]);
    expect(conflicts, [412]);
  } finally {
    dio.interceptors.remove(interceptor);
  }
}

void main() {
  final root = Platform.environment['REDDER_TEST_DAV'];
  if (root == null) {
    test('live WebDAV', () {}, skip: 'Use tool/run_live_webdav.py');
    return;
  }
  final fixture = jsonDecode(File('$root/fixture.json').readAsStringSync());
  final tls = SecurityContext()..setTrustedCertificates('$root/cert.pem');
  Dio client() {
    final dio = Dio()
      ..httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () =>
            HttpClient(context: tls)..findProxy = (_) => 'DIRECT',
      );
    addTearDown(() => dio.close(force: true));
    return dio;
  }

  WebDavConfig config(int index) {
    final account = fixture['accounts'][index];
    return WebDavConfig(
      url: 'https://127.0.0.1:${fixture['port']}/${account['share']}',
      username: account['username'],
      password: account['password'],
    );
  }

  final dav = config(0);
  final other = config(1);
  final files = Directory('$root/a');
  File file(String name) => File('${files.path}/$name');

  setUp(() async {
    await AppDatabase.initializeForTesting();
    addTearDown(AppDatabase.shutdown);
    await _seed(AppDatabase.instance, 1);
  });

  test('WebDAV rejects missing credentials and cross-share access', () async {
    final dio = client();
    final anonymous = await dio.getUri(other.baseUri,
        options: Options(validateStatus: (status) => status == 401));
    expect(anonymous.statusCode, 401);
    final wrongShare = WebDavConfig(
        url: other.url, username: dav.username, password: dav.password);
    final before = Directory('$root/b').listSync().map((f) => f.path).toList();
    await expectLater(
        WebDavBackupService(dio: dio).backup(config: wrongShare, accountId: 1),
        throwsA(isA<DioException>()
            .having((e) => e.response?.statusCode, 'HTTP', 401)));
    expect(Directory('$root/b').listSync().map((f) => f.path), before);
  });

  test('REX-48 syncs across DBs and handles real article and timeline 412s',
      () async {
    final a = AppDatabase.instance;
    // Each forTesting() opens its own NativeDatabase.memory() executor.
    final previous = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(
        () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = previous);
    final b = AppDatabase.forTesting();
    addTearDown(b.close);
    await _seed(b, 7);
    final dio = client();
    final left = _service(a, dio);
    final right = _service(b, client());
    Future<ReadingPositionSyncResult> pushA() =>
        left.sync(config: dav, accountId: 1);
    Future<ReadingPositionSyncResult> pushB() =>
        right.sync(config: dav, accountId: 7);
    await _progress(a, 1, .3, 1);
    await _scroll(a, 1, 1, 1);
    await expectLater(
        left.setTimelineEnabled(true, accountId: 1), throwsStateError);
    await left.setEnabled(true, accountId: 1, config: dav);
    await right.setEnabled(true, accountId: 7, config: dav);
    expect(await pushA(), (applied: 0, total: 1));
    File remote(String kind) => files
        .listSync()
        .whereType<File>()
        .singleWhere((f) => f.path.contains('reeder-$kind-'));
    final progress = remote('progress');
    expect(files.listSync().where((f) => f.path.contains('reeder-timelines-')),
        isEmpty);
    await left.setTimelineEnabled(true, accountId: 1);
    expect(await pushA(), (applied: 0, total: 2));
    final timelines = remote('timelines');
    expect(timelines.path,
        progress.path.replaceFirst('reeder-progress-', 'reeder-timelines-'));
    for (final f in [progress, timelines]) {
      final text = f.readAsStringSync();
      expect(
          text.contains(dav.username) || text.contains(dav.password), isFalse);
      expect(text, isNot(matches(RegExp('example.test|Private|feed_10'))));
    }
    final key = ReadingPositionSyncService.articleKey(
        _feedUrl, 'https://example.test/1');
    final record = jsonDecode(progress.readAsStringSync())['positions'].single;
    expect(record['key'], key);
    expect(record['fraction'], .3);
    final lists = jsonDecode(timelines.readAsStringSync())['positions'] as Map;
    expect(lists.keys.single,
        matches(RegExp(r'^[0-9a-f]{64}/oldest/true/short/false$')));
    expect(lists.values.single['article'], key);
    expect(lists.values.single['feed'],
        sha256.convert(utf8.encode(_feedUrl)).toString());
    expect(await pushB(), (applied: 1, total: 1));
    final reading = await b.select(b.readingPositions).getSingle();
    expect(reading.articleId, 701);
    expect(reading.fraction, .3);
    expect(reading.anchor, isNull);
    expect(reading.readerView, isTrue);
    expect(await b.select(b.scrollPositions).get(), isEmpty);
    await right.setTimelineEnabled(true, accountId: 7);
    final target = await (b.select(b.feedItems)..where((i) => i.id.equals(701)))
        .getSingle();
    await b.delete(b.feedItems).delete(target);
    expect(await pushB(), (applied: 0, total: 2));
    expect(await b.select(b.scrollPositions).get(), isEmpty);
    await b.into(b.feedItems).insert(target);
    await pushB();
    final scroll = await b.select(b.scrollPositions).getSingle();
    expect(scroll.timelineId, '7/feed_70/oldest/true/short/false');
    expect(scroll.lastItemId, 701);
    expect(scroll.itemOffset, 0);
    expect(scroll.itemDate, _time.add(const Duration(minutes: 1)).toLocal());

    await _progress(a, 1, .5, 2);
    await _progress(b, 7, .7, 2);
    await _race(dio, progress, pushA, pushB);
    expect((await a.select(a.readingPositions).getSingle()).fraction, .7);
    expect(
        jsonDecode(progress.readAsStringSync())['positions'].single['fraction'],
        .7);
    await _scroll(a, 1, 1, 2);
    await _scroll(b, 7, 2, 2);
    await _race(dio, timelines, pushA, pushB);
    expect((await a.select(a.scrollPositions).getSingle()).lastItemId, 102);
    expect(
        jsonDecode(timelines.readAsStringSync())['positions']
            .values
            .single['article'],
        ReadingPositionSyncService.articleKey(
            _feedUrl, 'https://example.test/2'));
    expect(await pushB(), (applied: 0, total: 2));
    expect(await pushA(), (applied: 0, total: 2));

    await _scroll(b, 7, 1, 3);
    await pushB();
    var current = true;
    final switchLogin = InterceptorsWrapper(onResponse: (response, handler) {
      if (response.requestOptions.uri.path
          .endsWith(timelines.uri.pathSegments.last)) {
        current = false;
      }
      handler.next(response);
    });
    dio.interceptors.add(switchLogin);
    await expectLater(
        left.sync(config: dav, accountId: 1, isCurrent: () => current),
        throwsStateError);
    dio.interceptors.remove(switchLogin);
    expect(current, isFalse);
    expect((await a.select(a.scrollPositions).getSingle()).lastItemId, 102);
    // A new list forces a PUT. Scroll the original list while that PUT is in flight.
    await a.into(a.scrollPositions).insert(ScrollPositionsCompanion.insert(
        accountId: const Value(1),
        timelineId: '1/all/newest/false/any/false',
        lastItemId: const Value(101),
        savedAt: _time));
    final newScroll = InterceptorsWrapper(onRequest: (options, handler) async {
      if (options.method == 'PUT' &&
          options.uri.path.endsWith(timelines.uri.pathSegments.last)) {
        await _scroll(a, 1, 2, 3);
      }
      handler.next(options);
    });
    dio.interceptors.add(newScroll);
    expect(await pushA(), (applied: 0, total: 3));
    dio.interceptors.remove(newScroll);
    Future<ScrollPosition> feedScroll() => (a.select(a.scrollPositions)
          ..where((row) =>
              row.timelineId.equals('1/feed_10/oldest/true/short/false')))
        .getSingle();
    expect((await feedScroll()).lastItemId, 102);
    expect((await feedScroll()).savedAt,
        _time.add(const Duration(seconds: 3)).toLocal());
    expect(await pushA(), (applied: 1, total: 3));
    expect((await feedScroll()).lastItemId, 101);

    await _seed(a, 2, user: 'other');
    await expectLater(left.sync(config: dav, accountId: 2), throwsStateError);
    await left.setEnabled(true, accountId: 2, config: dav);
    await _progress(a, 2, .8, 3);
    expect(await left.sync(config: dav, accountId: 2), (applied: 0, total: 1));
    expect(files.listSync().where((f) => f.path.contains('reeder-progress-')),
        hasLength(2));
    expect(
        jsonDecode(progress.readAsStringSync())['positions'].single['fraction'],
        .7);
    await expectLater(left.sync(config: other, accountId: 1), throwsStateError);
    expect(Directory('$root/b').listSync(), isEmpty);
    await left.setEnabled(true, accountId: 1, config: other);
    expect(await left.timelineEnabled(1), isFalse);
    expect(
        await left.sync(config: other, accountId: 1), (applied: 0, total: 1));
    expect(Directory('$root/b').listSync().single.path,
        endsWith(progress.uri.pathSegments.last));
  });

  test('backup and restore recover article and timeline for one account',
      () async {
    final db = AppDatabase.instance;
    await _seed(db, 2, user: 'other');
    await _scroll(db, 1, 2, 1);
    await _progress(db, 1, .4, 1);
    final backup = WebDavBackupService(dio: client());
    await backup.backup(config: dav, accountId: 1);
    final raw = file('reeder-backup.json').readAsStringSync();
    expect(raw.contains(dav.password) || raw.contains(dav.username), isFalse);
    final tables = jsonDecode(raw)['tables'];
    expect(tables['feeds'].single['account_id'], 1);
    expect(tables['feed_items'], hasLength(2));
    expect(tables['scroll_positions'].single['last_item_id'], 102);
    expect(tables['reading_positions'].single['fraction'], .4);
    await _scroll(db, 1, 1, 2);
    await _progress(db, 1, .9, 2);
    await backup.restore(config: dav, accountId: 1);
    expect((await db.select(db.scrollPositions).getSingle()).lastItemId, 102);
    expect((await db.select(db.readingPositions).getSingle()).fraction, .4);
    expect((await db.select(db.feeds).get()).map((f) => f.title),
        unorderedEquals(['Feed for reader', 'Feed for other']));
  });

  test('restore global Later links by name across two installations', () async {
    final source = AppDatabase.instance;
    final tags = TagRepository();
    await tags.initializeBuiltInTags();
    final later = (await tags.getLaterTag())!;
    await source.into(source.taggedItems).insert(TaggedItemsCompanion.insert(
        id: const Value(10),
        tagId: later.id,
        itemId: 101,
        accountId: const Value(1),
        taggedAt: _time));
    final backup = WebDavBackupService(dio: client());
    await backup.backup(config: dav, accountId: 1);
    await AppDatabase.shutdown();
    await AppDatabase.initializeForTesting();
    final db = AppDatabase.instance;
    await _seed(db, 2);
    await _seed(db, 3, user: 'other');
    await db.into(db.tags).insert(TagsCompanion.insert(
        id: const Value(90),
        name: 'Other',
        accountId: const Value(3),
        createdAt: _time));
    await tags.initializeBuiltInTags();
    final local = (await tags.getLaterTag())!;
    expect(local.id, isNot(later.id));
    await db.into(db.taggedItems).insert(TaggedItemsCompanion.insert(
        tagId: local.id,
        itemId: 301,
        accountId: const Value(3),
        taggedAt: _time));
    await backup.restore(config: dav, accountId: 2);
    final links = await db.select(db.taggedItems).get();
    expect(links.map((r) => (r.accountId, r.itemId, r.tagId)),
        unorderedEquals([(2, 101, local.id), (3, 301, local.id)]));
    expect((await tags.getLaterTag())!.itemCount, 2);
  });

  Future<AppDatabase> newDevice(WebDavBackupService backup, int otherId) async {
    final source = AppDatabase.instance;
    await _progress(source, 1, .4, 1);
    await _scroll(source, 1, 2, 1);
    await source
        .customStatement('INSERT INTO reading_usage VALUES (1,101,30000,0.4)');
    await backup.backup(config: dav, accountId: 1);
    final raw = file('reeder-backup.json').readAsStringSync();
    final payload = jsonDecode(raw);
    expect(payload['format'], 2);
    expect(payload['identity'], matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(payload['tables'], isNot(contains('app_settings_table')));
    // Backup uses the singleton, so reopen it as the destination device.
    await AppDatabase.shutdown();
    await AppDatabase.initializeForTesting();
    final db = AppDatabase.instance;
    await _seed(db, otherId, user: 'other');
    await _seed(db, 2);
    return db;
  }

  test('conflicting restore rejects and preserves both accounts and the backup',
      () async {
    final backup = WebDavBackupService(dio: client());
    final db = await newDevice(backup, 1);
    await _progress(db, 1, .6, 2);
    await _progress(db, 2, .9, 3);
    await _scroll(db, 1, 1, 2);
    await _scroll(db, 2, 2, 3);
    Future<Map<String, dynamic>> snapshot() async => {
          for (final table in [
            'sync_accounts',
            'feeds',
            'feed_items',
            'reading_positions',
            'scroll_positions',
            'reading_usage'
          ])
            table: (await db
                    .customSelect('SELECT * FROM $table ORDER BY rowid')
                    .get())
                .map((row) => row.data)
                .toList(),
          'remote': file('reeder-backup.json').readAsBytesSync(),
        };
    final before = await snapshot();
    await expectLater(
        backup.restore(config: dav, accountId: 1),
        throwsA(isA<FormatException>().having(
            (e) => e.message, 'reason', contains('different account'))));
    expect(await snapshot(), before);
    await expectLater(
        backup.restore(config: dav, accountId: 2),
        throwsA(isA<FormatException>().having(
            (e) => e.message, 'reason', contains('conflict in feeds'))));
    expect(await snapshot(), before);
  });

  test(
      'nonconflicting cross-ID restore maps progress, timeline and usage to the same login',
      () async {
    final backup = WebDavBackupService(dio: client());
    final db = await newDevice(backup, 3);
    await backup.restore(config: dav, accountId: 2);
    final usage =
        await db.customSelect('SELECT * FROM reading_usage').getSingle();
    expect(usage.data,
        {'scope': 2, 'article_id': 101, 'read_ms': 30000, 'fraction': .4});
    final feeds = await db.select(db.feeds).get();
    final reading = await db.select(db.readingPositions).getSingle();
    final scroll = await db.select(db.scrollPositions).getSingle();
    final items = {
      for (final item in await db.select(db.feedItems).get()) item.id: item
    };
    final last = items[scroll.lastItemId];
    expect({
      'feeds': {for (final f in feeds) f.accountId: f.title},
      'readingOwner': items[reading.articleId]?.accountId,
      'readingUrl': items[reading.articleId]?.url,
      'timelineOwner': scroll.accountId,
      'lastItemOwner': last?.accountId,
      'lastItemUrl': last?.url,
      'timeline': scroll.timelineId,
    }, {
      'feeds': {3: 'Feed for other', 2: 'Feed for reader'},
      'readingOwner': 2,
      'readingUrl': 'https://example.test/1',
      'timelineOwner': 2,
      'lastItemOwner': 2,
      'lastItemUrl': 'https://example.test/2',
      'timeline': '2/feed_${last?.feedId}/oldest/true/short/false',
    });
  });
}
