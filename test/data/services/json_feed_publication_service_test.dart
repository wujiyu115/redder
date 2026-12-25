import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/data/services/json_feed_publication_service.dart';

class _RecordingAdapter implements HttpClientAdapter {
  RequestOptions? options;
  String body = '';
  int status = 201;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    this.options = options;
    body = requestStream == null
        ? ''
        : await utf8.decoder.bind(requestStream).join();
    return ResponseBody.fromString(
      '',
      status,
      headers: {
        Headers.contentTypeHeader: ['application/feed+json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('resolves a normalized HTTPS directory and safe file name', () {
    final fileName = JsonFeedPublicationService.fileNameForTagId(7);
    expect(fileName, matches(RegExp(r'^reeder-tag-7-[0-9a-f]{16}\.json$')));
    expect(
      JsonFeedPublicationService.targetUri(
        directoryUrl: 'https://dav.example.com/public/reeder',
        fileName: fileName,
      ).toString(),
      'https://dav.example.com/public/reeder/$fileName',
    );
    expect(
      JsonFeedPublicationService.resolveDirectory('https://dav.example.com')
          .toString(),
      'https://dav.example.com/',
    );
  });

  test('rejects non-HTTPS, credentialed, query, fragment and traversal URLs',
      () {
    for (final url in [
      'http://dav.example.com/public/',
      'https://user:pass@dav.example.com/public/',
      'https://dav.example.com/public/?token=secret',
      'https://dav.example.com/public/#frag',
      'https://dav.example.com/public/../private/',
      'ftp://dav.example.com/public/',
      '',
    ]) {
      expect(
        () => JsonFeedPublicationService.resolveDirectory(url),
        throwsFormatException,
        reason: url,
      );
    }
  });

  test('rejects unsafe file names', () {
    for (final name in [
      '../secret.json',
      'sub/feed.json',
      'feed.txt',
      '.hidden.json',
      'feed..json',
      '',
    ]) {
      expect(
        () => JsonFeedPublicationService.targetUri(
          directoryUrl: 'https://dav.example.com/public/',
          fileName: name,
        ),
        throwsFormatException,
        reason: name,
      );
    }
  });

  test('configures finite default request timeouts', () {
    final dio = Dio();
    JsonFeedPublicationService(dio: dio);
    expect(dio.options.connectTimeout, const Duration(seconds: 15));
    expect(dio.options.sendTimeout, const Duration(seconds: 30));
    expect(dio.options.receiveTimeout, const Duration(seconds: 30));
  });

  test('PUTs the feed with per-upload Basic auth and no redirects', () async {
    final adapter = _RecordingAdapter();
    final service = JsonFeedPublicationService(
      dio: Dio()..httpClientAdapter = adapter,
    );
    const feed = '{"version":"https://jsonfeed.org/version/1.1"}';

    final uri = await service.publishTagFeed(
      feedJson: feed,
      directoryUrl: 'https://dav.example.com/public/reeder',
      fileName: 'reeder-tag-7.json',
      username: 'alice',
      password: 'one-time',
    );

    expect(uri.toString(),
        'https://dav.example.com/public/reeder/reeder-tag-7.json');
    expect(adapter.options!.method, 'PUT');
    expect(adapter.options!.uri, uri);
    expect(adapter.options!.followRedirects, isFalse);
    expect(adapter.options!.contentType, 'application/feed+json');
    expect(adapter.body, feed);
    expect(
      adapter.options!.headers['authorization'],
      'Basic ${base64Encode(utf8.encode('alice:one-time'))}',
    );
    expect(adapter.options!.headers[Headers.contentLengthHeader],
        feed.length.toString());
  });

  test('omits Authorization when no per-upload credentials are supplied',
      () async {
    final adapter = _RecordingAdapter();
    final service = JsonFeedPublicationService(
      dio: Dio()..httpClientAdapter = adapter,
    );

    await service.publishTagFeed(
      feedJson: '{}',
      directoryUrl: 'https://dav.example.com/public/',
      fileName: 'reeder-tag-1.json',
    );

    expect(adapter.options!.headers.containsKey('authorization'), isFalse);
  });

  test('treats a redirect response as a failure', () async {
    final adapter = _RecordingAdapter()..status = 302;
    final service = JsonFeedPublicationService(
      dio: Dio()..httpClientAdapter = adapter,
    );

    await expectLater(
      service.publishTagFeed(
        feedJson: '{}',
        directoryUrl: 'https://dav.example.com/public/',
        fileName: 'reeder-tag-1.json',
        username: 'alice',
        password: 'one-time',
      ),
      throwsA(isA<DioException>()),
    );
  });
}
