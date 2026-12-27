import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/datasources/remote/rss_remote_ds.dart';
import 'package:reeder/data/services/feed_refresh_service.dart';
import 'package:reeder/data/services/podcast_chapter_service.dart';
import 'package:reeder/features/article_detail/widgets/article_link_preview_fetch.dart';

import '../../test_mocks.mocks.dart';

class _Transport implements LinkPreviewTransport {
  final urls = <Uri>[];
  final responses = <LinkPreviewResponse>[];
  @override
  Future<LinkPreviewResponse> get(Uri url,
      {required InternetAddress address,
      required int maxBytes,
      required String acceptHeader,
      required Duration timeout}) async {
    expect(address.address, '8.8.8.8');
    expect(maxBytes, PodcastChapterService.maxBytes);
    urls.add(url);
    return responses.removeAt(0);
  }
}

LinkPreviewResponse redirect(String url) =>
    LinkPreviewResponse(statusCode: 302, body: Uint8List(0), location: url);

void main() {
  late Directory dir;
  late PodcastChapterService service;
  late _Transport transport;
  late FeedItem episode;
  late FeedRefreshService refresh;
  late ParsedFeedItem item;
  final public = InternetAddress('8.8.8.8');
  final valid = LinkPreviewResponse(
      statusCode: 200,
      body: utf8.encode('{"chapters":[{"startTime":0,"title":"Remote"}]}'));

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('podcast-links-');
    transport = _Transport();
    service = PodcastChapterService(
        directory: () async => dir,
        transport: transport,
        resolve: (host) async => [
              public,
              if (host == 'mixed.example') InternetAddress('192.168.1.1')
            ]);
    await AppDatabase.initializeForTesting();
    final db = AppDatabase.instance;
    const url = 'https://example.com/rss';
    final client = MockDioClient();
    when(client.getString(url)).thenAnswer((_) async => '''
      <rss version="2.0" xmlns:podcast="https://podcastindex.org/namespace/1.0">
      <channel><title>News</title><item><title>One</title><link>https://example.com/1</link>
      <description>Notes</description><enclosure url="one.mp3" type="audio/mpeg" length="50"/>
      <podcast:chapters url="one.json" type="application/json+chapters"/>
      </item></channel></rss>''');
    final parsed = await RssRemoteDataSource(client: client).fetchFeed(url);
    final id = await db.into(db.feeds).insert(parsed.feed.toCompanion());
    refresh = FeedRefreshService(chapters: service);
    item = parsed.items.single;
    await refresh.storeItems(id, null, [item]);
    episode = await db.select(db.feedItems).getSingle();
  });
  tearDown(() async {
    await AppDatabase.shutdown();
    await dir.delete(recursive: true);
  });

  test('storeItems defers downloads, persists and replaces scoped links',
      () async {
    expect(transport.urls, isEmpty);
    expect(episode.content, isNull);
    expect(episode.summary, 'Notes');
    expect(await service.load(episode.copyWith(accountId: const Value(2))),
        isEmpty);
    expect(await service.load(episode.copyWith(feedId: 2)), isEmpty);
    expect(transport.urls, isEmpty);
    transport.responses.addAll([redirect('cdn/one.json'), valid, valid]);
    expect((await service.load(episode)).single.title, 'Remote');
    item.chaptersUrl = 'https://example.com/new.json';
    expect(await refresh.storeItems(episode.feedId, null, [item]), isEmpty);
    final reopened = PodcastChapterService(
        directory: () async => dir,
        resolve: (_) async => [public],
        transport: transport);
    expect((await reopened.load(episode)).single.title, 'Remote');
    item.chaptersUrl = null;
    await refresh.storeItems(episode.feedId, null, [item]);
    expect(await reopened.load(episode), isEmpty);
    expect(transport.urls.map((u) => u.path),
        ['/one.json', '/cdn/one.json', '/new.json']);
  });

  test(
      'account cleanup follows pending writes and keeps other accounts isolated',
      () async {
    final other = PodcastChapterService(directory: () async => dir);
    final pending = service.update(episode.feedId, 42, {
      episode.url: 'https://example.com/private.json?token=secret',
    });
    await other.clearAccount(42);
    await pending;
    expect(await service.load(episode.copyWith(accountId: const Value(42))),
        isEmpty);
    expect(transport.urls, isEmpty);
    transport.responses.add(valid);
    expect((await service.load(episode)).single.title, 'Remote');
    await other.clearAll();
    expect(await dir.list().toList(), isEmpty);
    expect(await service.load(episode), isEmpty);
    expect(transport.urls, hasLength(1));
  });

  test(
      'rejects local URLs, credentials, special addresses and unsafe redirects',
      () async {
    for (final url in [
      'file:///temp',
      'https://user@site.example',
      'http://intranet',
      'http://localhost.',
      'https://a.local',
      'http://127.1',
      'http://10.2.3.4',
      'http://169.254.169.254',
      'http://100.64.0.1',
      'http://172.16.0.1',
      'http://192.168.0.1',
      'http://[::1]',
      'http://[::ffff:127.0.0.1]',
      'http://[fc00::1]',
      'http://[fe80::1]',
      'https://example.com:65536'
    ]) {
      expect(podcastChapterUri(url), isNull, reason: url);
    }
    for (final target in [
      '//127.0.0.1',
      'http://mixed.example',
      'file:///tmp'
    ]) {
      transport.responses.add(redirect(target));
      expect(await service.load(episode), isEmpty);
    }
    expect(transport.urls, hasLength(3));
    expect(transport.urls.every((u) => u.host == 'example.com'), isTrue);
  });

  test('bounds redirects, response size and DNS time, handles malformed data',
      () async {
    transport.responses.addAll(List.filled(5, redirect('/loop')));
    expect(await service.load(episode), isEmpty);
    expect(transport.urls, hasLength(4));
    transport.responses.clear();
    for (final response in [
      LinkPreviewResponse(statusCode: 404, body: valid.body),
      LinkPreviewResponse(statusCode: 200, body: utf8.encode('bad json')),
      LinkPreviewResponse(
          statusCode: 200,
          body: utf8.encode(
              '${utf8.decode(valid.body)}${' ' * PodcastChapterService.maxBytes}')),
    ]) {
      transport.responses.add(response);
      expect(await service.load(episode), isEmpty);
    }
    final stalled = PodcastChapterService(
        directory: () async => dir,
        transport: transport,
        timeout: const Duration(milliseconds: 20),
        resolve: (_) => Completer<List<InternetAddress>>().future);
    expect(await stalled.load(episode).timeout(const Duration(seconds: 2)),
        isEmpty);
    expect(transport.urls, hasLength(7));
  });
}
