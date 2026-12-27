import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:flutter/widgets.dart' show AppLifecycleState, SizedBox;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/models/search_options.dart';
import 'package:reeder/data/services/reading_position_auto_sync.dart';
import 'package:reeder/data/services/reading_position_sync.dart';
import 'package:reeder/data/services/webdav_backup.dart';
import 'package:reeder/features/article_detail/reading_store.dart';

import '../../test_mocks.mocks.dart';

class _SyncAdapter implements HttpClientAdapter {
  final Map<String, String> files = {};
  final Map<String, String> etags = {};
  final List<RequestOptions> requests = [];
  bool failGet = false;
  bool hangGet = false;
  int? getStatus;
  int? putStatus;
  void Function()? onGet;
  Future<void> Function()? onPut;
  int _version = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final uri = options.uri.toString();
    if (options.method == 'GET') {
      onGet?.call();
      if (hangGet) return Completer<ResponseBody>().future;
      if (getStatus != null) return ResponseBody.fromString('', getStatus!);
      if (failGet) throw DioException(requestOptions: options);
      if (!files.containsKey(uri)) {
        return ResponseBody.fromString('', 404);
      }
      return ResponseBody.fromString(files[uri]!, 200, headers: {
        Headers.contentTypeHeader: ['application/json'],
        if (etags[uri] != null) 'etag': [etags[uri]!],
      });
    }
    if (options.method == 'PUT') {
      final body = requestStream == null
          ? ''
          : await utf8.decoder.bind(requestStream).join();
      await onPut?.call();
      if (putStatus != null) return ResponseBody.fromString('', putStatus!);
      final ifMatch =
          options.headers['if-match'] ?? options.headers['If-Match'];
      if (files.containsKey(uri)
          ? ifMatch == null || ifMatch != etags[uri]
          : options.headers['if-none-match'] != '*') {
        return ResponseBody.fromString('', 412);
      }
      files[uri] = body;
      etags[uri] = '"v${++_version}"';
      return ResponseBody.fromString('', 201);
    }
    return ResponseBody.fromString('', 405);
  }

  @override
  void close({bool force = false}) {}
}

class _RecordingAutoSync extends ReadingPositionAutoSync {
  _RecordingAutoSync(this.calls)
      : super(
          service: ReadingPositionSyncService(),
          loadConfig: () async => const WebDavConfig(url: ''),
          activeAccount: () async => null,
        );

  final List<int?> calls;
  int syncs = 0;

  @override
  Future<ReadingPositionSyncResult?> syncNow({(int?,)? reading}) async {
    syncs++;
    return null;
  }

  @override
  Future<void> readingEnded(int? accountId) async {
    calls.add(accountId);
  }
}

void main() {
  late AppDatabase db;
  late MockFlutterSecureStorage storage;
  late _SyncAdapter adapter;
  late ReadingPositionSyncService service;
  const config = WebDavConfig(
    url: 'https://dav.example.com/Reeder',
    username: 'alice',
    password: 'secret',
  );

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    storage = MockFlutterSecureStorage();
    final preferences = {'webdav.reading_positions_enabled': 'true'};
    when(storage.read(key: anyNamed('key')))
        .thenAnswer((call) async => preferences[call.namedArguments[#key]]);
    when(storage.write(key: anyNamed('key'), value: anyNamed('value')))
        .thenAnswer((call) async {
      preferences[call.namedArguments[#key]] = call.namedArguments[#value];
    });
    adapter = _SyncAdapter();
    service = ReadingPositionSyncService(
      dio: Dio()..httpClientAdapter = adapter,
      storage: storage,
      db: db,
    );
  });

  tearDown(() => AppDatabase.shutdown());

  Future<int> account(String server, String username, {int serviceType = 1}) =>
      db.into(db.syncAccounts).insert(SyncAccountsCompanion.insert(
            serviceType: serviceType,
            serverUrl: Value(server),
            username: Value(username),
            createdAt: DateTime(2026, 1, 1),
          ));

  Future<int> article(int? accountId, String feedUrl, String url) async {
    final existing = await (db.select(db.feeds)
          ..where((row) =>
              (accountId == null
                  ? row.accountId.isNull()
                  : row.accountId.equals(accountId)) &
              row.feedUrl.equals(feedUrl)))
        .getSingleOrNull();
    final feed = existing?.id ??
        await db.into(db.feeds).insert(FeedsCompanion.insert(
              title: 'Feed',
              feedUrl: feedUrl,
              accountId: Value(accountId),
              createdAt: DateTime(2026, 1, 1),
              updatedAt: DateTime(2026, 1, 1),
            ));
    return db.into(db.feedItems).insert(FeedItemsCompanion.insert(
          feedId: feed,
          title: 'Article title',
          url: url,
          publishedAt: DateTime(2026, 1, 1),
          fetchedAt: DateTime(2026, 1, 1),
          createdAt: DateTime(2026, 1, 1),
          accountId: Value(accountId),
        ));
  }

  Future<void> position(int articleId, double fraction, int updatedMs) =>
      db.into(db.readingPositions).insert(ReadingPosition(
            articleId: articleId,
            fraction: fraction,
            anchor: 'private paragraph',
            anchorOffset: 12,
            readerView: false,
            updatedMs: updatedMs,
          ));

  test('consent defaults off per login and ignores the old global switch',
      () async {
    final alice = await account('https://reader.test', 'alice');
    final bob = await account('https://reader.test', 'bob');
    final otherAlice = await account('https://reader.test', 'alice');
    expect(await service.isEnabled(alice, config: config), isFalse);
    await service.setEnabled(true, config: config, accountId: alice);
    expect(await service.isEnabled(alice, config: config), isTrue);
    for (final id in [bob, otherAlice]) {
      expect(await service.isEnabled(id, config: config), isFalse);
      await expectLater(
          service.sync(config: config, accountId: id), throwsStateError);
    }
    await service.setEnabled(false, config: config, accountId: alice);
    await expectLater(
        service.sync(config: config, accountId: alice), throwsStateError);
    expect(adapter.requests, isEmpty);
  });

  test('missing or ambiguous identities and unsafe URLs fail before GET',
      () async {
    final blank = await account('https://reader.test', '  ');
    final noServer = await account('', 'alice', serviceType: 5);
    final local = await account('', 'local', serviceType: 0);
    for (final id in [null, 999, blank, noServer, local]) {
      await expectLater(service.setEnabled(true, config: config, accountId: id),
          throwsStateError);
      await expectLater(
          service.sync(config: config, accountId: id), throwsStateError);
    }
    final alice = await account('', 'alice');
    await service.setEnabled(true, config: config, accountId: alice);
    for (final url in [
      'http://dav.test',
      'https://user:secret@dav.test',
      'https://dav.test/?token=abc'
    ]) {
      await expectLater(
          service.sync(config: WebDavConfig(url: url), accountId: alice),
          throwsFormatException);
    }
    expect(adapter.requests, isEmpty);
  });

  test('timeline sync is opt-in and restores a feed across different local ids',
      () async {
    final a = await account('https://reader.test', 'alice');
    final b = await account('https://reader.test', 'alice');
    const url = 'https://private.test/rss';
    final first = await article(a, url, '$url/secret');
    final second = await article(b, url, '$url/secret');
    final articles = await db.select(db.feedItems).get();
    String timeline(int owner, int feed) =>
        '$owner/feed_$feed/oldest/true/short/false';
    await db.into(db.scrollPositions).insert(ScrollPositionsCompanion.insert(
          accountId: Value(a),
          timelineId: timeline(a, articles.first.feedId),
          lastItemId: Value(first),
          itemDate: Value(articles.first.publishedAt),
          itemOffset: const Value(-80),
          savedAt: DateTime(2025),
        ));
    for (final id in [a, b]) {
      await service.setEnabled(true, accountId: id, config: config);
    }
    await service.sync(config: config, accountId: a);
    expect(adapter.files.keys.single, contains('reeder-progress-'));
    await service.setTimelineEnabled(true, accountId: a);
    await service.sync(config: config, accountId: a);
    final payload = adapter.files.entries
        .singleWhere((e) => e.key.contains('reeder-timelines-'));
    expect(payload.value, isNot(contains('private.test')));
    expect(payload.value, isNot(contains('feed_')));
    expect(payload.value, isNot(contains('secret')));
    await service.sync(config: config, accountId: b);
    expect(await db.select(db.scrollPositions).get(), hasLength(1));
    await service.setTimelineEnabled(true, accountId: b);
    final result = await service.sync(config: config, accountId: b);
    expect(result.applied, 1);
    final restored = await (db.select(db.scrollPositions)
          ..where((s) => s.accountId.equals(b)))
        .getSingle();
    expect(restored.lastItemId, second);
    expect(restored.timelineId, timeline(b, articles.last.feedId));
    expect(restored.itemDate, articles.last.publishedAt);
    expect(restored.itemOffset, 0);
    expect((await service.sync(config: config, accountId: b)).applied, 0);
    await service.setEnabled(false, accountId: b, config: config);
    await service.setEnabled(true, accountId: b, config: config);
    expect(await service.timelineEnabled(b), isFalse);
  });

  test(
      'a late remote timeline cannot replace a newer local scroll or cross accounts',
      () async {
    final a = await account('https://reader.test', 'alice');
    final b = await account('https://reader.test', 'alice');
    const feed = 'https://example.test/feed';
    final id = await article(a, feed, '$feed/item');
    final newer = await article(b, feed, '$feed/newer');
    for (final owner in [a, b]) {
      await service.setEnabled(true, accountId: owner, config: config);
      await service.setTimelineEnabled(true, accountId: owner);
    }
    Future<void> save(int accountId, int item, int year) async {
      await db.into(db.scrollPositions).insert(ScrollPositionsCompanion.insert(
            accountId: Value(accountId),
            timelineId: '$accountId/all/newest/false/any/false',
            lastItemId: Value(item),
            savedAt: DateTime(year),
          ));
    }

    await save(a, id, 2024);
    await service.sync(config: config, accountId: a);
    expect((await service.sync(config: config, accountId: b)).applied, 0);
    await article(b, feed, '$feed/item');
    await save(b, newer, 2025);
    expect((await service.sync(config: config, accountId: b)).applied, 0);
    final row = await (db.select(db.scrollPositions)
          ..where((s) => s.accountId.equals(b)))
        .getSingle();
    expect(row.lastItemId, newer);
    final file =
        adapter.files.keys.singleWhere((k) => k.contains('reeder-timelines-'));
    final invalid = jsonDecode(adapter.files[file]!) as Map;
    (invalid['positions'] as Map).values.single['saved'] = 99999999999;
    adapter.files[file] = jsonEncode(invalid);
    await expectLater(
        service.sync(config: config, accountId: a), throwsFormatException);
  });

  test(
      'saved searches map referenced feeds, same-second conflicts converge to the DAV snapshot',
      () async {
    final a = await account('https://reader.test', 'alice');
    final b = await account('https://reader.test', 'alice');
    final time = DateTime(2025);
    const feed = 'https://feed.test/rss';
    final remote = await article(a, feed, '$feed/remote');
    final expected = await article(b, feed, '$feed/remote');
    final local = await article(b, feed, '$feed/local');
    Future<int> seed(int owner, int anchor, {int? reference}) async {
      final id = (await (db.select(db.feedItems)
                ..where((a) => a.id.equals(anchor)))
              .getSingle())
          .feedId;
      final filter = await db.into(db.filters).insert(FiltersCompanion.insert(
          accountId: Value(owner),
          name: 'Private',
          createdAt: time,
          updatedAt: time,
          savedSearch: Value(
              SavedSearch('Story', SearchOptions(feedId: reference ?? id))
                  .encode())));
      await db.into(db.scrollPositions).insert(ScrollPositionsCompanion.insert(
          timelineId: '$owner/filter_$filter/newest/true/any/false',
          accountId: Value(owner),
          lastItemId: Value(anchor),
          savedAt: time));
      await service.setEnabled(true, accountId: owner, config: config);
      await service.setTimelineEnabled(true, accountId: owner);
      return id;
    }

    final firstId = await seed(a, remote);
    await seed(b, local);
    await service.sync(config: config, accountId: a);
    expect((await service.sync(config: config, accountId: b)).applied, 1);
    expect((await service.sync(config: config, accountId: b)).applied, 0);
    expect(
        (await (db.select(db.scrollPositions)
                  ..where((s) => s.accountId.equals(b)))
                .getSingle())
            .lastItemId,
        expected);
    final c = await account('https://reader.test', 'alice');
    await article(c, feed, '$feed/remote');
    final unrelated = await article(c, feed, '$feed/local');
    await seed(c, unrelated, reference: firstId);
    expect((await service.sync(config: config, accountId: c)).applied, 0);
  });

  test('merges across devices and accounts by stable article key', () async {
    final alice = await account('https://reader.test', 'alice');
    final bob = await account('https://reader.test', 'bob');
    const feedUrl = 'https://feed.test/rss';
    final a = await article(alice, feedUrl, '$feedUrl/a');
    final b = await article(alice, feedUrl, '$feedUrl/b');
    final c = await article(alice, feedUrl, '$feedUrl/c');
    await position(a, 0.4, 1000);
    await position(b, 0.6, 3000);
    await position(c, 0.2, 1000);

    await service.setEnabled(true, config: config, accountId: alice);
    final first = await service.sync(config: config, accountId: alice);
    expect(first, (applied: 0, total: 3));
    expect(adapter.files, hasLength(1));

    // Simulate a second device with the same service identity but other local
    // article IDs: /b is older locally, /c is newer.
    final otherAlice = await account('https://reader.test', 'alice');
    final b2 = await article(otherAlice, feedUrl, '$feedUrl/b');
    final c2 = await article(otherAlice, feedUrl, '$feedUrl/c');
    await position(b2, 0.5, 2000);
    await position(c2, 0.7, 2000);
    await service.setEnabled(true, config: config, accountId: otherAlice);
    final second = await service.sync(config: config, accountId: otherAlice);
    expect(second, (applied: 1, total: 3));
    final appliedB = await (db.select(db.readingPositions)
          ..where((row) => row.articleId.equals(b2)))
        .getSingle();
    expect(appliedB.fraction, 0.6);
    expect(appliedB.anchor, isNull);
    expect(appliedB.anchorOffset, 0);

    // Back on the first device: newer remote /c is applied by fraction only,
    // newer local /b is kept, and local-only /a is still uploaded.
    final third = await service.sync(config: config, accountId: alice);
    expect(third, (applied: 1, total: 3));
    final appliedC = await (db.select(db.readingPositions)
          ..where((row) => row.articleId.equals(c)))
        .getSingle();
    expect(appliedC.fraction, 0.7);
    expect(appliedC.anchor, isNull);
    expect(appliedC.anchorOffset, 0);
    expect(appliedC.updatedMs, 2000);
    final keptB = await (db.select(db.readingPositions)
          ..where((row) => row.articleId.equals(b)))
        .getSingle();
    expect(keptB.fraction, 0.6);

    // Bob has a separate remote file and is not touched by Alice's merge.
    final bobArticle = await article(bob, feedUrl, '$feedUrl/a');
    await position(bobArticle, 0.99, 9000);
    await service.setEnabled(true, config: config, accountId: bob);
    final bobSync = await service.sync(config: config, accountId: bob);
    expect(bobSync, (applied: 0, total: 1));
    expect(adapter.files, hasLength(2));
    final bobPosition = await (db.select(db.readingPositions)
          ..where((row) => row.articleId.equals(bobArticle)))
        .getSingle();
    expect(bobPosition.fraction, 0.99);
    final aliceFile = adapter.files.values.firstWhere(
        (value) => (jsonDecode(value)['positions'] as List).length == 3);
    final decoded = jsonDecode(aliceFile) as Map<String, dynamic>;
    final positions = decoded['positions'] as List;
    expect(positions, hasLength(3));
    final keyA = ReadingPositionSyncService.articleKey(feedUrl, '$feedUrl/a');
    final alicePosition = positions
        .cast<Map<String, dynamic>>()
        .firstWhere((entry) => entry['key'] == keyA);
    expect(alicePosition['fraction'], 0.4);
    expect(aliceFile, isNot(contains('feed.test')));
    expect(aliceFile, isNot(contains('private paragraph')));
    expect(aliceFile, isNot(contains('Article title')));
    expect(aliceFile, isNot(contains('secret')));
    for (final entry in positions) {
      expect((entry as Map).keys.toSet(),
          {'key', 'fraction', 'readerView', 'updatedMs'});
    }
  });

  test(
      'receives unseen positions after a successful PUT and respects local changes',
      () async {
    const feed = 'https://feed.test/rss';
    final source = await account('', 'alice');
    final target = await account('', 'alice');
    for (final id in [source, target]) {
      await service.setEnabled(true, config: config, accountId: id);
    }
    for (final slug in ['new', 'finished', 'reading', 'tie']) {
      final id = await article(source, feed, '$feed/$slug');
      await position(id, .8, 2000);
    }
    await service.sync(config: config, accountId: source);
    final unseen = await article(target, feed, '$feed/new');
    final finished = await article(target, feed, '$feed/finished');
    final reading = await article(target, feed, '$feed/reading');
    final tie = await article(target, feed, '$feed/tie');
    await position(tie, .5, 2000);
    await db.customStatement(
        'INSERT INTO reading_history(article_id,day,opened_ms) VALUES (?, ?, ?)',
        [finished, '2026-01-01', 3000]);
    adapter.putStatus = 503;
    await expectLater(service.sync(config: config, accountId: target),
        throwsA(isA<DioException>()));
    expect((await db.select(db.readingPositions).get()).map((p) => p.articleId),
        isNot(contains(unseen)));
    adapter.putStatus = null;
    adapter.onPut = () => position(reading, .4, 3000);
    expect(await service.sync(config: config, accountId: target),
        (applied: 2, total: 4));
    final rows = {
      for (final p in await db.select(db.readingPositions).get()) p.articleId: p
    };
    expect(rows[unseen]?.fraction, .8);
    expect(rows[unseen]?.anchor, isNull);
    expect(rows[finished], isNull);
    expect(rows[reading]?.fraction, .4);
    expect(rows[tie]?.fraction, .8);
  });

  test('requires conditional creation, strong ETags and no redirects',
      () async {
    final id = await account('', 'alice');
    await service.setEnabled(true, config: config, accountId: id);
    Future<ReadingPositionSyncResult> sync() =>
        service.sync(config: config, accountId: id);
    for (final code in [199, 302, 307, 500]) {
      adapter.getStatus = code;
      await expectLater(sync(), throwsA(isA<DioException>()));
    }
    expect(adapter.requests.every((r) => r.method == 'GET'), isTrue);
    adapter.getStatus = null;
    await sync();
    expect(adapter.requests.last.headers['if-none-match'], '*');
    final uri = adapter.files.keys.single;
    expect(uri, isNot(contains('alice')));
    adapter.etags.clear();
    for (final invalid in [null, 'W/"weak"', '*', 'invalid']) {
      if (invalid != null) adapter.etags[uri] = invalid;
      await expectLater(sync(), throwsFormatException);
      expect(adapter.requests.last.method, 'GET');
    }
    adapter.etags[uri] = '"ok"';
    for (final code in [199, 301, 308, 500]) {
      adapter.putStatus = code;
      await expectLater(sync(), throwsA(isA<DioException>()));
      expect(adapter.requests.last.headers['if-match'], '"ok"');
    }
    expect(adapter.requests.every((r) => !r.followRedirects), isTrue);
  });

  test('keeps local positions when offline and retries conditional writes',
      () async {
    final accountId = await account('https://reader.test', 'alice');
    await service.setEnabled(true, config: config, accountId: accountId);
    const feedUrl = 'https://feed.test/rss';
    final item = await article(accountId, feedUrl, '$feedUrl/a');
    await position(item, 0.5, 1000);

    adapter.failGet = true;
    await expectLater(
      service.sync(config: config, accountId: accountId),
      throwsA(isA<DioException>()),
    );
    expect(await db.select(db.readingPositions).get(), hasLength(1));
    adapter.failGet = false;

    // Another device creates the resource between our initial 404 and PUT.
    final second = await article(accountId, feedUrl, '$feedUrl/b');
    adapter.onPut = () async {
      adapter.onPut = null;
      final uri = adapter.requests.last.uri.toString();
      adapter.files[uri] = jsonEncode({
        'format': 1,
        'kind': 'reading_positions',
        'positions': [
          {
            'key': ReadingPositionSyncService.articleKey(feedUrl, '$feedUrl/b'),
            'fraction': .6,
            'readerView': false,
            'updatedMs': 2000,
          }
        ],
      });
      adapter.etags[uri] = '"other-device"';
    };
    final result = await service.sync(config: config, accountId: accountId);
    expect(result, (applied: 1, total: 2));
    final puts = adapter.requests.where((r) => r.method == 'PUT');
    expect(puts, hasLength(2));
    expect(puts.first.headers['if-none-match'], '*');
    expect(puts.last.headers['if-match'], '"other-device"');
    expect(jsonDecode(adapter.files.values.single)['positions'], hasLength(2));
    expect(
        (await (db.select(db.readingPositions)
                  ..where((p) => p.articleId.equals(second)))
                .getSingle())
            .fraction,
        .6);
  });

  test('ignores malformed remote entries and rejects other file formats',
      () async {
    final accountId = await account('https://reader.test', 'alice');
    await service.setEnabled(true, config: config, accountId: accountId);
    const feedUrl = 'https://feed.test/rss';
    final item = await article(accountId, feedUrl, '$feedUrl/a');
    await position(item, 0.5, 1000);

    final initial = await service.sync(config: config, accountId: accountId);
    expect(initial.total, 1);
    final fileUri = adapter.files.keys.single;
    final goodKey =
        ReadingPositionSyncService.articleKey(feedUrl, '$feedUrl/a');
    final badKey = ReadingPositionSyncService.articleKey(feedUrl, '$feedUrl/b');
    adapter.files[fileUri] = jsonEncode({
      'format': 1,
      'kind': 'reading_positions',
      'positions': [
        {
          'key': badKey,
          'fraction': 2.0,
          'readerView': false,
          'updatedMs': 9000
        },
        {
          'key': 'not-a-hash',
          'fraction': 0.4,
          'readerView': true,
          'updatedMs': 9000
        },
        {
          'key': goodKey,
          'fraction': 0.8,
          'readerView': true,
          'updatedMs': 2000
        },
      ],
    });
    final merged = await service.sync(config: config, accountId: accountId);
    expect(merged, (applied: 1, total: 1));
    final stored = await (db.select(db.readingPositions)
          ..where((row) => row.articleId.equals(item)))
        .getSingle();
    expect(stored.fraction, 0.8);
    expect(stored.readerView, isTrue);

    adapter.files[fileUri] = jsonEncode({'format': 99});
    await expectLater(
      service.sync(config: config, accountId: accountId),
      throwsA(isA<FormatException>()),
    );
    final kept = await (db.select(db.readingPositions)
          ..where((row) => row.articleId.equals(item)))
        .getSingle();
    expect(kept.fraction, 0.8);
  });

  test(
      'explicit identity enables local and username-less accounts across devices',
      () async {
    const feedUrl = 'https://feed.test/rss';
    final localA = await account('', '', serviceType: 0);
    await expectLater(
        service.setEnabled(true, config: config, accountId: localA),
        throwsStateError);
    await service.setIdentity('home-local', accountId: localA);
    expect(await service.configuredIdentity(localA), 'home-local');
    await service.setEnabled(true, config: config, accountId: localA);
    final a = await article(localA, feedUrl, '$feedUrl/a');
    await position(a, .3, 1000);
    expect(await service.sync(config: config, accountId: localA),
        (applied: 0, total: 1));
    final uri = adapter.files.keys.single;
    expect(uri, isNot(contains('home-local')));
    expect(adapter.files[uri], isNot(contains('home-local')));

    final localB = await account('', '', serviceType: 0);
    await service.setIdentity('home-local', accountId: localB);
    await service.setEnabled(true, config: config, accountId: localB);
    final b = await article(localB, feedUrl, '$feedUrl/a');
    expect(await service.sync(config: config, accountId: localB),
        (applied: 1, total: 1));
    expect(
        (await (db.select(db.readingPositions)
                  ..where((row) => row.articleId.equals(b)))
                .getSingle())
            .fraction,
        .3);

    final noUser = await account('https://reader.test', '');
    await service.setIdentity('reader-no-user', accountId: noUser);
    await service.setEnabled(true, config: config, accountId: noUser);
    expect(await service.isEnabled(noUser, config: config), isTrue);
  });

  test('changing explicit identity or server revokes authorization', () async {
    final accountId = await account('https://reader.test', '');
    await expectLater(service.setIdentity('line\nbreak', accountId: accountId),
        throwsArgumentError);
    await service.setIdentity('first', accountId: accountId);
    await service.setEnabled(true, config: config, accountId: accountId);
    await service.setIdentity('second', accountId: accountId);
    expect(await service.isEnabled(accountId, config: config), isFalse);
    await expectLater(
        service.sync(config: config, accountId: accountId), throwsStateError);
    expect(adapter.requests, isEmpty);

    await service.setEnabled(true, config: config, accountId: accountId);
    expect(await service.isEnabled(accountId, config: config), isTrue);
    await (db.update(db.syncAccounts)..where((a) => a.id.equals(accountId)))
        .write(const SyncAccountsCompanion(
            serverUrl: Value('https://other.test')));
    expect(await service.isEnabled(accountId, config: config), isFalse);
    await expectLater(
        service.sync(config: config, accountId: accountId), throwsStateError);

    await (db.update(db.syncAccounts)..where((a) => a.id.equals(accountId)))
        .write(const SyncAccountsCompanion(
            serverUrl: Value('https://reader.test')));
    expect(await service.isEnabled(accountId, config: config), isFalse);
  });

  test('auto sync deduplicates concurrent triggers and debounces reading end',
      () async {
    const feedUrl = 'https://feed.test/rss';
    final accountId = await account('https://reader.test', 'alice');
    await service.setEnabled(true,
        config: config, automatic: true, accountId: accountId);
    final item = await article(accountId, feedUrl, '$feedUrl/a');
    await position(item, .5, 1000);
    final gate = Completer<void>();
    var puts = 0;
    adapter.onPut = () {
      puts++;
      return puts == 1 ? gate.future : Future.value();
    };
    final auto = ReadingPositionAutoSync(
      service: service,
      loadConfig: () async => config,
      activeAccount: () async => accountId,
      debounce: const Duration(milliseconds: 30),
    );
    addTearDown(auto.dispose);

    final first = auto.syncNow();
    for (var i = 0; i < 100 && puts == 0; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    final second = auto.syncNow();
    final third = auto.syncNow();
    expect(identical(first, second), isTrue);
    expect(identical(first, third), isTrue);
    expect(adapter.requests.where((r) => r.method == 'GET'), hasLength(1));
    gate.complete();
    expect(await first, (applied: 0, total: 1));
    expect(puts, 1);

    final b = await article(accountId, feedUrl, '$feedUrl/b');
    await position(b, .4, 2000);
    final before = adapter.requests.length;
    await auto.readingEnded(accountId);
    await auto.readingEnded(accountId);
    expect(adapter.requests, hasLength(before));
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(adapter.requests.length, before + 2);
    expect(jsonDecode(adapter.files.values.single)['positions'], hasLength(2));
  });

  test('auto sync stays off until explicitly enabled and on active account',
      () async {
    final accountId = await account('https://reader.test', 'alice');
    final otherId = await account('https://reader.test', 'bob');
    final item = await article(
        accountId, 'https://feed.test/rss', 'https://feed.test/rss/a');
    await position(item, .5, 1000);
    var active = accountId;
    final auto = ReadingPositionAutoSync(
      service: service,
      loadConfig: () async => config,
      activeAccount: () async => active,
      debounce: const Duration(milliseconds: 30),
    );
    addTearDown(auto.dispose);
    expect(await auto.syncNow(), isNull);
    await auto.readingEnded(accountId);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(adapter.requests, isEmpty);

    await service.setEnabled(true,
        config: config, automatic: true, accountId: accountId);
    active = otherId;
    expect(await auto.syncNow(), isNull);
    expect(adapter.requests, isEmpty);

    active = accountId;
    expect(await auto.syncNow(), (applied: 0, total: 1));
  });

  testWidgets('lifecycle triggers startup and foreground only while mounted',
      (tester) async {
    final auto = _RecordingAutoSync([]);
    final container = ProviderContainer(overrides: [
      readingPositionAutoSyncProvider.overrideWithValue(auto),
    ]);
    container.listen(readingPositionLifecycleProvider, (_, __) {});
    await tester.pumpWidget(const SizedBox.shrink());
    expect(auto.syncs, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(auto.syncs, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(auto.syncs, 2);
    container.dispose();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(auto.syncs, 2);
  });

  test('reading store notifies auto sync after save and removal', () async {
    final accountId = await account('https://reader.test', 'alice');
    final item = await article(
        accountId, 'https://feed.test/rss', 'https://feed.test/rss/a');
    final calls = <int?>[];
    final container = ProviderContainer(overrides: [
      readingPositionAutoSyncProvider
          .overrideWithValue(_RecordingAutoSync(calls)),
    ]);
    addTearDown(container.dispose);
    final store = container.read(readingStoreProvider);
    await store.save(
      ReadingPosition(
        articleId: item,
        fraction: .5,
        anchor: 'private paragraph',
        anchorOffset: 12,
        readerView: false,
        updatedMs: 1000,
      ),
      accountId,
    );
    final saved = (await store.get(item))!;
    await store.save(saved.copyWith(updatedMs: 500, fraction: .1), accountId);
    expect(await store.get(item), saved);
    expect(calls, [accountId]);
    await store.remove(item);
    expect(calls, [accountId, accountId]);
  });
  test(
      'loaded null is isolated local mode and requires its own explicit opt-in',
      () async {
    const feed = 'https://feed.test/rss';
    final local = await article(null, feed, '$feed/local');
    await position(local, .25, 2000);
    final other = await account('', 'alice');
    await position(await article(other, feed, '$feed/private'), .5, 3000);
    var loaded = false;
    final auto = ReadingPositionAutoSync(
        service: service,
        loadConfig: () async => config,
        activeAccount: () async => null,
        isCurrent: (_) => loaded);
    addTearDown(auto.dispose);
    await service.setIdentity('desktop', accountId: null);
    await service.setEnabled(true, accountId: null, config: config);
    expect(await service.isEnabled(null, config: config, automatic: true),
        isFalse);
    loaded = true;
    expect(await auto.syncNow(), isNull);
    loaded = false;
    await service.setEnabled(true,
        accountId: null, config: config, automatic: true);
    expect(await auto.syncNow(), isNull);
    final error = ReadingPositionAutoSync(
        service: service,
        loadConfig: () async => config,
        activeAccount: () async => throw StateError('account unavailable'));
    addTearDown(error.dispose);
    expect(await error.syncNow(), isNull);
    expect(adapter.requests, isEmpty);
    loaded = true;
    expect(await auto.syncNow(), (applied: 0, total: 1));
    final body = adapter.files.values.single;
    expect(body,
        contains(ReadingPositionSyncService.articleKey(feed, '$feed/local')));
    expect(body, isNot(contains('desktop')));
    await db.customStatement(
        'DELETE FROM reading_positions WHERE article_id = ?', [local]);
    expect(await auto.syncNow(), (applied: 1, total: 1));
    expect(adapter.requests.where((r) => r.method == 'PUT'), hasLength(1));
    expect(
        (await (db.select(db.readingPositions)
                  ..where((p) => p.articleId.equals(local)))
                .getSingle())
            .fraction,
        .25);
  });

  test('explicit IDs cannot cross service, server, login or DAV destinations',
      () async {
    for (final id in [
      null,
      await account('', ''),
      await account('', '', serviceType: 2),
      await account('https://first.test', ''),
      await account('https://second.test', ''),
      await account('', 'alice')
    ]) {
      await service.setIdentity('same', accountId: id);
      expect(await service.isEnabled(id, config: config), isFalse);
      await service.setEnabled(true,
          accountId: id, config: config, automatic: true);
      await service.sync(config: config, accountId: id);
    }
    expect(adapter.files, hasLength(6));
    adapter.requests.clear();
    for (final other in [
      const WebDavConfig(url: 'https://other.test', username: 'alice'),
      const WebDavConfig(url: 'https://dav.example.com/Reeder', username: 'bob')
    ]) {
      await service.setEnabled(true,
          accountId: null, config: config, automatic: true);
      await expectLater(
          service.sync(config: other, accountId: null, automatic: true),
          throwsStateError);
      expect(await service.isEnabled(null, config: config), isFalse);
    }
    expect(adapter.requests, isEmpty);
  });

  test(
      'a switch during GET prevents publishing and a delayed save stays scoped',
      () async {
    final alice = await account('', 'alice');
    final bob = await account('', 'bob');
    for (final id in [alice, bob]) {
      await service.setEnabled(true,
          accountId: id, config: config, automatic: true);
    }
    var current = alice;
    final auto = ReadingPositionAutoSync(
        service: service,
        loadConfig: () async => config,
        activeAccount: () async => current,
        isCurrent: (id) => current == id,
        debounce: const Duration(milliseconds: 10));
    addTearDown(auto.dispose);
    await auto.readingEnded(alice);
    current = bob;
    await Future<void>.delayed(const Duration(milliseconds: 35));
    expect(adapter.requests, isEmpty);
    current = alice;
    adapter.onGet = () => current = bob;
    expect(await auto.syncNow(), isNull);
    expect(adapter.requests.single.method, 'GET');
  });

  test('deleted progress stays deleted and tombstones propagate to devices',
      () async {
    const feed = 'https://feed.test/rss';
    final source = await account('', 'alice');
    final target = await account('', 'alice');
    for (final id in [source, target]) {
      await service.setEnabled(true, config: config, accountId: id);
    }
    final a = await article(source, feed, '$feed/read');
    final old = DateTime.now().millisecondsSinceEpoch - 60000;
    await position(a, .5, old);
    await service.sync(config: config, accountId: source);
    final store = ReadingStore(db, () {});
    await store.remove(a);
    expect(await store.get(a), isNull);
    await service.sync(config: config, accountId: source);
    expect(await store.get(a), isNull);
    final payload = jsonDecode(adapter.files.values.single) as Map;
    expect(payload['positions'], isEmpty);
    final deleted = payload['deleted'] as List;
    expect(deleted, hasLength(1));
    expect((deleted.single as Map).keys.toSet(), {'key', 'deletedMs'});

    final b = await article(target, feed, '$feed/read');
    await position(b, .4, old);
    expect(await service.sync(config: config, accountId: target),
        (applied: 1, total: 0));
    expect(await store.get(b), isNull);
  });

  test('deletion concurrent with an in-flight sync is not resurrected',
      () async {
    const feed = 'https://feed.test/rss';
    final accountId = await account('', 'alice');
    await service.setEnabled(true, config: config, accountId: accountId);
    final item = await article(accountId, feed, '$feed/a');
    await position(item, .5, 1000);
    await service.sync(config: config, accountId: accountId);
    final store = ReadingStore(db, () {});
    adapter.onPut = () async {
      adapter.onPut = null;
      await store.remove(item);
    };
    await service.sync(config: config, accountId: accountId);
    expect(await store.get(item), isNull);
    await service.sync(config: config, accountId: accountId);
    expect(await store.get(item), isNull);
  });

  test('newer local progress beats a remote deletion and older deletion wins',
      () async {
    const feed = 'https://feed.test/rss';
    final accountId = await account('', 'alice');
    await service.setEnabled(true, config: config, accountId: accountId);
    final item = await article(accountId, feed, '$feed/a');
    final old = DateTime.now().millisecondsSinceEpoch - 60000;
    await position(item, .5, old);
    await service.sync(config: config, accountId: accountId);
    final uri = adapter.files.keys.single;
    final key = ReadingPositionSyncService.articleKey(feed, '$feed/a');
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.readingPositions).insertOnConflictUpdate(ReadingPosition(
          articleId: item,
          fraction: .7,
          anchor: null,
          anchorOffset: 0,
          readerView: false,
          updatedMs: now,
        ));
    adapter.files[uri] = jsonEncode({
      'format': 1,
      'kind': 'reading_positions',
      'positions': [],
      'deleted': [
        {'key': key, 'deletedMs': old + 1000}
      ],
    });
    expect(await service.sync(config: config, accountId: accountId),
        (applied: 0, total: 1));
    expect((await db.select(db.readingPositions).getSingle()).fraction, .7);
    final payload = jsonDecode(adapter.files[uri]!) as Map;
    expect(payload.containsKey('deleted'), isFalse);
    expect((payload['positions'] as List), hasLength(1));

    await db.customStatement(
        'UPDATE reading_positions SET updated_ms = ? WHERE article_id = ?',
        [old, item]);
    adapter.files[uri] = jsonEncode({
      'format': 1,
      'kind': 'reading_positions',
      'positions': [],
      'deleted': [
        {'key': key, 'deletedMs': now + 1000}
      ],
    });
    expect(await service.sync(config: config, accountId: accountId),
        (applied: 1, total: 0));
    expect(await db.select(db.readingPositions).get(), isEmpty);
    expect(
        (await db
                .customSelect(
                    'SELECT deleted_ms FROM reading_position_tombstones')
                .getSingle())
            .read<int>('deleted_ms'),
        now + 1000);
  });

  test('sync rejects oversized downloads and releases hung automatic requests',
      () async {
    final accountId = await account('', 'alice');
    final short = ReadingPositionSyncService(
      dio: Dio()..httpClientAdapter = adapter,
      storage: storage,
      db: db,
      timeout: const Duration(milliseconds: 80),
    );
    await short.setEnabled(true, config: config, accountId: accountId);
    expect(short.timeout, const Duration(milliseconds: 80));
    final item = await article(
        accountId, 'https://feed.test/rss', 'https://feed.test/rss/a');
    await position(item, .5, 1000);
    await short.sync(config: config, accountId: accountId);
    final uri = adapter.files.keys.single;
    adapter.etags[uri] = '"big"';
    adapter.files[uri] = 'x' * (ReadingPositionSyncService.maxFileBytes + 1);
    await expectLater(short.sync(config: config, accountId: accountId),
        throwsFormatException);
    adapter.files.remove(uri);
    adapter.etags.remove(uri);

    await short.setEnabled(true,
        config: config, accountId: accountId, automatic: true);
    adapter.hangGet = true;
    final auto = ReadingPositionAutoSync(
      service: short,
      loadConfig: () async => config,
      activeAccount: () async => accountId,
    );
    addTearDown(auto.dispose);
    final started = DateTime.now();
    expect(await auto.syncNow(), isNull);
    expect(DateTime.now().difference(started),
        lessThan(const Duration(seconds: 2)));
    adapter.hangGet = false;
    expect(await auto.syncNow(), isA<ReadingPositionSyncResult>());
  });
}
