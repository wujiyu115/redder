import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/datasources/local/sync_local_ds.dart';
import 'package:reeder/data/datasources/remote/feedbin_remote_ds.dart';
import 'package:reeder/data/services/sync/feedbin_sync_service.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import 'package:reeder/data/services/sync/sync_queue.dart';

FeedbinSubscription _subscription(String id, String feed) =>
    FeedbinSubscription(
        id: id,
        feedId: feed,
        title: feed,
        feedUrl: 'https://example.org/$feed');

class _Feedbin extends Fake implements FeedbinRemoteDataSource {
  var subscriptions = [_subscription('2', '1'), _subscription('1', '2')];
  final taggings = [
    const FeedbinTagging(id: '7', feedId: '1', name: 'old'),
    const FeedbinTagging(id: '8', feedId: '2', name: 'old'),
  ];
  final writes = <String>[];
  bool failCreate = false;
  bool failDelete = false;
  bool badResponse = false;

  bool failLookup = false;

  @override
  Future<List<FeedbinSubscription>> getSubscriptions() async {
    if (failLookup) throw StateError('failed lookup');
    return subscriptions;
  }

  @override
  Future<void> deleteSubscription(String subscriptionId) async {
    writes.add('remove $subscriptionId');
    if (failDelete) throw StateError('lost response');
  }

  @override
  Future<FeedbinSubscription> updateSubscription(
      {required String subscriptionId, String? title}) async {
    writes.add('rename $subscriptionId $title');
    return subscriptions.singleWhere((s) => s.id == subscriptionId);
  }

  @override
  Future<List<FeedbinTagging>> getTaggings() async => List.of(taggings);

  @override
  Future<FeedbinTagging> createTagging(
      {required String name, required int feedId}) async {
    writes.add('create $feedId $name');
    if (failCreate) throw StateError('failed create');
    final result = FeedbinTagging(
        id: '9', feedId: badResponse ? '2' : '$feedId', name: name);
    taggings.add(result);
    return result;
  }

  @override
  Future<void> deleteTagging(String taggingId) async {
    writes.add('delete $taggingId');
    if (failDelete) throw StateError('failed delete');
    taggings.removeWhere((t) => t.id == taggingId);
  }
}

void main() {
  late _Feedbin remote;
  late FeedbinSyncService service;
  setUp(() {
    remote = _Feedbin();
    service = FeedbinSyncService(remoteDataSource: remote);
  });

  test('crossed feed and subscription IDs target only the current subscription',
      () async {
    final feeds = await service.getFeeds();
    expect(feeds.map((f) => f.remoteId), ['1', '2']);
    await service.renameFeed(feeds.first.remoteId, 'new');
    await service.removeFeed(feeds.first.remoteId);
    remote.subscriptions = [_subscription('31', '2')];
    await service.renameFeed(feeds.last.remoteId, 'updated');
    expect(remote.writes, ['rename 2 new', 'remove 2', 'rename 31 updated']);
  });

  test('invalid, missing and ambiguous IDs fail before any write', () async {
    for (final subscriptions in [
      [_subscription('1', '2')],
      [_subscription('', '1')],
      [_subscription('x', '1')],
      [_subscription('2', '1'), _subscription('3', '1')],
      [_subscription('2', '1'), _subscription('2', '3')],
    ]) {
      remote.subscriptions = subscriptions;
      await expectLater(service.removeFeed('1'), throwsA(anything));
      await expectLater(service.renameFeed('1', 'bad'), throwsA(anything));
    }
    await expectLater(service.moveFeed('01', 'new'), throwsFormatException);
    remote.taggings.add(const FeedbinTagging(id: '', feedId: '1', name: 'old'));
    await expectLater(service.moveFeed('1', null), throwsFormatException);
    expect(remote.writes, isEmpty);
  });

  test('only a queued retry accepts a confirmed missing feed', () async {
    await AppDatabase.initializeForTesting();
    addTearDown(AppDatabase.shutdown);
    final local = SyncLocalDataSource();
    final accountId = await local.upsertAccount(SyncAccountsCompanion.insert(
        serviceType: SyncServiceType.feedbin.index, createdAt: DateTime(2025)));
    final queue = SyncQueue(local);
    await queue.enqueue(accountId, SyncQueueAction.removeFeed, ['1']);

    remote.failLookup = true;
    await queue.processQueue(accountId, service);
    expect(await queue.getQueueSize(accountId), 1);
    expect(remote.writes, isEmpty);
    remote.failLookup = false;
    remote.failDelete = true;
    await queue.processQueue(accountId, service);
    expect(await queue.getQueueSize(accountId), 1);
    expect(remote.writes, ['remove 2']);

    remote.subscriptions = [_subscription('1', '2')];
    await expectLater(
        SyncQueue.execute(service, SyncQueueAction.removeFeed, ['1']),
        throwsStateError);
    await queue.processQueue(accountId, service);
    expect(await queue.getQueueSize(accountId), 0);
    expect(remote.writes, ['remove 2']);
  });

  test('queued removals validate the complete snapshot before deleting',
      () async {
    for (final ids in <List<String>>[
      [],
      ['1', ''],
      ['01']
    ]) {
      await expectLater(service.retryRemoveFeeds(ids), throwsFormatException);
    }
    for (final invalid in [
      _subscription('3', ''),
      _subscription('', '3'),
      _subscription('3', '01'),
      _subscription('3', '1'),
      _subscription('2', '3'),
    ]) {
      remote.subscriptions = [_subscription('2', '1'), invalid];
      await expectLater(service.retryRemoveFeeds(['1']), throwsA(anything));
      await expectLater(service.retryRemoveFeeds(['4']), throwsA(anything));
    }
    expect(remote.writes, isEmpty);
  });

  test('move adds before removing and leaves other feeds alone', () async {
    await service.moveFeed('1', 'new');
    await service.moveFeed('1', 'new');
    expect(remote.writes, ['create 1 new', 'delete 7']);
    await service.moveFeed('1', null);
    expect(remote.writes.last, 'delete 9');
    expect(remote.taggings.single.feedId, '2');
  });

  test('failed or unconfirmed creation keeps the old tagging', () async {
    remote.failCreate = true;
    await expectLater(service.moveFeed('1', 'new'), throwsStateError);
    remote.failCreate = false;
    remote.badResponse = true;
    await expectLater(service.moveFeed('1', 'new'), throwsStateError);
    expect(remote.writes, ['create 1 new', 'create 1 new']);
    expect(remote.taggings.first.id, '7');
  });

  test('failed deletion surfaces and retry reuses the new tagging', () async {
    remote.failDelete = true;
    await expectLater(service.moveFeed('1', 'new'), throwsStateError);
    remote.failDelete = false;
    await service.moveFeed('1', 'new');
    expect(remote.writes, ['create 1 new', 'delete 7', 'delete 7']);
  });

  test(
      'Basic authentication is scoped to one Feedbin session and preserves timeouts',
      () async {
    const timeout = Duration(seconds: 17);
    final client = Dio(BaseOptions(connectTimeout: timeout));
    final headers = <String?>[];
    client.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      expect(options.connectTimeout, timeout);
      headers.add(options.headers['Authorization'] as String?);
      handler.resolve(Response<List<dynamic>>(
          requestOptions: options, statusCode: 200, data: []));
    }));
    final first = FeedbinRemoteDataSource(dio: client)
      ..setCredentials('a@example.org', 'p:字');
    final second = FeedbinRemoteDataSource(dio: client)
      ..setCredentials('b', 'other');
    await first.getSubscriptions();
    first.clearCredentials();
    await second.getSubscriptions();
    await first.getSubscriptions();
    expect(headers, [
      'Basic ${base64Encode(utf8.encode('a@example.org:p:字'))}',
      'Basic YjpvdGhlcg==',
      null
    ]);
    expect(client.options.headers.containsKey('Authorization'), isFalse);

    final session = FeedbinSyncService(remoteDataSource: first);
    expect(session.matchesLogin(null), isFalse);
    await session.authenticate(const SyncCredentials(
        serviceType: SyncServiceType.feedbin, username: 'a', password: 'test'));
    expect(session.matchesLogin('a'), isTrue);
    expect(session.matchesLogin('b'), isFalse);
    await session.logout();
    expect(session.matchesLogin('a'), isFalse);
  });
}
