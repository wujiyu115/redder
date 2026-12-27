import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/models/filter_matcher.dart';
import 'package:reeder/data/models/search_options.dart';
import 'package:reeder/data/repositories/tag_repository.dart';
import 'package:reeder/data/services/filter_action_service.dart';
import 'package:reeder/data/services/json_feed_auto_publish_service.dart';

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
  String? content,
}) async {
  final feedId = await _feedFor(db, accountId);
  final at = DateTime(2026);
  return db.into(db.feedItems).insert(
        FeedItemsCompanion.insert(
          feedId: feedId,
          title: title,
          url: url,
          publishedAt: at,
          fetchedAt: at,
          createdAt: at,
        ).copyWith(
          accountId: Value(accountId),
          content: Value(content),
        ),
      );
}

Future<int> _insertFilter(
  AppDatabase db, {
  required int? accountId,
  required String name,
  List<String> includeKeywords = const [],
  FilterMatchMode matchMode = FilterMatchMode.any,
  String? savedSearch,
}) {
  return db.into(db.filters).insert(
        FiltersCompanion.insert(
          name: name,
          accountId: Value(accountId),
          savedSearch: Value(savedSearch),
          includeKeywords:
              Value(encodeFilterIncludeKeywords(includeKeywords, matchMode)),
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

class _HookTagRepository extends TagRepository {
  _HookTagRepository({super.db, required this.onTag});
  final Future<void> Function() onTag;

  @override
  Future<int> tagItems(int tagId, List<int> itemIds,
      {required int? accountId}) async {
    await onTag();
    return super.tagItems(tagId, itemIds, accountId: accountId);
  }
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

  test('previewMatches honors legacy any-mode filters', () async {
    final filterId = await _insertFilter(
      db,
      accountId: 1,
      name: 'Legacy',
      includeKeywords: ['flutter', 'rust'],
    );
    final filter = await (db.select(db.filters)
          ..where((t) => t.id.equals(filterId)))
        .getSingle();
    // Old rows stayed a plain JSON list and default to match-any.
    expect(filter.includeKeywords, '["flutter","rust"]');
    expect(filter.matchMode, FilterMatchMode.any);
    await _insertArticle(db,
        accountId: 1, title: 'Flutter only', url: 'https://e/1');
    await _insertArticle(db,
        accountId: 1, title: 'Rust only', url: 'https://e/2');
    await _insertArticle(db,
        accountId: 1, title: 'Dart only', url: 'https://e/3');

    final preview = await service.previewMatches(
      accountId: 1,
      criteria: filter,
      sampleLimit: 5,
    );
    expect(preview.matchCount, 2);
    expect(preview.sampleTitles, ['Rust only', 'Flutter only']);
  });

  test(
      'previewMatches honors match-all rules, account scope and writes nothing',
      () async {
    final filterId = await _insertFilter(
      db,
      accountId: 1,
      name: 'All',
      includeKeywords: ['flutter', 'dart'],
      matchMode: FilterMatchMode.all,
    );
    await (db.update(db.filters)..where((t) => t.id.equals(filterId))).write(
      const FiltersCompanion(excludeKeywords: Value('["spam"]')),
    );
    await _insertArticle(db,
        accountId: 1, title: 'Flutter Dart', url: 'https://e/match');
    await _insertArticle(db,
        accountId: 1, title: 'Flutter only', url: 'https://e/partial');
    await _insertArticle(db,
        accountId: 1, title: 'Flutter Dart spam', url: 'https://e/excluded');
    await _insertArticle(db,
        accountId: 2, title: 'Flutter Dart other', url: 'https://e/other');
    await _insertArticle(db,
        accountId: null, title: 'Flutter Dart local', url: 'https://e/local');

    final filter = await (db.select(db.filters)
          ..where((t) => t.id.equals(filterId)))
        .getSingle();
    final preview = await service.previewMatches(
      accountId: 1,
      criteria: filter,
      sampleLimit: 5,
    );

    expect(preview.matchCount, 1);
    expect(preview.sampleTitles, ['Flutter Dart']);
    expect(await db.select(db.taggedItems).get(), isEmpty);
    expect(await db.select(db.homeEntries).get(), isEmpty);
    final after = await (db.select(db.filters)
          ..where((t) => t.id.equals(filterId)))
        .getSingle();
    expect(after, filter);
  });

  test('runPending applies match-all rules to new articles only', () async {
    final filterId = await _insertFilter(
      db,
      accountId: 1,
      name: 'All',
      includeKeywords: ['flutter', 'dart'],
      matchMode: FilterMatchMode.all,
    );
    final tagId = await _insertTag(db, accountId: 1, name: 'Private');
    await _insertArticle(db,
        accountId: 1, title: 'Old Flutter Dart', url: 'https://e/old');
    await service.saveConfig(
      accountId: 1,
      filterId: filterId,
      enabled: true,
      tagIds: [tagId],
      addToLater: false,
    );

    final match = await _insertArticle(db,
        accountId: 1, title: 'New Flutter Dart', url: 'https://e/new-match');
    await _insertArticle(db,
        accountId: 1, title: 'New Flutter only', url: 'https://e/new-partial');
    await _insertArticle(db,
        accountId: 2, title: 'New Flutter Dart', url: 'https://e/new-other');

    expect(await service.runPending(accountId: 1), 1);
    expect(await _taggedItemIds(db, tagId), [match]);
  });

  test('runPending does not overwrite a config saved while scanning', () async {
    final filterId = await _insertFilter(db,
        accountId: 1, name: 'Concurrent', includeKeywords: ['flutter']);
    final tagId = await _insertTag(db, accountId: 1, name: 'Private');
    await service.saveConfig(
        accountId: 1,
        filterId: filterId,
        enabled: true,
        tagIds: [tagId],
        addToLater: false);
    await _insertArticle(db,
        accountId: 1, title: 'Flutter news', url: 'https://e/concurrent');
    var saved = false;
    final hooked = FilterActionService(
      db: db,
      tagRepository: _HookTagRepository(
          db: db,
          onTag: () async {
            if (saved) return;
            saved = true;
            await service.saveConfig(
                accountId: 1,
                filterId: filterId,
                enabled: false,
                tagIds: [tagId],
                addToLater: false);
          }),
      autoPublishChecker: (_, __) async => false,
    );

    expect(await hooked.runPending(accountId: 1), 0);
    expect(await _taggedItemIds(db, tagId), isEmpty);
    expect((await tagRepository.getTagById(tagId))!.itemCount, 0);
    final config = await service.loadConfig(accountId: 1, filterId: filterId);
    expect(config.enabled, isFalse);
    expect(config.watermarks[filterTagTarget(tagId)], 0);
  });

  for (final change in [
    'delete',
    'replace',
    're-enable',
    'edit filter',
    'delete filter'
  ]) {
    test('runPending drops stale targets after $change during privacy check',
        () async {
      final id = await _insertFilter(db, accountId: 1, name: 'News');
      final first = await _insertTag(db, accountId: 1, name: 'First');
      final second = await _insertTag(db, accountId: 1, name: 'Second');
      final replacement = await _insertTag(db, accountId: 1, name: 'New');
      Future<void> save(bool enabled, List<int> tags) => service.saveConfig(
          accountId: 1,
          filterId: id,
          enabled: enabled,
          tagIds: tags,
          addToLater: false);
      await save(true, [first, second]);
      final item = await _insertArticle(db,
          accountId: 1, title: 'Article', url: 'https://e/item');
      var edited = false;
      final runner = FilterActionService(
          db: db,
          autoPublishChecker: (_, __) async {
            if (edited) return false;
            edited = true;
            switch (change) {
              case 'delete':
                await service.deleteConfig(accountId: 1, filterId: id);
              case 'replace':
                await save(true, [replacement]);
              case 're-enable':
                await save(false, [first, second]);
                await _insertArticle(db,
                    accountId: 1, title: 'Off', url: 'https://e/off');
                await save(true, [first, second]);
              case 'edit filter':
                await (db.update(db.filters)..where((t) => t.id.equals(id)))
                    .write(const FiltersCompanion(
                        includeKeywords: Value('["changed"]')));
              case 'delete filter':
                await (db.delete(db.filters)..where((t) => t.id.equals(id)))
                    .go();
            }
            return false;
          });
      expect(await runner.runPending(accountId: 1), 0);
      expect(edited, isTrue);
      expect(await db.select(db.taggedItems).get(), isEmpty);
      final config = await service.loadConfig(accountId: 1, filterId: id);
      switch (change) {
        case 'delete':
          expect(await db.select(db.homeEntries).get(), isEmpty);
        case 'replace':
          expect(config.tagIds, [replacement]);
          expect(config.watermarks, {filterTagTarget(replacement): item});
        case 're-enable':
          expect(config.enabled, isTrue);
          expect(config.watermarks.values, everyElement(greaterThan(item)));
        default:
          expect(config.watermarks.values, everyElement(0));
      }
    });
  }

  test('concurrent runs cannot rewind a newer cursor or apply twice', () async {
    final id = await _insertFilter(db, accountId: 1, name: 'Concurrent');
    final tag = await _insertTag(db, accountId: 1, name: 'Private');
    await service.saveConfig(
        accountId: 1,
        filterId: id,
        enabled: true,
        tagIds: [tag],
        addToLater: false);
    final first = await _insertArticle(db,
        accountId: 1, title: 'First', url: 'https://e/first');
    late int last;
    final runner = FilterActionService(
        db: db,
        autoPublishChecker: (_, __) async {
          last = await _insertArticle(db,
              accountId: 1, title: 'Last', url: 'https://e/last');
          expect(await service.runPending(accountId: 1), 2);
          return false;
        });
    expect(await runner.runPending(accountId: 1), 0);
    expect(await _taggedItemIds(db, tag), [first, last]);
    final config = await service.loadConfig(accountId: 1, filterId: id);
    expect(config.watermarks[filterTagTarget(tag)], last);
  });

  test('switching accounts mid-write rolls back the target and its cursor',
      () async {
    final id = await _insertFilter(db, accountId: 1, name: 'Active');
    final tag = await _insertTag(db, accountId: 1, name: 'Private');
    await service.saveConfig(
        accountId: 1,
        filterId: id,
        enabled: true,
        tagIds: [tag],
        addToLater: true);
    await _insertArticle(db,
        accountId: 1, title: 'Article', url: 'https://e/new');
    var active = true;
    final runner = FilterActionService(
        db: db,
        tagRepository: _HookTagRepository(
            db: db,
            onTag: () async {
              active = false;
            }),
        autoPublishChecker: (_, __) async => false);
    expect(
        await runner.runPending(accountId: 1, isStillActive: () => active), 0);
    expect(active, isFalse);
    expect(await db.select(db.taggedItems).get(), isEmpty);
    final config = await service.loadConfig(accountId: 1, filterId: id);
    expect(config.watermarks.values, everyElement(0));
    expect(await service.runPending(accountId: 1), 2);
  });

  test('a failed cursor update rolls back associations and itemCount',
      () async {
    final id = await _insertFilter(db, accountId: 1, name: 'Atomic');
    final tag = await _insertTag(db, accountId: 1, name: 'Private');
    await service.saveConfig(
        accountId: 1,
        filterId: id,
        enabled: true,
        tagIds: [tag],
        addToLater: false);
    await _insertArticle(db, accountId: 1, title: 'New', url: 'https://e/new');
    await db.customStatement(
        '''CREATE TRIGGER fail_cursor BEFORE UPDATE ON home_entries
      BEGIN SELECT RAISE(ABORT, 'cursor failure'); END''');
    expect(await service.runPending(accountId: 1), 0);
    expect(await _taggedItemIds(db, tag), isEmpty);
    expect((await tagRepository.getTagById(tag))!.itemCount, 0);
    await db.customStatement('DROP TRIGGER fail_cursor');
    expect(await service.runPending(accountId: 1), 1);
  });

  for (final reason in [
    'shared',
    'url',
    'auto-published',
    'checker failure',
    'missing plugin'
  ]) {
    test('Later fails closed on $reason during save and execution', () async {
      final id = await _insertFilter(db, accountId: 1, name: 'Later');
      final later = (await tagRepository.getLaterTag())!;
      final private = await _insertTag(db, accountId: 1, name: 'Private');
      await service.saveConfig(
          accountId: 1,
          filterId: id,
          enabled: true,
          tagIds: [private],
          addToLater: true);
      final item = await _insertArticle(db,
          accountId: 1, title: 'Later', url: 'https://e/later');
      await (db.update(db.tags)..where((t) => t.id.equals(later.id))).write(
          TagsCompanion(
              isShared: Value(reason == 'shared'),
              sharedFeedUrl:
                  Value(reason == 'url' ? 'https://e/public' : null)));
      final runner = FilterActionService(
          db: db,
          autoPublishChecker: (_, tagId) async {
            if (reason == 'missing plugin') throw MissingPluginException();
            if (tagId != later.id) return false;
            if (reason == 'checker failure') throw StateError('unavailable');
            return reason == 'auto-published';
          });
      await expectLater(
          runner.saveConfig(
              accountId: 1,
              filterId: id,
              enabled: true,
              tagIds: [],
              addToLater: true),
          throwsStateError);
      final blockedAll = reason == 'missing plugin';
      expect(await runner.runPending(accountId: 1), blockedAll ? 0 : 1);
      expect(await _taggedItemIds(db, later.id), isEmpty);
      expect(await _taggedItemIds(db, private), blockedAll ? [] : [item]);
      final config = await service.loadConfig(accountId: 1, filterId: id);
      expect(config.watermarks[filterLaterTarget], 0);
      if (blockedAll) {
        expect(await runner.listSelectableTags(1), isEmpty);
        await runner.saveConfig(
            accountId: 1,
            filterId: id,
            enabled: false,
            tagIds: [private],
            addToLater: true);
        expect((await runner.loadConfig(accountId: 1, filterId: id)).enabled,
            isFalse);
        expect(
            await runner.isTagSelectable(
                (await tagRepository.getTagById(private))!, 1),
            isFalse);
      }
    });
  }

  test('Later becoming auto-published during a batch cancels the write',
      () async {
    final id = await _insertFilter(db, accountId: 1, name: 'Privacy');
    await service.saveConfig(
        accountId: 1,
        filterId: id,
        enabled: true,
        tagIds: [],
        addToLater: true);
    await _insertArticle(db, accountId: 1, title: 'New', url: 'https://e/new');
    var published = false;
    final runner = FilterActionService(
        db: db,
        tagRepository: _HookTagRepository(
            db: db,
            onTag: () async {
              published = true;
            }),
        autoPublishChecker: (_, __) async => published);
    expect(await runner.runPending(accountId: 1), 0);
    expect(published, isTrue);
    expect(await db.select(db.taggedItems).get(), isEmpty);
    expect((await tagRepository.getLaterTag())!.itemCount, 0);
    expect(await service.runPending(accountId: 1), 1);
  });

  test('default storage blocks Later and fails closed for a malformed index',
      () async {
    final id = await _insertFilter(db, accountId: 1, name: 'Private');
    final tag = await _insertTag(db, accountId: 1, name: 'Custom');
    final later = (await tagRepository.getLaterTag())!;
    await service.saveConfig(
        accountId: 1,
        filterId: id,
        enabled: true,
        tagIds: [tag],
        addToLater: true);
    await _insertArticle(db,
        accountId: 1, title: 'News', url: 'https://e/news');
    final key = JsonFeedAutoPublishService.storageKeyFor(
        accountId: 1, tagId: later.id, directoryUrl: 'https://e/share');
    const index = '${JsonFeedAutoPublishService.keyPrefix}.index.account-1';
    FlutterSecureStorage.setMockInitialValues(
        {index: '["$key"]', key: 'corrupt'});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final runner = FilterActionService(db: db);
    expect(await runner.runPending(accountId: 1), 1);
    expect(await _taggedItemIds(db, later.id), isEmpty);
    await const FlutterSecureStorage().write(key: index, value: '{');
    await _insertArticle(db,
        accountId: 1, title: 'More', url: 'https://e/more');
    expect(await runner.runPending(accountId: 1), 0);
    expect(await runner.listSelectableTags(1), isEmpty);
    expect(
        await runner.isTagSelectable((await tagRepository.getTagById(tag))!, 1),
        isFalse);
    await expectLater(
        runner.saveConfig(
            accountId: 1,
            filterId: id,
            enabled: true,
            tagIds: [],
            addToLater: true),
        throwsStateError);
    expect(await _taggedItemIds(db, later.id), isEmpty);
  });

  test('a config deletion during the final privacy check survives cancellation',
      () async {
    final id = await _insertFilter(db, accountId: 1, name: 'Delete');
    await service.saveConfig(
        accountId: 1,
        filterId: id,
        enabled: true,
        tagIds: [],
        addToLater: true);
    await _insertArticle(db,
        accountId: 1, title: 'News', url: 'https://e/news');
    var checks = 0;
    final runner = FilterActionService(
        db: db,
        autoPublishChecker: (_, __) async {
          if (++checks == 2) {
            await service.deleteConfig(accountId: 1, filterId: id);
          }
          return false;
        });
    expect(await runner.runPending(accountId: 1), 0);
    expect(await db.select(db.homeEntries).get(), isEmpty);
    expect(await db.select(db.taggedItems).get(), isEmpty);
    expect((await tagRepository.getLaterTag())!.itemCount, 0);
  });

  test('runPending skips an auto-action tag that becomes shared after saving',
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
    await (db.update(db.tags)..where((t) => t.id.equals(tagId)))
        .write(const TagsCompanion(isShared: Value(true)));
    await _insertArticle(db,
        accountId: 1, title: 'New flutter', url: 'https://e/new');

    expect(await service.runPending(accountId: 1), 0);
    expect(await _taggedItemIds(db, tagId), isEmpty);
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

  test('previewMatches counts saved-search matches beyond the old 10k window',
      () async {
    final filterId = await _insertFilter(
      db,
      accountId: 1,
      name: 'Saved',
      savedSearch: const SavedSearch(
        'alpha',
        SearchOptions(field: SearchField.title),
      ).encode(),
    );
    final filter = await (db.select(db.filters)
          ..where((t) => t.id.equals(filterId)))
        .getSingle();
    final feedId = await _feedFor(db, 1);
    final now = DateTime(2026);
    const total = 10001;
    await db.batch((batch) {
      for (var i = 0; i < total; i++) {
        batch.insert(
            db.feedItems,
            FeedItemsCompanion.insert(
              feedId: feedId,
              title: 'Alpha $i',
              url: 'https://e/saved/$i',
              accountId: const Value(1),
              publishedAt: now,
              fetchedAt: now,
              createdAt: now,
            ));
      }
    });

    final preview = await service.previewMatches(
      accountId: 1,
      criteria: filter,
      sampleLimit: 2,
    );
    expect(preview.matchCount, total);
    expect(preview.sampleTitles, ['Alpha 10000', 'Alpha 9999']);
  });

  test(
      'saved search processes over 10k matches by ID across an empty page and reversed dates',
      () async {
    final id = await _insertFilter(db,
        accountId: 1,
        name: 'Saved',
        savedSearch: const SavedSearch(
                'alpha', SearchOptions(field: SearchField.title, unread: true))
            .encode());
    final tag = await _insertTag(db, accountId: 1, name: 'Private');
    await service.saveConfig(
        accountId: 1,
        filterId: id,
        enabled: true,
        tagIds: [tag],
        addToLater: false);
    final feed = await _feedFor(db, 1);
    final now = DateTime(2026);
    const total = 11002;
    await db.batch((batch) {
      for (var i = 1; i <= total; i++) {
        batch.insert(
            db.feedItems,
            FeedItemsCompanion.insert(
              feedId: feed,
              title: 'Alpha $i',
              url: 'https://e/saved/$i',
              accountId: const Value(1),
              isRead: Value((i > 1000 && i <= 2000) || i == total),
              publishedAt: now.subtract(Duration(seconds: i ~/ 2)),
              fetchedAt: now,
              createdAt: now,
            ));
      }
    });
    await _insertArticle(db,
        accountId: 2, title: 'Alpha', url: 'https://e/other');
    expect(await service.runPending(accountId: 1), 10001);
    expect(await _taggedItemIds(db, tag), [
      for (var i = 1; i < total; i++)
        if (i <= 1000 || i > 2000) i,
    ]);
    final config = await service.loadConfig(accountId: 1, filterId: id);
    expect(config.watermarks[filterTagTarget(tag)], total);
    expect(await service.runPending(accountId: 1), 0);
  });

  test('keyword batches roll back earlier pages and retry long body matches',
      () async {
    final id = await _insertFilter(db,
        accountId: 1, name: 'Long', includeKeywords: ['needle']);
    final tag = await _insertTag(db, accountId: 1, name: 'Private');
    await service.saveConfig(
        accountId: 1,
        filterId: id,
        enabled: true,
        tagIds: [tag],
        addToLater: false);
    final body = 'x' * 16000;
    final ids = <int>[];
    for (var i = 0; i < 205; i++) {
      final item = await _insertArticle(db,
          accountId: 1,
          title: 'Long $i',
          url: 'https://e/long/$i',
          content: i.isEven ? '$body needle' : body);
      if (i.isEven) ids.add(item);
    }
    await db.customStatement(
        '''CREATE TRIGGER fail_last BEFORE INSERT ON tagged_items
      WHEN NEW.item_id = ${ids.last} BEGIN SELECT RAISE(ABORT, 'last page'); END''');
    expect(await service.runPending(accountId: 1), 0);
    expect(await _taggedItemIds(db, tag), isEmpty);
    expect((await tagRepository.getTagById(tag))!.itemCount, 0);
    final config = await service.loadConfig(accountId: 1, filterId: id);
    expect(config.watermarks[filterTagTarget(tag)], 0);
    await db.customStatement('DROP TRIGGER fail_last');
    expect(await service.runPending(accountId: 1), ids.length);
    expect(await _taggedItemIds(db, tag), ids);
  });

  test('previewMatches applies saved-search options and account scope',
      () async {
    final filterId = await _insertFilter(
      db,
      accountId: 1,
      name: 'Saved',
      savedSearch: const SavedSearch(
        'needle',
        SearchOptions(unread: true, starred: true),
      ).encode(),
    );
    final filter = await (db.select(db.filters)
          ..where((t) => t.id.equals(filterId)))
        .getSingle();
    final match = await _insertArticle(db,
        accountId: 1, title: 'Needle match', url: 'https://e/match');
    await (db.update(db.feedItems)..where((t) => t.id.equals(match))).write(
      const FeedItemsCompanion(isStarred: Value(true)),
    );
    await _insertArticle(db,
        accountId: 1, title: 'Needle read', url: 'https://e/read');
    final read = await (db.select(db.feedItems)
          ..where((t) => t.url.equals('https://e/read')))
        .getSingle();
    await (db.update(db.feedItems)..where((t) => t.id.equals(read.id))).write(
      const FeedItemsCompanion(isRead: Value(true), isStarred: Value(true)),
    );
    await _insertArticle(db,
        accountId: 1, title: 'Needle unstarred', url: 'https://e/unstarred');
    final other = await _insertArticle(db,
        accountId: 2, title: 'Needle other', url: 'https://e/other');
    await (db.update(db.feedItems)..where((t) => t.id.equals(other))).write(
      const FeedItemsCompanion(isStarred: Value(true)),
    );

    final preview = await service.previewMatches(
      accountId: 1,
      criteria: filter,
      sampleLimit: 5,
    );
    expect(preview.matchCount, 1);
    expect(preview.sampleTitles, ['Needle match']);
  });

  test('previewMatches scans keyword matches across bounded batches', () async {
    final filterId = await _insertFilter(
      db,
      accountId: 1,
      name: 'Needle',
      includeKeywords: ['needle'],
    );
    final filter = await (db.select(db.filters)
          ..where((t) => t.id.equals(filterId)))
        .getSingle();
    var expected = 0;
    for (var i = 0; i < 205; i++) {
      final hasMatch = i.isEven;
      if (hasMatch) expected++;
      await _insertArticle(
        db,
        accountId: 1,
        title: 'Article $i',
        url: 'https://e/batch/$i',
        content: hasMatch ? 'Body with the needle.' : 'Body without it.',
      );
    }

    final preview = await service.previewMatches(
      accountId: 1,
      criteria: filter,
      sampleLimit: 3,
    );
    expect(preview.matchCount, expected);
    expect(preview.sampleTitles, ['Article 204', 'Article 202', 'Article 200']);
  });

  test('previewMatches ignores account mutes and read state', () async {
    final filterId = await _insertFilter(
      db,
      accountId: 1,
      name: 'Flutter',
      includeKeywords: ['flutter'],
    );
    final filter = await (db.select(db.filters)
          ..where((t) => t.id.equals(filterId)))
        .getSingle();
    final id = await _insertArticle(db,
        accountId: 1, title: 'Flutter muted', url: 'https://e/muted');
    await (db.update(db.feedItems)..where((t) => t.id.equals(id))).write(
      const FeedItemsCompanion(isRead: Value(true)),
    );
    final feedId = await _feedFor(db, 1);
    final until =
        DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch;
    await db.into(db.homeEntries).insert(
          HomeEntriesCompanion.insert(
            scope: 1,
            name: 'mute:source:$feedId:$until',
          ),
        );

    final preview = await service.previewMatches(
      accountId: 1,
      criteria: filter,
      sampleLimit: 5,
    );
    expect(preview.matchCount, 1);
    expect(preview.sampleTitles, ['Flutter muted']);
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
