import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/repositories/tag_repository.dart';
import 'package:reeder/data/services/filter_action_service.dart';

Future<int> _feedFor(AppDatabase db, int? accountId) async {
  final url = 'https://example.test/feed-${accountId ?? 'local'}.xml';
  final existing = await (db.select(db.feeds)
        ..where((f) => f.feedUrl.equals(url)))
      .getSingleOrNull();
  if (existing != null) return existing.id;
  return db.into(db.feeds).insert(
        FeedsCompanion.insert(
          title: 'Feed $accountId',
          feedUrl: url,
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
        ).copyWith(accountId: Value(accountId)),
      );
}

Future<int> _insertArticle(
  AppDatabase db, {
  required int? accountId,
  required String title,
  required String url,
}) async {
  final feedId = await _feedFor(db, accountId);
  return db.into(db.feedItems).insert(
        FeedItemsCompanion.insert(
          feedId: feedId,
          title: title,
          url: url,
          publishedAt: DateTime(2026),
          fetchedAt: DateTime(2026),
          createdAt: DateTime(2026),
        ).copyWith(accountId: Value(accountId)),
      );
}

Future<int> _insertFilter(
  AppDatabase db, {
  required int? accountId,
  required String name,
  List<String> includeKeywords = const [],
  String? savedSearch,
}) {
  return db.into(db.filters).insert(
        FiltersCompanion.insert(
          name: name,
          accountId: Value(accountId),
          savedSearch: Value(savedSearch),
          includeKeywords: Value(jsonEncode(includeKeywords)),
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
        ),
      );
}

Future<int> _insertTag(
  AppDatabase db, {
  required int? accountId,
  required String name,
  bool isShared = false,
  String? sharedFeedUrl,
}) {
  return db.into(db.tags).insert(
        TagsCompanion.insert(
          name: name,
          createdAt: DateTime(2026),
          isShared: Value(isShared),
          sharedFeedUrl: Value(sharedFeedUrl),
        ).copyWith(accountId: Value(accountId)),
      );
}

Future<List<int>> _taggedItemIds(AppDatabase db, int tagId) async {
  final rows = await (db.select(db.taggedItems)
        ..where((t) => t.tagId.equals(tagId)))
      .get();
  return rows.map((row) => row.itemId).toList()..sort();
}

void main() {
  late AppDatabase db;
  late TagRepository tagRepository;
  late FilterActionService service;

  setUp(() async {
    db = AppDatabase.forTesting();
    tagRepository = TagRepository(db: db);
    service = FilterActionService(
      db: db,
      tagRepository: tagRepository,
      autoPublishChecker: (_, __) async => false,
    );
    await tagRepository.initializeBuiltInTags();
  });

  tearDown(() async {
    await db.close();
  });

  test('previewMatches counts existing matches and writes nothing', () async {
    final filterId = await _insertFilter(
      db,
      accountId: 1,
      name: 'Flutter',
      includeKeywords: ['flutter'],
    );
    await _insertArticle(db,
        accountId: 1, title: 'Flutter one', url: 'https://e/1');
    await _insertArticle(db,
        accountId: 1, title: 'Flutter two', url: 'https://e/2');
    await _insertArticle(db,
        accountId: 1, title: 'Unrelated', url: 'https://e/3');
    await _insertArticle(db,
        accountId: 2, title: 'Flutter other account', url: 'https://e/4');

    final filter = await (db.select(db.filters)
          ..where((t) => t.id.equals(filterId)))
        .getSingle();
    final preview = await service.previewMatches(
      accountId: 1,
      criteria: filter,
      sampleLimit: 1,
    );

    expect(preview.matchCount, 2);
    expect(preview.sampleTitles, hasLength(1));
    expect(await db.select(db.taggedItems).get(), isEmpty);
    expect(await db.select(db.homeEntries).get(), isEmpty);
  });

  test('preview preserves null account scope, ordering and body matching',
      () async {
    await _insertFilter(db, accountId: null, name: 'All');
    final filter = await db.select(db.filters).getSingle();
    final first = await _insertArticle(db,
        accountId: null, title: 'First', url: 'https://e/1');
    await _insertArticle(db,
        accountId: null, title: 'Second', url: 'https://e/2');
    await _insertArticle(db, accountId: 1, title: 'Other', url: 'https://e/3');
    await (db.update(db.feedItems)..where((t) => t.id.equals(first)))
        .write(const FeedItemsCompanion(content: Value('正文 Kelvin')));
    final all = await service.previewMatches(
        accountId: null, criteria: filter, sampleLimit: 1);
    expect(all.matchCount, 2);
    expect(all.sampleTitles, ['Second']);
    final body = await service.previewMatches(
        accountId: null,
        criteria: filter.copyWith(
          includeKeywords: '["kelvin"]',
          mediaTypes: '["article"]',
          feedTypes: '["blog"]',
        ));
    expect(body.matchCount, 1);
    expect(body.sampleTitles, ['First']);
  });

  test('batch failure rolls back all chunks and retries only the failed target',
      () async {
    final filterId = await _insertFilter(db, accountId: 1, name: 'News');
    final tagId = await _insertTag(db, accountId: 1, name: 'Private');
    await service.saveConfig(
        accountId: 1,
        filterId: filterId,
        enabled: true,
        tagIds: [tagId],
        addToLater: true);
    final feedId = await _feedFor(db, 1);
    final now = DateTime(2026);
    await db.batch((batch) {
      for (var i = 0; i < 501; i++) {
        batch.insert(
            db.feedItems,
            FeedItemsCompanion.insert(
              feedId: feedId,
              title: 'News $i',
              url: 'https://e/$i',
              accountId: const Value(1),
              publishedAt: now,
              fetchedAt: now,
              createdAt: now,
            ));
      }
    });
    final items = await db.select(db.feedItems).get();
    final ids = items.map((item) => item.id).toList()..sort();
    await tagRepository.tagItem(tagId, ids.first);
    await db.customStatement(
        '''CREATE TRIGGER fail_last BEFORE INSERT ON tagged_items
      WHEN NEW.tag_id = $tagId AND NEW.item_id = ${ids.last}
      BEGIN SELECT RAISE(ABORT, 'retry'); END''');
    expect(await service.runPending(accountId: 1), 501);
    expect(await _taggedItemIds(db, tagId), [ids.first]);
    expect((await tagRepository.getTagById(tagId))!.itemCount, 1);
    final config = await service.loadConfig(accountId: 1, filterId: filterId);
    expect(config.watermarks[filterLaterTarget], ids.last);
    expect(config.watermarks[filterTagTarget(tagId)], 0);
    await db.customStatement('DROP TRIGGER fail_last');
    expect(await service.runPending(accountId: 1), 501);
    expect(await _taggedItemIds(db, tagId), ids);
    expect((await tagRepository.getTagById(tagId))!.itemCount, ids.length);
    expect(
        (await db.select(db.taggedItems).get())
            .every((row) => row.accountId == 1),
        isTrue);
    expect(await service.runPending(accountId: 1), 0);
  });

  test('saveConfig and loadConfig round-trip per account/filter', () async {
    final filterId = await _insertFilter(db, accountId: 1, name: 'News');
    final tagId =
        await _insertTag(db, accountId: 1, name: 'Read later privately');

    await service.saveConfig(
      accountId: 1,
      filterId: filterId,
      enabled: true,
      tagIds: [tagId],
      addToLater: true,
    );

    final loaded = await service.loadConfig(accountId: 1, filterId: filterId);
    expect(loaded.enabled, isTrue);
    expect(loaded.tagIds, [tagId]);
    expect(loaded.addToLater, isTrue);

    // Another account/filter sees nothing.
    expect(
      (await service.loadConfig(accountId: 2, filterId: filterId)).enabled,
      isFalse,
    );
    expect(
      (await service.loadConfig(accountId: 1, filterId: filterId + 1)).enabled,
      isFalse,
    );

    await service.saveConfig(
      accountId: 1,
      filterId: filterId,
      enabled: false,
      tagIds: [],
      addToLater: false,
    );
    final disabled = await service.loadConfig(accountId: 1, filterId: filterId);
    expect(disabled.enabled, isFalse);
    expect(disabled.targetKeys, isEmpty);
  });

  test('rejects shared, cross-account and auto-published tags', () async {
    final filterId = await _insertFilter(db, accountId: 1, name: 'News');
    final sharedTag =
        await _insertTag(db, accountId: 1, name: 'Shared', isShared: true);
    final publicUrlTag = await _insertTag(db,
        accountId: 1, name: 'Public URL', sharedFeedUrl: 'https://e/feed.json');
    final otherAccountTag =
        await _insertTag(db, accountId: 2, name: 'Other account');
    final autoPublishedTag =
        await _insertTag(db, accountId: 1, name: 'Auto published');

    for (final tagId in [sharedTag, publicUrlTag, otherAccountTag]) {
      await expectLater(
        service.saveConfig(
          accountId: 1,
          filterId: filterId,
          enabled: true,
          tagIds: [tagId],
          addToLater: false,
        ),
        throwsA(isA<StateError>()),
      );
    }

    final autoPublishService = FilterActionService(
      db: db,
      tagRepository: tagRepository,
      autoPublishChecker: (_, tagId) async => tagId == autoPublishedTag,
    );
    await expectLater(
      autoPublishService.saveConfig(
        accountId: 1,
        filterId: filterId,
        enabled: true,
        tagIds: [autoPublishedTag],
        addToLater: false,
      ),
      throwsA(isA<StateError>()),
    );
  });

  test('only new articles are processed after config save', () async {
    final filterId = await _insertFilter(
      db,
      accountId: 1,
      name: 'Flutter',
      includeKeywords: ['flutter'],
    );
    final tagId = await _insertTag(db, accountId: 1, name: 'Private');
    await _insertArticle(db,
        accountId: 1, title: 'Old flutter', url: 'https://e/old');
    await _insertArticle(db,
        accountId: 1, title: 'Old other', url: 'https://e/old-other');

    await service.saveConfig(
      accountId: 1,
      filterId: filterId,
      enabled: true,
      tagIds: [tagId],
      addToLater: false,
    );
    expect(await service.runPending(accountId: 1), 0);
    expect(await _taggedItemIds(db, tagId), isEmpty);

    final newMatch = await _insertArticle(db,
        accountId: 1, title: 'New flutter', url: 'https://e/new');
    await _insertArticle(db,
        accountId: 1, title: 'New other', url: 'https://e/new-other');

    expect(await service.runPending(accountId: 1), 1);
    expect(await _taggedItemIds(db, tagId), [newMatch]);
  });

  test('adds both Later and private tags and is idempotent', () async {
    final filterId = await _insertFilter(
      db,
      accountId: 1,
      name: 'Flutter',
      includeKeywords: ['flutter'],
    );
    final tagId = await _insertTag(db, accountId: 1, name: 'Private');
    await service.saveConfig(
      accountId: 1,
      filterId: filterId,
      enabled: true,
      tagIds: [tagId],
      addToLater: true,
    );
    final newMatch = await _insertArticle(db,
        accountId: 1, title: 'New flutter', url: 'https://e/new');

    expect(await service.runPending(accountId: 1), 2);
    final later = await tagRepository.getLaterTag();
    expect(later, isNotNull);
    expect(await _taggedItemIds(db, tagId), [newMatch]);
    expect(await _taggedItemIds(db, later!.id), [newMatch]);

    // Replay does not duplicate associations or counts.
    expect(await service.runPending(accountId: 1), 0);
    final tagRows = await db.select(db.taggedItems).get();
    expect(tagRows, hasLength(2));
    final refreshed = await tagRepository.getTagById(tagId);
    expect(refreshed!.itemCount, 1);
  });

  test('accounts stay isolated even when filters match shared-shaped data',
      () async {
    final filterA = await _insertFilter(
      db,
      accountId: 1,
      name: 'Flutter A',
      includeKeywords: ['flutter'],
    );
    final filterB = await _insertFilter(
      db,
      accountId: 2,
      name: 'Flutter B',
      includeKeywords: ['flutter'],
    );
    final tagA = await _insertTag(db, accountId: 1, name: 'Private A');
    final tagB = await _insertTag(db, accountId: 2, name: 'Private B');

    await service.saveConfig(
      accountId: 1,
      filterId: filterA,
      enabled: true,
      tagIds: [tagA],
      addToLater: false,
    );
    await service.saveConfig(
      accountId: 2,
      filterId: filterB,
      enabled: true,
      tagIds: [tagB],
      addToLater: false,
    );

    final articleA = await _insertArticle(db,
        accountId: 1, title: 'Flutter A', url: 'https://e/a');
    final articleB = await _insertArticle(db,
        accountId: 2, title: 'Flutter B', url: 'https://e/b');

    await service.runPending(accountId: 1);
    expect(await _taggedItemIds(db, tagA), [articleA]);
    expect(await _taggedItemIds(db, tagB), isEmpty);

    await service.runPending(accountId: 2);
    expect(await _taggedItemIds(db, tagB), [articleB]);
    expect(await _taggedItemIds(db, tagA), [articleA]);
  });

  test('disabled actions do not tag and re-enabling does not backfill',
      () async {
    final filterId = await _insertFilter(
      db,
      accountId: 1,
      name: 'Flutter',
      includeKeywords: ['flutter'],
    );
    final tagId = await _insertTag(db, accountId: 1, name: 'Private');
    await service.saveConfig(
      accountId: 1,
      filterId: filterId,
      enabled: false,
      tagIds: [tagId],
      addToLater: false,
    );
    await _insertArticle(db,
        accountId: 1, title: 'Flutter while off', url: 'https://e/off');
    expect(await service.runPending(accountId: 1), 0);
    expect(await _taggedItemIds(db, tagId), isEmpty);

    // Re-enabling starts a fresh cursor: the article from the off period is
    // old now and must not be retroactively tagged.
    await service.saveConfig(
      accountId: 1,
      filterId: filterId,
      enabled: true,
      tagIds: [tagId],
      addToLater: false,
    );
    expect(await service.runPending(accountId: 1), 0);
    expect(await _taggedItemIds(db, tagId), isEmpty);

    final newer = await _insertArticle(db,
        accountId: 1, title: 'Flutter after on', url: 'https://e/on');
    expect(await service.runPending(accountId: 1), 1);
    expect(await _taggedItemIds(db, tagId), [newer]);
  });

  test('runFilterActionsAfterSync triggers only for the active account',
      () async {
    final filterId = await _insertFilter(
      db,
      accountId: 1,
      name: 'Flutter',
      includeKeywords: ['flutter'],
    );
    final tagId = await _insertTag(db, accountId: 1, name: 'Private');
    await service.saveConfig(
      accountId: 1,
      filterId: filterId,
      enabled: true,
      tagIds: [tagId],
      addToLater: false,
    );
    final article = await _insertArticle(db,
        accountId: 1, title: 'Flutter new', url: 'https://e/new');

    // Stale account during sync completion -> no writes.
    expect(
      await runFilterActionsAfterSync(
        resolveAccount: () async => 1,
        currentAccount: () => 2,
        service: service,
      ),
      0,
    );
    expect(await _taggedItemIds(db, tagId), isEmpty);

    final applied = await runFilterActionsAfterSync(
      resolveAccount: () async => 1,
      currentAccount: () => 1,
      service: service,
      isMounted: () => true,
    );
    expect(applied, 1);
    expect(await _taggedItemIds(db, tagId), [article]);
  });
}
