import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/datasources/local/article_local_ds.dart';
import 'package:reeder/data/repositories/article_repository.dart';
import 'package:reeder/data/repositories/tag_repository.dart';
import 'package:reeder/data/services/json_feed_export_service.dart';

Future<int> _insertArticle(
  AppDatabase db, {
  required int? accountId,
  required String url,
  String? title,
  String? content,
  String? imageUrl,
  String? audioUrl,
  int? audioDuration,
  String? videoUrl,
  String? author,
  DateTime? publishedAt,
}) async {
  final feedUrl = 'https://example.test/feed-$accountId.xml';
  final existing = await (db.select(db.feeds)
        ..where((f) => f.feedUrl.equals(feedUrl)))
      .getSingleOrNull();
  final feedId = existing?.id ??
      await db.into(db.feeds).insert(
            FeedsCompanion.insert(
              title: 'Feed $accountId',
              feedUrl: feedUrl,
              createdAt: DateTime(2026),
              updatedAt: DateTime(2026),
            ).copyWith(accountId: Value(accountId)),
          );
  return db.into(db.feedItems).insert(
        FeedItemsCompanion.insert(
          feedId: feedId,
          title: title ?? url,
          url: url,
          content: Value(content),
          imageUrl: Value(imageUrl),
          audioUrl: Value(audioUrl),
          audioDuration: Value(audioDuration),
          videoUrl: Value(videoUrl),
          author: Value(author),
          publishedAt: publishedAt ?? DateTime(2026, 1, 1),
          fetchedAt: DateTime(2026, 1, 2),
          createdAt: DateTime(2026, 1, 2),
        ).copyWith(accountId: Value(accountId)),
      );
}

void main() {
  late AppDatabase db;
  late TagRepository tagRepository;
  late JsonFeedExportService service;

  setUp(() async {
    db = AppDatabase.forTesting();
    tagRepository = TagRepository(db: db);
    service = JsonFeedExportService(
      tagRepository: tagRepository,
      articleRepository:
          ArticleRepository(localDs: ArticleLocalDataSource(db: db)),
    );
  });

  tearDown(() => db.close());

  test('rejects a custom tag owned by another account', () async {
    final tag1 = await tagRepository.createTag(name: 'Mine', accountId: 1);
    final tag2 = await tagRepository.createTag(name: 'Other', accountId: 2);
    final mine =
        await _insertArticle(db, accountId: 1, url: 'https://a.test/1');
    await tagRepository.tagItem(tag1.id, mine);
    final other =
        await _insertArticle(db, accountId: 2, url: 'https://a.test/2');
    await tagRepository.tagItem(tag2.id, other);

    await expectLater(
      service.exportTagAsJsonFeed(tagId: tag2.id, accountId: 1),
      throwsArgumentError,
    );
    await expectLater(
      service.exportTagAsJsonFeed(tagId: tag1.id, accountId: 2),
      throwsArgumentError,
    );
    await expectLater(
      service.exportTagAsJsonFeed(tagId: tag1.id, accountId: null),
      throwsArgumentError,
    );
  });

  test('exports only articles from the requested account', () async {
    final tag = await tagRepository.createTag(name: 'Shared', accountId: 1);
    final mine = await _insertArticle(db,
        accountId: 1, url: 'https://a.test/mine', title: 'Mine');
    final foreign = await _insertArticle(db,
        accountId: 2, url: 'https://a.test/foreign', title: 'Foreign');
    await tagRepository.tagItem(tag.id, mine);
    // Legacy association without an account row, pointing at a foreign item.
    await db.into(db.taggedItems).insert(TaggedItemsCompanion.insert(
          tagId: tag.id,
          itemId: foreign,
          taggedAt: DateTime(2026),
        ));

    final decoded = jsonDecode(
      await service.exportTagAsJsonFeed(tagId: tag.id, accountId: 1),
    ) as Map<String, dynamic>;

    expect(decoded['version'], 'https://jsonfeed.org/version/1.1');
    final items = decoded['items'] as List<dynamic>;
    expect(items, hasLength(1));
    expect(
        (items.single as Map<String, dynamic>)['url'], 'https://a.test/mine');
  });

  test('built-in tag exports are scoped per account and local-only rows',
      () async {
    await tagRepository.initializeBuiltInTags();
    final later = (await tagRepository.getLaterTag())!;
    final accountItem =
        await _insertArticle(db, accountId: 1, url: 'https://a.test/account');
    final otherItem =
        await _insertArticle(db, accountId: 2, url: 'https://a.test/other');
    final localItem =
        await _insertArticle(db, accountId: null, url: 'https://a.test/local');
    for (final id in [accountItem, otherItem, localItem]) {
      await tagRepository.tagItem(later.id, id);
    }

    Future<List<String>> urls(int? accountId) async {
      final decoded = jsonDecode(await service.exportTagAsJsonFeed(
        tagId: later.id,
        accountId: accountId,
      )) as Map<String, dynamic>;
      return [
        for (final item in decoded['items'] as List<dynamic>)
          (item as Map<String, dynamic>)['url'] as String,
      ];
    }

    expect(await urls(1), ['https://a.test/account']);
    expect(await urls(2), ['https://a.test/other']);
    expect(await urls(null), ['https://a.test/local']);
  });

  test('sanitizes HTML and drops unsafe URLs before sharing', () async {
    final tag = await tagRepository.createTag(name: 'Safe', accountId: 1);
    final item = await _insertArticle(
      db,
      accountId: 1,
      url: 'https://a.test/article',
      content: '<p onclick="evil()">Hello</p><script>alert(1)</script>'
          '<a href="javascript:alert(2)">link</a>'
          '<a href="java&#9;script:alert(5)">tab</a>'
          '<img src="data:text/html,<script>alert(4)</script>">'
          '<img src="https://img.test/a.png" onerror="evil()">',
      imageUrl: 'javascript:alert(3)',
      audioUrl: 'ftp://a.test/audio.mp3',
    );
    await tagRepository.tagItem(tag.id, item);

    final decoded = jsonDecode(
      await service.exportTagAsJsonFeed(tagId: tag.id, accountId: 1),
    ) as Map<String, dynamic>;
    final exported =
        (decoded['items'] as List<dynamic>).single as Map<String, dynamic>;
    final html = exported['content_html'] as String;

    expect(html, contains('Hello'));
    expect(html, isNot(contains('<script')));
    expect(html, isNot(contains('onclick')));
    expect(html, isNot(contains('onerror')));
    expect(html, isNot(contains('javascript:')));
    expect(html, isNot(contains('java\tscript:')));
    expect(html, isNot(contains('data:text/html')));
    expect(html, contains('https://img.test/a.png'));
    expect(exported.containsKey('image'), isFalse);
    expect(exported.containsKey('attachments'), isFalse);
  });

  test('orders newest first, honors limit and maps optional fields', () async {
    final tag = await tagRepository.createTag(name: 'Sorted', accountId: 1);
    final old = await _insertArticle(db,
        accountId: 1,
        url: 'https://a.test/old',
        title: 'Old',
        publishedAt: DateTime.utc(2026, 1, 1));
    final mid = await _insertArticle(db,
        accountId: 1,
        url: 'https://a.test/mid',
        title: 'Mid',
        author: 'Ada',
        imageUrl: 'https://img.test/mid.png',
        audioUrl: 'https://a.test/mid.mp3',
        audioDuration: 42,
        videoUrl: 'https://a.test/mid.mp4',
        publishedAt: DateTime.utc(2026, 1, 2));
    final newest = await _insertArticle(db,
        accountId: 1,
        url: 'https://a.test/new',
        title: 'New',
        publishedAt: DateTime.utc(2026, 1, 3));
    for (final id in [old, mid, newest]) {
      await tagRepository.tagItem(tag.id, id);
    }

    final decoded = jsonDecode(await service.exportTagAsJsonFeed(
      tagId: tag.id,
      accountId: 1,
      limit: 2,
    )) as Map<String, dynamic>;
    final items =
        (decoded['items'] as List<dynamic>).cast<Map<String, dynamic>>();
    expect(items.map((item) => item['title']), ['New', 'Mid']);
    expect(items[1]['image'], 'https://img.test/mid.png');
    expect((items[1]['authors'] as List).single, {'name': 'Ada'});
    final attachments = items[1]['attachments'] as List<dynamic>;
    expect(attachments, hasLength(2));
    expect((attachments.first as Map)['duration_in_seconds'], 42);

    final empty = jsonDecode(await service.exportTagAsJsonFeed(
      tagId: tag.id,
      accountId: 1,
      limit: 0,
    )) as Map<String, dynamic>;
    expect(empty['items'], isEmpty);
  });

  test('exportAllTagsAsJsonFeeds only includes the requested account',
      () async {
    final tag1 = await tagRepository.createTag(name: 'One', accountId: 1);
    final tag2 = await tagRepository.createTag(name: 'Two', accountId: 2);
    final item1 =
        await _insertArticle(db, accountId: 1, url: 'https://a.test/1');
    final item2 =
        await _insertArticle(db, accountId: 2, url: 'https://a.test/2');
    await tagRepository.tagItem(tag1.id, item1);
    await tagRepository.tagItem(tag2.id, item2);

    final feeds = await service.exportAllTagsAsJsonFeeds(accountId: 1);
    expect(feeds.keys, ['One']);
  });
}
