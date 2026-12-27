import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/datasources/local/article_local_ds.dart';
import 'package:reeder/data/repositories/article_repository.dart';
import 'package:reeder/data/repositories/tag_repository.dart';
import 'package:reeder/data/services/json_feed_auto_publish_service.dart';
import 'package:reeder/data/services/json_feed_export_service.dart';
import 'package:reeder/data/services/json_feed_publication_service.dart';

class _RecordingAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  final bodies = <String>[];
  int status = 201;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    bodies.add(requestStream == null
        ? ''
        : await utf8.decoder.bind(requestStream).join());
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

Future<int> _insertArticle(
  AppDatabase db, {
  required int? accountId,
  required String url,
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
          title: url,
          url: url,
          publishedAt: DateTime(2026),
          fetchedAt: DateTime(2026),
          createdAt: DateTime(2026),
        ).copyWith(accountId: Value(accountId)),
      );
}

void main() {
  late AppDatabase db;
  late TagRepository tagRepository;
  late ArticleRepository articleRepository;
  late _RecordingAdapter adapter;
  late DateTime now;
  late JsonFeedAutoPublishService service;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    db = AppDatabase.forTesting();
    tagRepository = TagRepository(db: db);
    articleRepository =
        ArticleRepository(localDs: ArticleLocalDataSource(db: db));
    adapter = _RecordingAdapter();
    now = DateTime.utc(2026, 1, 1, 12);
    service = JsonFeedAutoPublishService(
      tagRepository: tagRepository,
      articleRepository: articleRepository,
      exportService: JsonFeedExportService(
        tagRepository: tagRepository,
        articleRepository: articleRepository,
      ),
      publicationService: JsonFeedPublicationService(
        dio: Dio()..httpClientAdapter = adapter,
      ),
      clock: () => now,
      retryBaseDelay: const Duration(minutes: 5),
      retryMaxDelay: const Duration(hours: 1),
    );
  });

  tearDown(() => db.close());

  test(
      'publishedTagIds keeps broken targets private and rejects a corrupt index',
      () async {
    final tag = await tagRepository.createTag(name: 'Publish', accountId: 1);
    final config = await service.enable(
        accountId: 1,
        tagId: tag.id,
        directoryUrl: 'https://dav.example.test/public/reeder');
    const storage = FlutterSecureStorage();
    await storage.write(key: config.storageKey, value: 'invalid');
    expect(await service.publishedTagIds(1), {tag.id});
    expect(await service.publishedTagIds(null), isEmpty);
    expect(await service.publishedTagIds(2), isEmpty);
    for (final invalid in ['broken', '{}', '[null]', '["wrong-scope"]']) {
      await storage.write(
          key: '${JsonFeedAutoPublishService.keyPrefix}.index.account-1',
          value: invalid);
      await expectLater(service.publishedTagIds(1), throwsFormatException);
    }
  });

  test('stores explicit opt-in and credentials only in secure storage',
      () async {
    final tag = await tagRepository.createTag(name: 'Shared', accountId: 1);
    await _insertArticle(db, accountId: 1, url: 'https://a.test/1');
    final item = (await articleRepository.getArticles(accountId: 1)).single;
    await tagRepository.tagItem(tag.id, item.id);

    final config = await service.enable(
      accountId: 1,
      tagId: tag.id,
      directoryUrl: 'https://dav.example.test/public/reeder',
      username: 'alice',
      password: 'secret-pass',
    );

    expect(config.directoryUrl, 'https://dav.example.test/public/reeder/');
    expect(config.storageKey, contains('account-1.${tag.id}.'));
    final stored = await const FlutterSecureStorage().readAll();
    expect(stored.keys, contains(config.storageKey));
    expect(stored[config.storageKey], contains('secret-pass'));
    final indexEntries =
        stored.entries.where((entry) => entry.key.contains('.index.'));
    expect(indexEntries, hasLength(1));
    expect(indexEntries.single.value, isNot(contains('secret-pass')));

    // The database tag row stays untouched and never holds credentials.
    final row = await tagRepository.getTagById(tag.id);
    expect(row!.isShared, isFalse);
    expect(row.sharedFeedUrl, isNull);
  });

  test('rejects enabling a tag owned by another account', () async {
    final tag = await tagRepository.createTag(name: 'Mine', accountId: 1);
    await expectLater(
      service.enable(
        accountId: 2,
        tagId: tag.id,
        directoryUrl: 'https://dav.example.test/public/',
        username: 'alice',
        password: 'secret',
      ),
      throwsArgumentError,
    );
  });

  test('publishes per account/target and skips unchanged content', () async {
    final tag1 = await tagRepository.createTag(name: 'One', accountId: 1);
    final tag2 = await tagRepository.createTag(name: 'Two', accountId: 2);
    final item1 = await _insertArticle(db, accountId: 1, url: 'https://a.test/1');
    final item2 = await _insertArticle(db, accountId: 2, url: 'https://a.test/2');
    await tagRepository.tagItem(tag1.id, item1);
    await tagRepository.tagItem(tag2.id, item2);

    final config1 = await service.enable(
      accountId: 1,
      tagId: tag1.id,
      directoryUrl: 'https://dav.example.test/account1/',
      username: 'alice',
      password: 'one',
    );
    await service.enable(
      accountId: 2,
      tagId: tag2.id,
      directoryUrl: 'https://dav.example.test/account2/',
      username: 'bob',
      password: 'two',
    );

    // Account 1 only publishes its own tag/target with its own credentials.
    final first = await service.publishDue(accountId: 1);
    expect(first.published, 1);
    expect(adapter.requests, hasLength(1));
    expect(
      adapter.requests.single.uri.toString(),
      'https://dav.example.test/account1/${config1.fileName}',
    );
    expect(
      adapter.requests.single.headers['authorization'],
      'Basic ${base64Encode(utf8.encode('alice:one'))}',
    );
    expect(adapter.bodies.single, contains('https://a.test/1'));
    expect(adapter.bodies.single, isNot(contains('https://a.test/2')));

    // Repeated trigger with unchanged feed does not re-upload.
    final second = await service.publishDue(accountId: 1);
    expect(second.published, 0);
    expect(second.unchanged, 1);
    expect(adapter.requests, hasLength(1));

    // New tagged article changes the feed and triggers an update.
    final newItem = await _insertArticle(
        db, accountId: 1, url: 'https://a.test/new');
    await tagRepository.tagItem(tag1.id, newItem);
    final third = await service.publishDue(accountId: 1);
    expect(third.published, 1);
    expect(adapter.requests, hasLength(2));
  });

  test('enabling a new target replaces the old target config', () async {
    final tag = await tagRepository.createTag(name: 'Shared', accountId: 1);
    await _insertArticle(db, accountId: 1, url: 'https://a.test/1');
    await service.enable(
      accountId: 1,
      tagId: tag.id,
      directoryUrl: 'https://dav.example.test/old/',
      username: 'alice',
      password: 'old-secret',
    );
    await service.enable(
      accountId: 1,
      tagId: tag.id,
      directoryUrl: 'https://dav.example.test/new/',
      username: 'alice',
      password: 'new-secret',
    );

    final configs =
        await service.listForTag(accountId: 1, tagId: tag.id);
    expect(configs, hasLength(1));
    expect(configs.single.directoryUrl, 'https://dav.example.test/new/');
    final stored = await const FlutterSecureStorage().readAll();
    expect(stored.values.join(), isNot(contains('old-secret')));
    expect(stored.values.join(), contains('new-secret'));
  });

  test('changing target or username never reuses old authorization', () async {
    final tag = await tagRepository.createTag(name: 'Shared', accountId: 1);
    final item = await _insertArticle(db, accountId: 1, url: 'https://a.test/1');
    await tagRepository.tagItem(tag.id, item);

    await service.enable(
      accountId: 1,
      tagId: tag.id,
      directoryUrl: 'https://dav.example.test/old/',
      username: 'alice',
      password: 'old-secret',
    );
    // Same account/tag row, new server and new credentials.
    final newConfig = await service.enable(
      accountId: 1,
      tagId: tag.id,
      directoryUrl: 'https://dav.example.test/new/',
      username: 'bob',
      password: 'new-secret',
    );
    final first = await service.publishDue(accountId: 1);
    expect(first.published, 1);
    expect(
      adapter.requests.single.uri.toString(),
      'https://dav.example.test/new/${newConfig.fileName}',
    );
    expect(
      adapter.requests.single.headers['authorization'],
      'Basic ${base64Encode(utf8.encode('bob:new-secret'))}',
    );
    expect(
      (await const FlutterSecureStorage().readAll()).values.join(),
      isNot(contains('old-secret')),
    );

    // Same server, changed username/password: old authorization is replaced.
    await service.enable(
      accountId: 1,
      tagId: tag.id,
      directoryUrl: 'https://dav.example.test/new/',
      username: 'carol',
      password: 'newer-secret',
      lastPublishedHash: null,
    );
    final second = await service.publishDue(accountId: 1);
    expect(second.published, 1);
    expect(
      adapter.requests.last.headers['authorization'],
      'Basic ${base64Encode(utf8.encode('carol:newer-secret'))}',
    );
    expect(
      (await const FlutterSecureStorage().readAll()).values.join(),
      isNot(contains('new-secret')),
    );
  });

  test('stale account guard stops an automatic pass before uploading',
      () async {
    final tag = await tagRepository.createTag(name: 'Shared', accountId: 1);
    final item = await _insertArticle(db, accountId: 1, url: 'https://a.test/1');
    await tagRepository.tagItem(tag.id, item);
    await service.enable(
      accountId: 1,
      tagId: tag.id,
      directoryUrl: 'https://dav.example.test/public/',
      username: 'alice',
      password: 'secret',
    );

    final result =
        await service.publishDue(accountId: 1, isStillActive: () => false);
    expect(result.published, 0);
    expect(adapter.requests, isEmpty);
  });

  test('failed attempts back off instead of resending on every trigger',
      () async {
    final tag = await tagRepository.createTag(name: 'Shared', accountId: 1);
    final item = await _insertArticle(db, accountId: 1, url: 'https://a.test/1');
    await tagRepository.tagItem(tag.id, item);
    await service.enable(
      accountId: 1,
      tagId: tag.id,
      directoryUrl: 'https://dav.example.test/public/',
      username: 'alice',
      password: 'secret',
    );

    adapter.status = 500;
    final first = await service.publishDue(accountId: 1);
    expect(first.failed, 1);
    expect(adapter.requests, hasLength(1));

    // Immediately retriggered: debounced, no second network attempt.
    final second = await service.publishDue(accountId: 1);
    expect(second.debounced, 1);
    expect(adapter.requests, hasLength(1));

    // After the retry delay elapses another attempt is allowed.
    now = now.add(const Duration(minutes: 5));
    adapter.status = 201;
    final third = await service.publishDue(accountId: 1);
    expect(third.published, 1);
    expect(adapter.requests, hasLength(2));

    final config = (await service.listForTag(
      accountId: 1,
      tagId: tag.id,
    ))
        .single;
    expect(config.failureCount, 0);
  });

  test('disabling clears local credentials but never deletes the remote file',
      () async {
    final tag = await tagRepository.createTag(name: 'Shared', accountId: 1);
    await _insertArticle(db, accountId: 1, url: 'https://a.test/1');
    final config = await service.enable(
      accountId: 1,
      tagId: tag.id,
      directoryUrl: 'https://dav.example.test/public/',
      username: 'alice',
      password: 'secret',
    );
    final published = await service.publishDue(accountId: 1);
    expect(published.published, 1);
    final putCount = adapter.requests.length;

    await service.disable(accountId: 1, tagId: tag.id);
    expect(adapter.requests, hasLength(putCount));
    expect(adapter.requests.every((request) => request.method == 'PUT'), isTrue);
    expect(adapter.requests.single.uri.toString(),
        'https://dav.example.test/public/${config.fileName}');
    expect((await const FlutterSecureStorage().readAll()).keys, isEmpty);
    expect(await service.listForTag(accountId: 1, tagId: tag.id), isEmpty);

    // After disabling, even a real tag change uploads nothing.
    final changed = await _insertArticle(
        db, accountId: 1, url: 'https://a.test/after-disable');
    await tagRepository.tagItem(tag.id, changed);
    await service.publishDue(accountId: 1);
    expect(adapter.requests, hasLength(putCount));
  });

  test('same built-in tag publishes isolated files per account', () async {
    await tagRepository.initializeBuiltInTags();
    final later = (await tagRepository.getLaterTag())!;
    final item1 = await _insertArticle(db, accountId: 1, url: 'https://a.test/1');
    final item2 = await _insertArticle(db, accountId: 2, url: 'https://a.test/2');
    await tagRepository.tagItem(later.id, item1);
    await tagRepository.tagItem(later.id, item2);

    final config1 = await service.enable(
      accountId: 1,
      tagId: later.id,
      directoryUrl: 'https://dav.example.test/shared/',
      username: 'alice',
      password: 'one',
    );
    final config2 = await service.enable(
      accountId: 2,
      tagId: later.id,
      directoryUrl: 'https://dav.example.test/shared/',
      username: 'bob',
      password: 'two',
    );
    expect(config1.fileName, isNot(config2.fileName));

    expect((await service.publishDue(accountId: 1)).published, 1);
    expect((await service.publishDue(accountId: 2)).published, 1);
    expect(adapter.requests, hasLength(2));
    expect(adapter.requests[0].uri.toString(),
        'https://dav.example.test/shared/${config1.fileName}');
    expect(adapter.requests[1].uri.toString(),
        'https://dav.example.test/shared/${config2.fileName}');
    expect(adapter.bodies[0], contains('https://a.test/1'));
    expect(adapter.bodies[0], isNot(contains('https://a.test/2')));
    expect(adapter.bodies[1], contains('https://a.test/2'));
    expect(adapter.bodies[1], isNot(contains('https://a.test/1')));

    // Disabling account 1 leaves account 2's config untouched.
    await service.disable(accountId: 1, tagId: later.id);
    expect(await service.listForTag(accountId: 1, tagId: later.id), isEmpty);
    expect(await service.listForTag(accountId: 2, tagId: later.id), hasLength(1));
  });

  test('login identity change revokes auto-publish authorization', () async {
    final tag = await tagRepository.createTag(name: 'Shared', accountId: 1);
    final item = await _insertArticle(db, accountId: 1, url: 'https://a.test/1');
    await tagRepository.tagItem(tag.id, item);
    var identity = 'service|https://old.example.test|alice';
    final scopedService = JsonFeedAutoPublishService(
      tagRepository: tagRepository,
      articleRepository: articleRepository,
      exportService: JsonFeedExportService(
        tagRepository: tagRepository,
        articleRepository: articleRepository,
      ),
      publicationService: JsonFeedPublicationService(
        dio: Dio()..httpClientAdapter = adapter,
      ),
      accountIdentityLoader: (_) async => identity,
      clock: () => now,
    );

    await scopedService.enable(
      accountId: 1,
      tagId: tag.id,
      directoryUrl: 'https://dav.example.test/public/',
      username: 'alice',
      password: 'secret',
    );
    identity = 'service|https://new.example.test|alice';
    final result = await scopedService.publishDue(accountId: 1);
    expect(result.removed, 1);
    expect(result.published, 0);
    expect(adapter.requests, isEmpty);
    expect((await const FlutterSecureStorage().readAll()).keys, isEmpty);
  });

  test('removeForAccount clears only the deleted account credentials',
      () async {
    final tag1 = await tagRepository.createTag(name: 'One', accountId: 1);
    final tag2 = await tagRepository.createTag(name: 'Two', accountId: 2);
    await service.enable(
      accountId: 1,
      tagId: tag1.id,
      directoryUrl: 'https://dav.example.test/public/',
      username: 'alice',
      password: 'one',
    );
    await service.enable(
      accountId: 2,
      tagId: tag2.id,
      directoryUrl: 'https://dav.example.test/public/',
      username: 'bob',
      password: 'two',
    );

    await JsonFeedAutoPublishService.removeForAccount(1);
    expect(await service.listForTag(accountId: 1, tagId: tag1.id), isEmpty);
    expect(await service.listForTag(accountId: 2, tagId: tag2.id), hasLength(1));
    final stored = await const FlutterSecureStorage().readAll();
    expect(stored.values.join(), isNot(contains('one')));
    expect(stored.values.join(), contains('two'));
  });

  test('deleting a tag removes its auto-publish config and credentials',
      () async {
    final tag = await tagRepository.createTag(name: 'Shared', accountId: 1);
    await service.enable(
      accountId: 1,
      tagId: tag.id,
      directoryUrl: 'https://dav.example.test/public/',
      username: 'alice',
      password: 'secret',
    );
    expect((await const FlutterSecureStorage().readAll()).keys, isNotEmpty);

    expect(await tagRepository.deleteTag(tag.id), isTrue);
    expect((await const FlutterSecureStorage().readAll()).keys, isEmpty);
  });

  test('stale config for a removed tag is dropped during publishDue',
      () async {
    final tag = await tagRepository.createTag(name: 'Shared', accountId: 1);
    await service.enable(
      accountId: 1,
      tagId: tag.id,
      directoryUrl: 'https://dav.example.test/public/',
      username: 'alice',
      password: 'secret',
    );
    // Remove the tag row directly, simulating an orphaned config.
    await (db.delete(db.tags)..where((t) => t.id.equals(tag.id))).go();

    final result = await service.publishDue(accountId: 1);
    expect(result.removed, 1);
    expect(adapter.requests, isEmpty);
    expect((await const FlutterSecureStorage().readAll()).keys, isEmpty);
  });
}
