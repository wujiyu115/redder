import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/services/remote_opml_service.dart';
import 'package:reeder/features/article_detail/widgets/article_link_preview_fetch.dart';

const _list = 'https://example.org/list';
const _one = 'https://news.example.org/feed';
const _two = 'https://other.example.org/feed';
const _rss = '<rss version="2.0"><channel><title>News</title><item>'
    '<title>Local item</title><link>https://news.example.org/story</link>'
    '</item></channel></rss>';

LinkPreviewResponse _ok(String content) =>
    LinkPreviewResponse(statusCode: 200, body: utf8.encode(content));
LinkPreviewResponse _opml(List<String> urls) =>
    _ok('<opml><body><outline text="Group">'
        '${urls.map((url) => '<outline text="Title" xmlUrl="$url"/>').join()}'
        '</outline></body></opml>');
LinkPreviewResponse _redirect(String target) =>
    LinkPreviewResponse(statusCode: 302, body: Uint8List(0), location: target);

class _Transport implements LinkPreviewTransport {
  final requests = <String>[];
  final responses = <LinkPreviewResponse>[];
  final addresses = <String>[];
  final limits = <int>[];
  void Function()? onRequest;
  Completer<void>? pauseNext;

  @override
  Future<LinkPreviewResponse> get(Uri url,
      {required InternetAddress address,
      required int maxBytes,
      required String acceptHeader,
      required Duration timeout}) async {
    requests.add(url.toString());
    addresses.add(address.address);
    limits.add(maxBytes);
    final response = responses.removeAt(0);
    final pause = pauseNext;
    pauseNext = null;
    onRequest?.call();
    if (pause != null) await pause.future;
    return response;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Transport transport;
  late RemoteOpmlService service;
  late AppDatabase db;
  late bool local;
  late DateTime now;
  final notifications = <(int, int)>[];

  Future<RemoteOpmlList> tracked([String url = _list]) async =>
      (await service.watchLists().first).singleWhere((l) => l.url == url);

  Future<void> runDue() => service.checkDue(notify: (id, count, current) async {
        if (await current()) notifications.add((id, count));
      });
  final public = InternetAddress('8.8.8.8');
  final private = InternetAddress('10.0.0.1');

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
    local = true;
    now = DateTime.utc(2026, 1, 1);
    notifications.clear();
    transport = _Transport();
    service = RemoteOpmlService(
        now: () => now,
        isLocal: () => local,
        transport: transport,
        resolve: (host) async => [
              public,
              if (host == 'mixed.example.org') private,
            ]);
  });
  tearDown(AppDatabase.shutdown);

  test('checks only opted-in lists daily and acknowledges manual previews',
      () async {
    await db.customStatement(
        'INSERT INTO feeds (title, feed_url, account_id, created_at, updated_at) VALUES '
        "('Other account','$_two',9,1,1),('Local','$_one',NULL,1,1)");
    const reviewed = 'https://example.org/reviewed';
    const fresh = 'https://example.org/new';
    transport.responses.addAll([
      _opml([reviewed]),
      _opml([]),
      _opml([
        reviewed,
        _one,
        _two,
        '$_two#x',
        'https://127.0.0.1/rss',
        '$_one?token=secret'
      ]),
      _opml([_two, reviewed]),
      _opml([reviewed, _two, fresh]),
      _opml([reviewed, _two, fresh]),
      _opml([reviewed, _two, fresh]),
    ]);
    final preview = await service.check(_list, add: true);
    await service.check('$_list/other', add: true);
    expect((await tracked()).enabled, isFalse);
    await runDue();
    expect(transport.requests, hasLength(2));
    await service.setEnabled(await tracked(), true);
    await runDue();
    expect(notifications, [(preview.trackingId, 1)]);
    expect((await tracked()).pendingCount, 1);
    expect(transport.requests, [_list, '$_list/other', _list]);
    now = now.add(const Duration(hours: 23));
    await runDue();
    expect(transport.requests, hasLength(3));
    now = now.add(const Duration(hours: 1));
    await runDue();
    expect(notifications, hasLength(1));
    expect((await tracked()).pendingCount, 1);
    now = now.add(const Duration(days: 1));
    await runDue();
    expect(notifications, [(preview.trackingId, 1), (preview.trackingId, 1)]);
    expect((await tracked()).pendingCount, 2);
    expect((await service.check(_list)).additions, hasLength(3));
    expect((await tracked()).pendingCount, 0);
    now = now.add(const Duration(days: 1));
    await runDue();
    expect(notifications, hasLength(2));
    expect((await tracked()).pendingCount, 0);
    expect(transport.requests.skip(2), everyElement(_list));
    expect(transport.responses, isEmpty);
    expect(await db.select(db.feeds).get(), hasLength(2));
    expect(
        (await db.select(db.homeEntries).get()).map((row) => row.name).join(),
        isNot(contains(_two)));
  });

  test(
      'legacy lists stay off until enabled and removal clears the pending hint',
      () async {
    final id = await db
        .into(db.homeEntries)
        .insert(HomeEntriesCompanion.insert(scope: 0, name: 'opml:$_list'));
    await runDue();
    expect(transport.requests, isEmpty);
    await service.setEnabled(await tracked(), true);
    transport.responses.addAll([
      _opml([_one]),
      _opml([]),
      _opml([_one])
    ]);
    for (final count in [1, 0, 1]) {
      await runDue();
      expect((await tracked()).pendingCount, count);
      now = now.add(const Duration(days: 1));
    }
    expect(notifications, [(id, 1), (id, 1)]);
  });

  test('headless checks reject active sync accounts and drop stale results',
      () async {
    transport.responses.addAll([
      _opml([]),
      _opml([_one]),
      _opml([_one])
    ]);
    await service.check(_list, add: true);
    await service.setEnabled(await tracked(), true);
    Future<void> activate() => db.customStatement(
        'INSERT INTO sync_accounts (service_type, is_active, created_at) VALUES (1,1,1)');
    await activate();
    await runDue();
    expect(transport.requests, [_list]);
    await db.delete(db.syncAccounts).go();
    final started = Completer<void>();
    final pause = transport.pauseNext = Completer<void>();
    transport.onRequest = started.complete;
    final pending = runDue();
    await started.future;
    await runDue();
    expect(transport.requests, [_list, _list]);
    await activate();
    pause.complete();
    await pending;
    await db.delete(db.syncAccounts).go();
    expect(notifications, isEmpty);
    expect((await tracked()).pendingCount, 0);
    transport.onRequest = null;
    now = now.add(const Duration(minutes: 15));
    await runDue();
    expect(notifications, hasLength(1));
  });

  test(
      'stopping or disabling even briefly invalidates scheduled work and alerts',
      () async {
    transport.responses.addAll([
      _opml([]),
      _opml([_one]),
      _opml([_one]),
      _opml([]),
      _opml([_two])
    ]);
    await service.check(_list, add: true);
    await service.setEnabled(await tracked(), true);
    for (final stop in [false, true]) {
      final started = Completer<void>();
      final pause = transport.pauseNext = Completer<void>();
      transport.onRequest = started.complete;
      final pending = runDue();
      await started.future;
      transport.onRequest = null;
      if (stop) {
        await service.stop(_list);
        expect(await db.select(db.homeEntries).get(), isEmpty);
        await service.check(_list, add: true);
      } else {
        await service.setEnabled(await tracked(), false);
      }
      await service.setEnabled(await tracked(), true);
      pause.complete();
      await pending;
      expect(notifications, isEmpty);
      expect((await tracked()).pendingCount, 0);
    }
    final started = Completer<Future<bool> Function()>();
    final finish = Completer<void>();
    final delivery = service.checkDue(notify: (id, count, current) async {
      started.complete(current);
      await finish.future;
    });
    final stillCurrent = await started.future;
    expect(await stillCurrent(), isTrue);
    await service.setEnabled(await tracked(), false);
    expect(await stillCurrent(), isFalse);
    finish.complete();
    await delivery;
    expect(await service.hasActiveChecks(), isFalse);
    expect((await tracked()).pendingCount, 0);
  });

  test('only enabled local tracked lists count as active checks', () async {
    transport.responses.add(_opml([]));
    final list = await service.check(_list, add: true);
    await db.into(db.homeEntries).insert(HomeEntriesCompanion.insert(
        scope: 9, name: 'opml-watch:${list.trackingId}:[0,[],[]]'));
    await db.into(db.homeEntries).insert(HomeEntriesCompanion.insert(
        scope: 0, name: 'opml-watch:999:[0,[],[]]'));
    expect(await service.hasActiveChecks(), isFalse);
    await service.setEnabled(await tracked(), true);
    expect(await service.hasActiveChecks(), isTrue);
    local = false;
    expect(await service.hasActiveChecks(), isFalse);
    local = true;
    await service.stop(_list);
    expect(await service.hasActiveChecks(), isFalse);
  });

  test(
      'failed delivery retries only unsent feeds after restart without downloading again',
      () async {
    transport.responses.addAll([
      _opml([]),
      _opml([_one]),
      _opml([_one, _two]),
      _opml([_one, _two])
    ]);
    final list = await service.check(_list, add: true);
    await service.setEnabled(await tracked(), true);
    await runDue();
    expect(notifications, [(list.trackingId, 1)]);
    now = now.add(const Duration(days: 1));
    var attempts = 0;
    await service.checkDue(notify: (_, __, ___) async {
      attempts++;
      throw StateError('scheduler disposed');
    });
    expect(attempts, 1);
    expect((await tracked()).pendingCount, 2);
    service = RemoteOpmlService(
        isLocal: () => local,
        now: () => now,
        transport: transport,
        resolve: (_) async => [public]);
    now = now.add(const Duration(minutes: 14));
    await runDue();
    expect(notifications, hasLength(1));
    now = now.add(const Duration(minutes: 1));
    await db.customStatement(
        'INSERT INTO sync_accounts (service_type, is_active, created_at) VALUES (1,1,1)');
    expect(await service.hasActiveChecks(), isFalse);
    await runDue();
    expect(notifications, hasLength(1));
    await db.delete(db.syncAccounts).go();
    await Future.wait([runDue(), runDue()]);
    expect(notifications, [(list.trackingId, 1), (list.trackingId, 1)]);
    expect((await tracked()).pendingCount, 2);
    now = now.add(const Duration(minutes: 15));
    await runDue();
    expect(transport.requests, hasLength(3));
    now = now.add(const Duration(hours: 23, minutes: 30));
    await runDue();
    expect(transport.requests, hasLength(4));
    expect(notifications, hasLength(2));
  });

  test(
      'rechecks drop removed unsent feeds, merge new ones and respect manual review',
      () async {
    const extra = 'https://example.org/extra';
    transport.responses.addAll([
      _opml([]),
      _opml([_one, _two]),
      _opml([_two, extra]),
      _opml([_two, extra])
    ]);
    await service.check(_list, add: true);
    await service.setEnabled(await tracked(), true);
    final attempts = <int>[];
    for (var day = 0; day < 2; day++) {
      await service.checkDue(notify: (_, count, __) async {
        attempts.add(count);
        throw StateError('denied');
      });
      if (day == 0) now = now.add(const Duration(days: 1));
    }
    expect(attempts, [2, 2]);
    expect((await tracked()).pendingCount, 2);
    await service.check(_list);
    now = now.add(const Duration(minutes: 15));
    await runDue();
    expect(notifications, isEmpty);
    expect((await tracked()).pendingCount, 0);
    expect(transport.requests, hasLength(4));
  });

  test('a retry cannot acknowledge or restore a disabled and re-enabled watch',
      () async {
    transport.responses.addAll([
      _opml([]),
      _opml([_one]),
      _opml([_one])
    ]);
    await service.check(_list, add: true);
    await service.setEnabled(await tracked(), true);
    await service.checkDue(
        notify: (_, __, ___) async => throw StateError('unavailable'));
    now = now.add(const Duration(minutes: 15));
    final checks = <bool>[];
    await service.checkDue(notify: (_, __, current) async {
      checks.add(await current());
      await service.setEnabled(await tracked(), false);
      await service.setEnabled(await tracked(), true);
      checks.add(await current());
    });
    expect(checks, [true, false]);
    await runDue();
    expect(transport.requests, hasLength(3));
    expect(notifications, isEmpty);
    expect((await tracked()).pendingCount, 0);
  });

  test(
      'batches due lists and isolates unsafe redirects and notification failures',
      () async {
    transport.responses.addAll([
      _opml([]),
      _opml([]),
      _opml([]),
      _redirect('https://127.0.0.1/private'),
      _opml([_one]),
      _opml([_two])
    ]);
    for (final list in [_list, '$_list/b', '$_list/c']) {
      await service.check(list, add: true);
      await service.setEnabled(await tracked(list), true);
    }
    var attempted = 0;
    await service.checkDue(notify: (_, __, ___) async {
      attempted++;
      throw StateError('denied');
    });
    expect(attempted, 1);
    expect(transport.requests, hasLength(5));
    await runDue();
    expect(transport.requests.skip(3).toSet(), {_list, '$_list/b', '$_list/c'});
    expect(notifications, hasLength(1));
    expect((await service.watchLists().first).map((l) => l.pendingCount),
        unorderedEquals([0, 1, 1]));
    expect(await db.select(db.feeds).get(), isEmpty);
  });

  test(
      'previews only new local feeds, imports selected snapshot once and never prunes',
      () async {
    await db.customStatement(
        'INSERT INTO feeds (title, feed_url, account_id, created_at, updated_at) VALUES '
        "('Other account','$_one',9,1,1),('Local','$_two',NULL,1,1)");
    await db
        .into(db.homeEntries)
        .insert(HomeEntriesCompanion.insert(scope: 9, name: 'opml:$_list'));
    const third = 'https://another.example.org/rss';
    transport.responses.add(_opml([
      _one,
      '$_one#new',
      _two,
      third,
      'http://example.org',
      'https://127.0.0.1/rss',
      'https://user:secret@example.org/',
      'file:///tmp/feed',
    ]));
    final preview = await service.check(_list, add: true);
    expect(preview.additions.map((e) => e.feedUrl), [_one, third]);
    expect(transport.requests, [_list]);
    expect(await service.lists(), [_list]);
    expect(await db.select(db.feeds).get(), hasLength(2));
    transport.responses.add(_ok(_rss));
    expect(
        await service
            .importSelected(preview, {_one, 'https://unlisted.example.org'}),
        1);
    expect(await service.importSelected(preview, {_one}), 0);
    expect(transport.requests, [_list, _one]);
    expect(transport.limits,
        [RemoteOpmlService.maxBytes, 2 * RemoteOpmlService.maxBytes]);
    final item = await db.select(db.feedItems).getSingle();
    expect(item.title, 'Local item');
    expect(item.accountId, isNull);
    transport.responses.add(_opml([third]));
    final next = await service.check(_list);
    expect(next.additions.single.feedUrl, third);
    await service.stop(_list);
    expect(await service.lists(), isEmpty);
    expect((await db.select(db.homeEntries).getSingle()).scope, 9);
    expect(await service.importSelected(next, {third}), 0);
    expect(await db.select(db.feeds).get(), hasLength(3));
    expect(await db.select(db.feedItems).get(), hasLength(1));
  });

  test('replacing tracking invalidates old previews before and during import',
      () async {
    transport.responses.addAll([
      _opml([_one]),
      _ok(_rss),
      _opml([_one]),
      _ok(_rss)
    ]);
    final original = await service.check(_list, add: true);
    expect(
        original.trackingId,
        (await (db.select(db.homeEntries)
                  ..where((r) => r.name.equals('opml:$_list')))
                .getSingle())
            .id);
    final started = Completer<void>();
    final pause = transport.pauseNext = Completer<void>();
    transport.onRequest = started.complete;
    final pending = service.importSelected(original, {_one});
    await started.future;
    transport.onRequest = null;
    await service.stop(_list);
    final replacement = await service.check(_list, add: true);
    expect(replacement.trackingId, isNot(original.trackingId));
    pause.complete();
    expect(await pending, 0);
    expect(await service.importSelected(original, {_one}), 0);
    expect(await db.select(db.feeds).get(), isEmpty);
    expect(transport.requests, [_list, _one, _list]);
    expect(await service.importSelected(replacement, {_one}), 1);
  });

  test('in-flight check cannot attach the old response to a replacement list',
      () async {
    transport.responses.addAll([
      _opml([]),
      _opml([_one]),
      _opml([_two])
    ]);
    await service.check(_list, add: true);
    final started = Completer<void>();
    final pause = transport.pauseNext = Completer<void>();
    transport.onRequest = started.complete;
    final pending = service.check(_list);
    await started.future;
    transport.onRequest = null;
    await service.stop(_list);
    final fresh = await service.check(_list, add: true);
    pause.complete();
    await expectLater(pending, throwsStateError);
    expect(fresh.additions.single.feedUrl, _two);
  });

  test(
      'filters sensitive feed keys including redirects and keeps normal RSS queries',
      () async {
    const normal = '$_one?feed=rss2&author=42';
    transport.responses.addAll([
      _opml([
        normal.replaceAll('&', '&amp;'),
        _two,
        for (final key in [
          'token',
          'access_token',
          '%61Pi-Key',
          'auth',
          'password',
          'X-Amz-Signature',
          'secret',
          'key'
        ])
          '$_one?$key=private',
      ]),
      _ok(_rss),
      _redirect('/rss?access%5Ftoken=secret'),
    ]);
    final preview = await service.check(_list, add: true);
    expect(preview.additions.map((item) => item.feedUrl), [normal, _two]);
    expect(await service.importSelected(preview, {normal, _two}), 1);
    expect(transport.requests, [_list, normal, _two]);
    expect((await db.select(db.feeds).getSingle()).feedUrl, normal);
  });

  test(
      'rejects empty RSS and Atom shells while accepting metadata-only and item-only feeds',
      () async {
    final urls = [for (var i = 0; i < 5; i++) '$_one/$i'];
    transport.responses.addAll([
      _opml(urls),
      _ok('<rss version="2.0"><channel/></rss>'),
      _ok('<feed xmlns="http://www.w3.org/2005/Atom"/>'),
      _ok('<rss version="2.0"><channel><title>  </title></channel></rss>'),
      _ok('<rss version="2.0"><channel><title>Weekly</title></channel></rss>'),
      _ok('<rss version="2.0"><channel><item><title>Story</title><link>https://example.org/story</link></item></channel></rss>'),
    ]);
    final preview = await service.check(_list, add: true);
    expect(await service.importSelected(preview, urls.toSet()), 2);
    expect((await db.select(db.feeds).get()).map((row) => row.feedUrl),
        urls.skip(3));
  });

  test(
      'rejects credentials, query secrets, private and mixed destinations before GET',
      () async {
    for (final url in [
      'file:///etc/passwd',
      'http://example.org/',
      'https://user:p@example.org/',
      '$_list?access_token=secret',
      '$_list?%61pi_key=x',
      'https://localhost/list',
      'https://[::1]/',
      'https://[::ffff:127.0.0.1]/',
      'https://169.254.169.254/',
      'https://mixed.example.org/list',
    ]) {
      await expectLater(service.check(url, add: true), throwsFormatException,
          reason: url);
    }
    expect(transport.requests, isEmpty);
    expect(await service.lists(), isEmpty);
  });

  test(
      'pins a fresh verified IP on every redirect and stops after three redirects',
      () async {
    var calls = 0;
    final pinned = RemoteOpmlService(
        isLocal: () => true,
        transport: transport,
        resolve: (_) async =>
            [calls++ == 0 ? public : InternetAddress('2606:4700:4700::1111')]);
    transport.responses.addAll([_redirect('/second'), _opml([])]);
    await pinned.check(_list, add: true);
    expect(transport.requests, [_list, 'https://example.org/second']);
    expect(transport.addresses, ['8.8.8.8', '2606:4700:4700::1111']);
    for (final target in [
      'http://example.org/',
      '/?sig=a',
      'https://mixed.example.org/',
      '//192.168.1.1/'
    ]) {
      transport.responses.add(_redirect(target));
      await expectLater(service.check(_list), throwsFormatException);
    }
    transport.responses.addAll(List.filled(4, _redirect('/loop')));
    await expectLater(service.check(_list), throwsFormatException);
    expect(transport.requests, hasLength(10));
    expect(await service.lists(), [_list]);
  });

  test(
      'checks feed DNS and redirects after confirmation, skipping unsafe and oversized feeds',
      () async {
    final urls = [
      'https://mixed.example.org/rss',
      _one,
      _two,
      'https://safe.example.org/feed'
    ];
    transport.responses.addAll([
      _opml(urls),
      _redirect('https://[::1]/private'),
      LinkPreviewResponse(
          statusCode: 200, body: Uint8List(2 * RemoteOpmlService.maxBytes + 1)),
      _ok(_rss),
    ]);
    final preview = await service.check(_list, add: true);
    expect(transport.requests, [_list]);
    expect(await service.importSelected(preview, urls.toSet()), 1);
    expect((await db.select(db.feeds).getSingle()).feedUrl, urls.last);
    expect(transport.requests, [_list, _one, _two, urls.last]);
  });

  test(
      'malformed, excessive and empty non-OPML documents cannot create tracking rows',
      () async {
    for (final response in [
      _ok('<html><body/></html>'),
      _ok('<opml/>'),
      _ok('<opml><body>'),
      _ok('<!DOCTYPE opml><opml><body/></opml>'),
      _ok('<opml><body>${'<outline>' * 65}${'</outline>' * 65}</body></opml>'),
      _opml(List.filled(201, _one)),
      _ok('<opml><body>${'<outline/>' * 1001}</body></opml>'),
      LinkPreviewResponse(
          statusCode: 200, body: Uint8List(RemoteOpmlService.maxBytes + 1)),
    ]) {
      transport.responses.add(response);
      await expectLater(service.check(_list, add: true), throwsFormatException);
    }
    expect(await service.lists(), isEmpty);
  });

  test('bounds DNS time and rejects account switches during add and import',
      () async {
    final slow = RemoteOpmlService(
        isLocal: () => true,
        transport: transport,
        resolve: (_) => Completer<List<InternetAddress>>().future,
        timeout: const Duration(milliseconds: 15));
    await expectLater(
        slow.check(_list, add: true), throwsA(isA<TimeoutException>()));
    expect(transport.requests, isEmpty);
    transport.responses.addAll([
      _opml([_one]),
      _opml([_one]),
      _ok(_rss)
    ]);
    transport.onRequest = () => local = false;
    await expectLater(service.check(_list, add: true), throwsStateError);
    await expectLater(service.lists(), throwsStateError);
    await expectLater(service.stop(_list), throwsStateError);
    local = true;
    expect(await service.lists(), isEmpty);
    transport.onRequest = null;
    final preview = await service.check(_list, add: true);
    transport.onRequest = () => local = false;
    await expectLater(
        service.importSelected(preview, {_one}), throwsStateError);
    expect(await db.select(db.feeds).get(), isEmpty);
  });
}
