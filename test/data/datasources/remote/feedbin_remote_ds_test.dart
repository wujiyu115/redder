import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/data/datasources/remote/feedbin_remote_ds.dart';
import 'package:reeder/data/services/sync/feedbin_sync_service.dart';

FeedbinSyncService _pagedService(List<RequestOptions> requests, String link,
    {bool repeat = false, int secondStatus = 200}) {
  final client = Dio();
  client.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
    requests.add(request);
    final first = requests.length == 1;
    final page = first || repeat ? 1 : 2;
    handler.resolve(Response<List<dynamic>>(
      requestOptions: request,
      statusCode: first ? 200 : secondStatus,
      headers: Headers.fromMap({
        if (first) 'Link': [link]
      }),
      data: [
        if (request.uri.path == '/v2/entries.json' ||
            request.uri.path == '/v2/subscriptions.json')
          {'id': page, 'feed_id': 3 - page},
      ],
    ));
  }));
  return FeedbinSyncService(
      remoteDataSource: FeedbinRemoteDataSource(dio: client));
}

void main() {
  test('FeedbinEntry keeps the API publication time and reads old snapshots',
      () {
    final entry = FeedbinEntry.fromJson({
      'published': '2025-02-03T00:12:34.567Z',
      'created_at': '2025-02-04T00:00:00Z',
    });
    expect(entry.publishedAt, DateTime.utc(2025, 2, 3, 0, 12, 34, 567));
    expect(
        FeedbinEntry.fromJson(entry.toJson()).publishedAt, entry.publishedAt);
  });
  test('Feedbin entries use ISO 8601 UTC for incremental sync', () async {
    final requests = <Uri>[];
    final client = Dio();
    client.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      requests.add(request.uri);
      handler.resolve(Response(
          requestOptions: request, statusCode: 200, data: <dynamic>[]));
    }));
    final remote = FeedbinRemoteDataSource(dio: client);
    await remote.getEntries();
    await remote.getEntries(
        since: DateTime.parse('2025-02-03T08:12:34.567+08:00').toLocal());
    expect(requests.first.queryParameters, isEmpty);
    expect(
        requests.last.queryParameters, {'since': '2025-02-03T00:12:34.567Z'});
  });

  test('a short entries page follows only the next page number', () async {
    final requests = <RequestOptions>[];
    final service = _pagedService(requests,
        '<?page=9>; rel="last", <https://api.feedbin.com/v2/entries.json?page=3&since=bad>; rel="next"');
    final since = DateTime.utc(2025);
    final result = await service.getSyncArticles(since: since);
    expect(result.articles.map((a) => a.remoteId), ['1', '2']);
    expect(requests.map((r) => r.uri.path), [
      '/v2/entries.json',
      '/v2/entries.json',
      '/v2/unread_entries.json',
      '/v2/starred_entries.json',
    ]);
    expect(requests[1].uri.queryParameters,
        {'page': '3', 'per_page': '100', 'since': since.toIso8601String()});
    expect(requests.every((r) => !r.followRedirects), isTrue);
  });

  test('an explicitly linked repeated short page fails', () async {
    final requests = <RequestOptions>[];
    final service =
        _pagedService(requests, '<?page=2>; rel="next"', repeat: true);
    await expectLater(service.getSyncArticles(), throwsStateError);
    expect(requests, hasLength(2));
  });

  test('queued removal checks every subscription page before DELETE', () async {
    final requests = <RequestOptions>[];
    final service = _pagedService(requests, '<?page=2>; rel=next');
    await service.retryRemoveFeeds(['1']);
    expect(requests.map((r) => '${r.method} ${r.uri}'), [
      'GET https://api.feedbin.com/v2/subscriptions.json',
      'GET https://api.feedbin.com/v2/subscriptions.json?page=2',
      'DELETE https://api.feedbin.com/v2/subscriptions/2.json',
    ]);
  });

  test('a partial or repeated subscription page blocks DELETE', () async {
    for (final repeat in [true, false]) {
      final requests = <RequestOptions>[];
      final service = _pagedService(requests, '<?page=2>; rel=next',
          repeat: repeat, secondStatus: repeat ? 200 : 206);
      await expectLater(service.retryRemoveFeeds(['2']), throwsStateError);
      expect(requests.map((r) => r.method), ['GET', 'GET']);
    }
  });

  test('unsafe or unusable next links abort before any further request',
      () async {
    for (final target in [
      'https://other.example/v2/subscriptions.json?page=2',
      '//other.example/v2/subscriptions.json?page=2',
      'http://api.feedbin.com/v2/subscriptions.json?page=2',
      '/v2/entries.json?page=2',
      '?page=1',
      '?page=2&page=3',
      '?cursor=abc',
    ]) {
      final requests = <RequestOptions>[];
      final service = _pagedService(requests, '<$target>; rel="next"');
      await expectLater(service.retryRemoveFeeds(['2']), throwsFormatException);
      expect(requests, hasLength(1));
    }
  });
}
