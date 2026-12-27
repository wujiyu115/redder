import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/data/datasources/remote/google_reader_api.dart';

/// Records outgoing requests and answers them from [onRequest].
class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.onRequest);

  final Object Function(RequestOptions options) onRequest;
  final List<RequestOptions> requests = [];
  final List<String> requestBodies = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    requestBodies.add(requestStream == null
        ? ''
        : await utf8.decoder.bind(requestStream).join());
    final result = onRequest(options);
    if (result is ResponseBody) return result;
    return ResponseBody.fromString(
      jsonEncode(result),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late _RecordingAdapter adapter;
  late GoogleReaderApi api;

  GoogleReaderApi buildApi(
    Object Function(RequestOptions options) onRequest,
  ) {
    adapter = _RecordingAdapter(onRequest);
    final dio = Dio(BaseOptions(baseUrl: 'https://reader.example.com'))
      ..httpClientAdapter = adapter;
    return GoogleReaderApi(baseUrl: 'https://reader.example.com', dio: dio)
      ..setAuthToken('token');
  }

  test('missing collections cannot be mistaken for a valid empty account',
      () async {
    api = buildApi((_) => {'error': 'unavailable'});
    await expectLater(api.getSubscriptionList(), throwsA(isA<TypeError>()));
    await expectLater(api.getTagList(), throwsA(isA<TypeError>()));
  });

  test('moves use subscription/edit and send one complete label per field',
      () async {
    api = buildApi((_) => 'OK');
    await api.moveSubscription('feed/7',
        addLabel: 'user/-/label/News/技术', removeLabel: 'user/2/label/Old');
    expect(adapter.requests.single.uri.path, '/reader/api/0/subscription/edit');
    expect(Uri.splitQueryString(adapter.requestBodies.single), {
      's': 'feed/7',
      'ac': 'edit',
      'a': 'user/-/label/News/技术',
      'r': 'user/2/label/Old',
      'T': 'token',
    });
    await api.addSubscription('https://example.org/feed',
        label: 'user/-/label/News');
    expect(Uri.splitQueryString(adapter.requestBodies.last)['a'],
        'user/-/label/News');
  });

  group('getStreamContents', () {
    test('sends `ot` as unix seconds, not milliseconds', () async {
      api = buildApi((_) => {'id': 'stream', 'items': <dynamic>[]});

      // 2024-01-01T00:00:00Z
      const sinceSeconds = 1704067200;
      await api.getStreamContents(
        'user/-/state/com.google/reading-list',
        count: 1000,
        sinceTimestamp: sinceSeconds,
      );

      final request = adapter.requests.single;
      // Milliseconds here used to push the bound decades into the future,
      // which made the server return nothing.
      expect(request.queryParameters['ot'], '1704067200');
    });

    test('falls back to IDs and an authenticated contents form', () async {
      api = buildApi((request) {
        if (request.path.contains('/stream/contents/')) return [];
        if (request.path.endsWith('/ids')) {
          return {
            'itemRefs': [
              {'id': '12'},
              {'id': '34'}
            ]
          };
        }
        return {'id': 'reading-list', 'items': []};
      });

      await api.getStreamContents('user/-/state/com.google/reading-list',
          count: 25, sinceTimestamp: 1704067200);

      expect(adapter.requests[1].queryParameters['ot'], '1704067200');
      expect(adapter.requests[1].queryParameters['n'], '25');
      expect(adapter.requests[2].path, endsWith('/stream/items/contents'));
      expect(adapter.requests[2].method, 'POST');
      final form = Uri(query: adapter.requestBodies[2]).queryParametersAll;
      expect(form['T'], ['token']);
      expect(form['i'], ['12', '34']);
    });

    test('omits `ot` when no lower bound is given', () async {
      api = buildApi((_) => {'id': 'stream', 'items': <dynamic>[]});

      await api.getStreamContents('user/-/state/com.google/reading-list');

      expect(
          adapter.requests.single.queryParameters.containsKey('ot'), isFalse);
    });
  });

  test('star writes include the token and one form parameter per item',
      () async {
    api = buildApi((_) => 'OK');
    await api.starItems(['12', '34']);

    final form = Uri(query: adapter.requestBodies.single).queryParametersAll;
    expect(form['T'], ['token']);
    expect(form['i'], ['12', '34']);
    expect(form['a'], ['user/-/state/com.google/starred']);
  });

  test('FreshRSS gets a separate write token once per login', () async {
    adapter = _RecordingAdapter((request) {
      if (!request.path.endsWith('/token')) return 'OK';
      final auth = request.headers['Authorization'];
      return ResponseBody.fromString(
          auth == 'GoogleLogin auth=first' ? 'first-write\n' : 'second-write\n',
          200);
    });
    api = GoogleReaderApi(
      baseUrl: 'https://reader.example.com/api/greader.php',
      dio: Dio()..httpClientAdapter = adapter,
      useWriteToken: true,
    )..setAuthToken('first');
    await api.starItems(['12']);
    await api.starItems(['13']);
    api.setAuthToken('second');
    await api.starItems(['14']);
    expect(adapter.requests.map((r) => r.method),
        ['GET', 'POST', 'POST', 'GET', 'POST']);
    expect(
        adapter.requestBodies
            .where((body) => body.isNotEmpty)
            .map((body) => Uri.splitQueryString(body)['T']),
        ['first-write', 'first-write', 'second-write']);
  });

  test('FreshRSS skips the write if the login changes during token fetch',
      () async {
    adapter = _RecordingAdapter((request) {
      api.setAuthToken('other');
      return ResponseBody.fromString('stale-write', 200);
    });
    api = GoogleReaderApi(
      baseUrl: 'https://reader.example.com',
      dio: Dio()..httpClientAdapter = adapter,
      useWriteToken: true,
    )..setAuthToken('first');
    await expectLater(api.starItems(['12']), throwsStateError);
    expect(adapter.requests.single.method, 'GET');
  });

  group('getUnreadItemIds', () {
    test('follows the continuation so the id list is complete', () async {
      var page = 0;
      api = buildApi((_) {
        page++;
        if (page == 1) {
          return {
            'itemRefs': [
              {'id': 'a'},
              {'id': 'b'},
            ],
            'continuation': 'next-page',
          };
        }
        return {
          'itemRefs': [
            {'id': 'c'},
          ],
        };
      });

      final ids = await api.getUnreadItemIds();

      expect(ids, ['a', 'b', 'c']);
      expect(adapter.requests, hasLength(2));

      final first = adapter.requests.first;
      expect(
          first.queryParameters['s'], 'user/-/state/com.google/reading-list');
      expect(first.queryParameters['xt'], 'user/-/state/com.google/read');
      expect(first.queryParameters['n'], '1000');
      expect(first.queryParameters.containsKey('c'), isFalse);

      // "id not in the list" is used to mark articles read locally, so the
      // second (and all later) pages must be followed.
      expect(adapter.requests[1].queryParameters['c'], 'next-page');
    });

    test('never accepts an overlapping or incomplete state snapshot', () async {
      for (final tail in [
        {
          'itemRefs': [
            {'id': 'a'}
          ]
        },
        {'itemRefs': [], 'continuation': 'more'},
        {'error': 'missing itemRefs'},
      ]) {
        api = buildApi((request) => request.queryParameters.containsKey('c')
            ? tail
            : {
                'itemRefs': [
                  {'id': 'a'}
                ],
                'continuation': 'next'
              });
        await expectLater(api.getUnreadItemIds(), throwsFormatException);
      }
    });

    test('Reader loads ten thousand IDs in one request', () async {
      final dio = Dio()
        ..httpClientAdapter = _RecordingAdapter((request) {
          expect(request.queryParameters['n'], '10000');
          return {
            'itemRefs': List.generate(10000, (i) => {'id': '$i'})
          };
        });
      final reader = GoogleReaderApi(
          baseUrl: 'https://reader.example.com', dio: dio, idPageSize: 10000);
      final ids = await reader.getUnreadItemIds();
      expect(ids, hasLength(10000));
      expect(ids.last, '9999');
    });

    test('large ID snapshots reject duplicates in the worker', () async {
      api = buildApi((_) => {
            'itemRefs': List.generate(3000, (i) => {'id': '${i % 2999}'}),
          });
      await expectLater(api.getUnreadItemIds(), throwsFormatException);
    });

    test('stops after the first page when a count is given', () async {
      api = buildApi((_) => {
            'itemRefs': [
              {'id': 'a'},
            ],
            'continuation': 'next-page',
          });

      final ids = await api.getUnreadItemIds(count: 10);

      expect(ids, ['a']);
      expect(adapter.requests, hasLength(1));
      expect(adapter.requests.single.queryParameters['n'], '10');
    });
  });

  group('item parsing', () {
    test('Miniflux enclosure url is used when Reader href is missing', () {
      expect(
          GReaderEnclosure.fromJson({'url': 'https://example.org/a.mp3'}).href,
          'https://example.org/a.mp3');
      expect(
          GReaderEnclosure.fromJson({
            'href': 'https://example.org/v.mp4',
            'url': 'https://example.org/other'
          }).href,
          'https://example.org/v.mp4');
    });

    test('uses the `alternate` link when `canonical` is absent', () async {
      api = buildApi((_) => {
            'id': 'stream',
            'items': [
              {
                'id': 'item-1',
                'title': 'No canonical',
                'alternate': [
                  {'href': 'https://example.com/article'}
                ],
                'categories': <String>[],
                'published': 1704067200,
              },
            ],
          });

      final contents =
          await api.getStreamContents('user/-/state/com.google/reading-list');

      expect(contents.items.single.canonical, isNull);
      expect(contents.items.single.alternateUrl, 'https://example.com/article');
    });
  });
}
