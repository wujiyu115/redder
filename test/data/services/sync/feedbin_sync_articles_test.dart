import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/data/datasources/remote/feedbin_remote_ds.dart';
import 'package:reeder/data/services/sync/feedbin_sync_service.dart';

class _Pages extends Fake implements FeedbinRemoteDataSource {
  final requests = <(int?, DateTime?, int?)>[];
  int unreadCalls = 0;
  int starredCalls = 0;
  bool repeat = false;

  @override
  Future<FeedbinEntriesResponse> getEntries(
      {int? page, DateTime? since, int? perPage}) async {
    requests.add((page, since, perPage));
    final ids = page == null || page == 1 || repeat
        ? List.generate(100, (i) => i + 1)
        : [100, 101];
    return FeedbinEntriesResponse.fromJson([
      for (final id in ids)
        {'id': id, 'feed_id': 7, 'published': '2025-01-01T00:00:00Z'}
    ]);
  }

  @override
  Future<List<String>> getUnreadEntries() async {
    unreadCalls++;
    return ['1', '102'];
  }

  @override
  Future<List<String>> getStarredEntries() async {
    starredCalls++;
    return ['101', '103'];
  }
}

void main() {
  late _Pages remote;
  late FeedbinSyncService service;
  setUp(() {
    remote = _Pages();
    service = FeedbinSyncService(remoteDataSource: remote);
  });

  test(
      'getSyncArticles pages with one watermark and one complete state snapshot',
      () async {
    final since = DateTime.utc(2025);
    final result = await service.getSyncArticles(since: since);
    expect(remote.requests, [(1, since, 100), (2, since, 100)]);
    expect(result.articles, hasLength(101));
    expect(result.articles.first.isRead, isFalse);
    expect(result.articles.last.isRead, isTrue);
    expect(result.articles.last.isStarred, isTrue);
    expect(result.unread, {'1', '102'});
    expect(result.starred, {'101', '103'});
    expect(remote.unreadCalls, 1);
    expect(remote.starredCalls, 1);
  });

  test('getSyncArticles fails on a repeated full page', () async {
    remote.repeat = true;
    await expectLater(service.getSyncArticles(), throwsStateError);
    expect(remote.requests, hasLength(2));
  });

  test('getArticles keeps account repair to one page', () async {
    final articles = await service.getArticles(limit: 100);
    expect(articles, hasLength(100));
    expect(articles.first.isRead, isFalse);
    expect(remote.requests, [(null, null, 100)]);
  });
}
