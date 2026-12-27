import 'dart:convert';

import 'package:drift/drift.dart';

import '../../core/database/app_database.dart';
import '../../core/utils/app_logger.dart';
import '../datasources/local/article_local_ds.dart';
import '../datasources/local/article_search.dart';
import '../models/feed.dart';
import '../models/filter_matcher.dart';
import '../models/search_options.dart';
import '../models/tag.dart';
import '../repositories/article_repository.dart';
import '../repositories/tag_repository.dart';
import 'json_feed_auto_publish_service.dart';

const String filterLaterTarget = 'later';
String filterTagTarget(int tagId) => 'tag:$tagId';

/// Whether a tag currently has an auto-publish feed configured for this account.
typedef TagAutoPublishChecker = Future<bool> Function(
    int? accountId, int tagId);

/// Persisted configuration + processed cursor for one filter's auto actions.
class FilterActionConfig {
  const FilterActionConfig({
    this.enabled = false,
    this.tagIds = const [],
    this.addToLater = false,
    this.watermarks = const {},
  });

  final bool enabled;
  final List<int> tagIds;
  final bool addToLater;

  /// Last scanned feed item id per action target key.
  final Map<String, int> watermarks;

  List<String> get targetKeys => [
        if (addToLater) filterLaterTarget,
        ...tagIds.map(filterTagTarget),
      ];

  Map<String, dynamic> toJson() => {
        'version': 1,
        'enabled': enabled,
        'tagIds': tagIds,
        'addToLater': addToLater,
        'watermarks': watermarks,
      };

  static FilterActionConfig fromJson(Map<String, dynamic> json) {
    final rawTagIds = json['tagIds'];
    final rawWatermarks = json['watermarks'];
    return FilterActionConfig(
      enabled: json['enabled'] == true,
      tagIds: rawTagIds is List
          ? rawTagIds.whereType<num>().map((e) => e.toInt()).toList()
          : const [],
      addToLater: json['addToLater'] == true,
      watermarks: rawWatermarks is Map
          ? {
              for (final entry in rawWatermarks.entries)
                if (entry.value is num)
                  entry.key.toString(): (entry.value as num).toInt(),
            }
          : const {},
    );
  }
}

/// Read-only result shown in the filter editor before saving.
class FilterActionPreview {
  const FilterActionPreview({
    required this.matchCount,
    required this.sampleTitles,
  });

  final int matchCount;
  final List<String> sampleTitles;
}

/// Applies saved filter auto actions to newly fetched articles.
///
/// Persistence uses [HomeEntries] rows scoped by account id and filter id.
/// The config JSON lives in the row name because `home_entries` is a key-only
/// table; the account + filter prefix keeps accounts isolated and makes every
/// row deletable by prefix when a filter/account goes away.
class FilterActionService {
  FilterActionService({
    AppDatabase? db,
    TagRepository? tagRepository,
    TagAutoPublishChecker? autoPublishChecker,
  })  : _dbOverride = db,
        _tagRepositoryOverride = tagRepository,
        _autoPublishChecker = autoPublishChecker;

  static const _log = AppLogger('FilterActions');
  static const _prefix = 'filter_action:';
  static const _bodyBatchSize = 64;
  static const _idBatchSize = 1000;

  final AppDatabase? _dbOverride;
  final TagRepository? _tagRepositoryOverride;
  final TagAutoPublishChecker? _autoPublishChecker;

  late final AppDatabase _db = _dbOverride ?? AppDatabase.instance;
  late final TagRepository _tagRepo =
      _tagRepositoryOverride ?? TagRepository(db: _db);

  late final _autoPublishService = JsonFeedAutoPublishService(
    tagRepository: _tagRepo,
    articleRepository:
        ArticleRepository(localDs: ArticleLocalDataSource(db: _db)),
  );

  static int _scope(int? accountId) => accountId ?? 0;
  static String _rowPrefix(int filterId) => '$_prefix$filterId:';

  Expression<bool> _accountScope($FeedItemsTable t, int? accountId) =>
      accountId == null ? t.accountId.isNull() : t.accountId.equals(accountId);

  bool _privateTag(Tag tag, int? accountId, {bool later = false}) =>
      !tag.isShared &&
      tag.sharedFeedUrl == null &&
      (later
          ? tag.isBuiltIn &&
              tag.name == TagNames.laterName &&
              tag.accountId == null
          : !tag.isBuiltIn && tag.accountId == accountId);

  Future<bool> _unpublished(int? accountId, int tagId) async {
    try {
      final checker = _autoPublishChecker;
      return checker != null
          ? !await checker(accountId, tagId)
          : !(await _autoPublishService.publishedTagIds(accountId))
              .contains(tagId);
    } catch (_) {
      return false;
    }
  }

  /// Only private custom tags belonging to this account may be selected.
  Future<bool> isTagSelectable(Tag tag, int? accountId) async =>
      _privateTag(tag, accountId) && await _unpublished(accountId, tag.id);

  /// Private tags that can be selected in the filter editor.
  Future<List<Tag>> listSelectableTags(int? accountId) async {
    final query = _db.select(_db.tags)
      ..where((t) =>
          t.isBuiltIn.equals(false) &
          (accountId == null
              ? t.accountId.isNull()
              : t.accountId.equals(accountId)))
      ..orderBy([
        (t) => OrderingTerm.asc(t.sortOrder),
        (t) => OrderingTerm.asc(t.id),
      ]);
    final tags = await query.get();
    try {
      final published = _autoPublishChecker == null
          ? await _autoPublishService.publishedTagIds(accountId)
          : null;
      return [
        for (final tag in tags)
          if (_privateTag(tag, accountId) &&
              (published != null
                  ? !published.contains(tag.id)
                  : await _unpublished(accountId, tag.id)))
            tag,
      ];
    } catch (_) {
      return [];
    }
  }

  Future<HomeEntry?> _configRow(int? accountId, int filterId) {
    final prefix = _rowPrefix(filterId);
    return (_db.select(_db.homeEntries)
          ..where((t) =>
              t.scope.equals(_scope(accountId)) &
              t.name.substr(1, prefix.length).equals(prefix))
          ..limit(1))
        .getSingleOrNull();
  }

  /// Loads the saved action config; missing/corrupt rows stay disabled.
  Future<FilterActionConfig> loadConfig({
    required int? accountId,
    required int filterId,
  }) async {
    final row = await _configRow(accountId, filterId);
    return _decodeConfig(row, filterId);
  }

  FilterActionConfig _decodeConfig(HomeEntry? row, int filterId) {
    if (row == null) return const FilterActionConfig();
    final prefix = _rowPrefix(filterId);
    if (!row.name.startsWith(prefix)) return const FilterActionConfig();
    try {
      final json = jsonDecode(
        utf8.decode(base64.decode(row.name.substring(prefix.length))),
      );
      if (json is Map<String, dynamic>) {
        return FilterActionConfig.fromJson(json);
      }
    } catch (_) {
      // Ignore corrupt config; the user can save it again from the editor.
    }
    return const FilterActionConfig();
  }

  String _configName(int filterId, FilterActionConfig config) =>
      '${_rowPrefix(filterId)}${base64.encode(utf8.encode(jsonEncode(config.toJson())))}';

  Future<int> _maxItemId(int? accountId) async {
    final maxId = _db.feedItems.id.max();
    final row = await (_db.selectOnly(_db.feedItems)
          ..addColumns([maxId])
          ..where(_accountScope(_db.feedItems, accountId)))
        .getSingle();
    return row.read(maxId) ?? 0;
  }

  /// Saves actions for a filter. Existing targets keep their cursor; new
  /// targets start at the current max item id so old articles are not touched.
  Future<void> saveConfig({
    required int? accountId,
    required int filterId,
    required bool enabled,
    required List<int> tagIds,
    required bool addToLater,
  }) async {
    final uniqueTagIds = tagIds.toSet().toList()..sort();
    await _db.transaction(() async {
      final filter = await _filter(filterId);
      if (filter == null || filter.accountId != accountId) {
        throw StateError('Filter $filterId unavailable for this account');
      }
      // Disabling must remain possible when publication storage is offline.
      if (enabled) {
        for (final id in uniqueTagIds) {
          final tag = await _tagRepo.getTagById(id);
          if (tag == null || !await isTagSelectable(tag, accountId)) {
            throw StateError('Tag $id cannot be used for auto actions');
          }
        }
      }
      if (enabled && addToLater) {
        final current = await _ensureLater(accountId);
        if (current == null ||
            !_privateTag(current, accountId, later: true) ||
            !await _unpublished(accountId, current.id)) {
          throw StateError('Later cannot be used for auto actions');
        }
      }
      final existing =
          await loadConfig(accountId: accountId, filterId: filterId);
      final baseline = await _maxItemId(accountId);
      final watermarks = <String, int>{};
      final next = FilterActionConfig(
        enabled: enabled,
        tagIds: uniqueTagIds,
        addToLater: addToLater,
        watermarks: watermarks,
      );
      for (final key in next.targetKeys) {
        final previous = existing.watermarks[key];
        watermarks[key] =
            previous == null || (!existing.enabled && previous < baseline)
                ? baseline
                : previous;
      }
      // A fresh row id distinguishes a user save even if the JSON is identical.
      await deleteConfig(accountId: accountId, filterId: filterId);
      await _db.into(_db.homeEntries).insert(HomeEntriesCompanion.insert(
            scope: _scope(accountId),
            name: _configName(filterId, next),
          ));
    });
  }

  Future<Tag?> _ensureLater(int? accountId) async {
    final later = await _tagRepo.getLaterTag(accountId: accountId);
    if (later != null) return later;
    await _tagRepo.initializeBuiltInTags(accountId: accountId);
    return _tagRepo.getLaterTag(accountId: accountId);
  }

  Future<Filter?> _filter(int filterId) =>
      (_db.select(_db.filters)..where((t) => t.id.equals(filterId)))
          .getSingleOrNull();

  /// Deletes action config + cursors for one account/filter pair.
  Future<void> deleteConfig({
    required int? accountId,
    required int filterId,
  }) async {
    final prefix = _rowPrefix(filterId);
    await (_db.delete(_db.homeEntries)
          ..where((t) =>
              t.scope.equals(_scope(accountId)) &
              t.name.substr(1, prefix.length).equals(prefix)))
        .go();
  }

  Future<Map<int, FeedType>> _loadFeedTypes(int? accountId) async {
    final query = _db.select(_db.feeds);
    if (accountId != null) {
      query.where((t) => t.accountId.equals(accountId));
    }
    final feeds = await query.get();
    return {for (final feed in feeds) feed.id: feed.type};
  }

  /// Counts existing matches and returns a few sample titles. Writes nothing.
  Future<FilterActionPreview> previewMatches({
    required int? accountId,
    required Filter criteria,
    int sampleLimit = 5,
  }) async {
    if (criteria.savedSearch != null) {
      final search = SavedSearch.decode(criteria.savedSearch!);
      final searcher = ArticleSearch(_db);
      final count = await searcher.count(
        search.query,
        accountId,
        search.options,
      );
      final sampleTitles = sampleLimit <= 0 || count == 0
          ? <String>[]
          : (await searcher.find(
              search.query,
              sampleLimit,
              accountId,
              search.options,
            ))
              .map((row) => row.title)
              .toList();
      return FilterActionPreview(
        matchCount: count,
        sampleTitles: sampleTitles,
      );
    }

    final matcher = FilterMatcher(criteria);
    final items = _db.feedItems;
    final order = [
      OrderingTerm.desc(items.publishedAt),
      OrderingTerm.desc(items.id),
    ];
    final scope = _accountScope(items, accountId);
    final needsFeedType = criteria.feedTypesList.isNotEmpty;
    if (!matcher.needsContent &&
        !needsFeedType &&
        criteria.mediaTypesList.isEmpty) {
      final count = items.id.count();
      final total = await (_db.selectOnly(items)
            ..addColumns([count])
            ..where(scope))
          .getSingle();
      final titles = sampleLimit <= 0
          ? <String>[]
          : await (_db.selectOnly(items)
                ..addColumns([items.title])
                ..where(scope)
                ..orderBy(order)
                ..limit(sampleLimit))
              .map((row) => row.read(items.title)!)
              .get();
      return FilterActionPreview(
          matchCount: total.read(count)!, sampleTitles: titles);
    }
    final feedTypes = needsFeedType
        ? await _loadFeedTypes(accountId)
        : const <int, FeedType>{};
    // Keyword filters need the full article body, so scan in bounded keyset
    // batches instead of loading every article's HTML into memory at once.
    final columns = [
      ...items.$columns.where((column) => !column.$nullable),
      if (matcher.needsContent) ...[items.summary, items.content],
    ];
    final titles = <String>[];
    var count = 0;
    FeedItem? cursor;
    while (true) {
      final query = _db.selectOnly(items)
        ..addColumns(columns)
        ..where(scope)
        ..orderBy(order)
        ..limit(_bodyBatchSize);
      if (cursor != null) {
        final publishedAt = items.publishedAt;
        query.where(
          publishedAt.isSmallerThanValue(cursor.publishedAt) |
              (publishedAt.equals(cursor.publishedAt) &
                  items.id.isSmallerThanValue(cursor.id)),
        );
      }
      final batch = await query.get();
      if (batch.isEmpty) break;
      FeedItem? last;
      for (final row in batch) {
        final item = items.map(
          row.rawData.data,
          tablePrefix: items.aliasedName,
        );
        last = item;
        if (!matcher.matches(item, feedTypes[item.feedId] ?? FeedType.blog)) {
          continue;
        }
        count++;
        if (titles.length < sampleLimit) titles.add(item.title);
      }
      if (batch.length < _bodyBatchSize) break;
      cursor = last;
    }
    return FilterActionPreview(matchCount: count, sampleTitles: titles);
  }

  /// Runs all enabled filter actions for [accountId] on new articles only.
  Future<int> runPending({
    required int? accountId,
    bool Function()? isStillActive,
  }) async {
    var cancelled = false;
    bool active() {
      if (!cancelled && isStillActive != null) cancelled = !isStillActive();
      return !cancelled;
    }

    if (!active()) return 0;
    final rows = await (_db.select(_db.homeEntries)
          ..where((t) =>
              t.scope.equals(_scope(accountId)) &
              t.name.substr(1, _prefix.length).equals(_prefix))
          ..orderBy([(t) => OrderingTerm.asc(t.id)]))
        .get();
    var applied = 0;
    final seenFilterIds = <int>{};
    Map<int, FeedType>? feedTypes;
    for (final row in rows) {
      if (!active()) break;
      final filterId =
          int.tryParse(row.name.substring(_prefix.length).split(':').first);
      if (filterId == null || !seenFilterIds.add(filterId)) continue;
      final config = _decodeConfig(row, filterId);
      if (!config.enabled || config.targetKeys.isEmpty) continue;
      final filter = await _filter(filterId);
      if (filter == null || filter.accountId != accountId) continue;

      FilterMatcher? matcher;
      SavedSearch? savedSearch;
      try {
        if (filter.savedSearch == null) {
          matcher = FilterMatcher(filter);
          if (filter.feedTypesList.isNotEmpty) {
            feedTypes ??= await _loadFeedTypes(accountId);
          } else if (!matcher.needsContent && filter.mediaTypesList.isEmpty) {
            matcher = null; // Match-all actions need only the article IDs.
          }
        } else {
          savedSearch = SavedSearch.decode(filter.savedSearch!);
        }
      } catch (_) {
        _log.warning('Skipping filter $filterId with invalid saved search');
        continue;
      }

      final throughId = await _maxItemId(accountId);
      var expected = row;
      for (final target in config.targetKeys) {
        if (!active()) return applied;
        final watermark = config.watermarks[target];
        if (watermark == null || watermark >= throughId) continue;
        try {
          final result = await _applyTarget(
            filter: filter,
            expected: expected,
            target: target,
            throughId: throughId,
            active: active,
            matches: _matchingBatches(
              accountId,
              watermark,
              throughId,
              matcher,
              savedSearch,
              feedTypes,
            ),
          );
          if (result != null) {
            applied += result.$1;
            expected = result.$2;
          }
        } catch (e) {
          _log.warning('Action $target failed for filter $filterId: $e');
        }
      }
    }
    return applied;
  }

  Future<(int, HomeEntry)?> _applyTarget({
    required Filter filter,
    required HomeEntry expected,
    required String target,
    required int throughId,
    required bool Function() active,
    required Stream<List<int>> matches,
  }) async {
    final accountId = filter.accountId;
    final later = target == filterLaterTarget;
    Future<Tag?> resolve() => later
        ? _tagRepo.getLaterTag(accountId: accountId)
        : _tagRepo.getTagById(int.parse(target.substring(4)));
    Future<bool> unchanged() async =>
        await _configRow(accountId, filter.id) == expected &&
        await _filter(filter.id) == filter;
    void checkActive() {
      if (!active()) throw StateError('Account changed');
    }

    final tag = await resolve();
    if (tag != null &&
        (!_privateTag(tag, accountId, later: later) ||
            !await _unpublished(accountId, tag.id))) {
      return null;
    }
    if (!active()) return null;
    return _db.transaction(() async {
      if (!await unchanged() || !active()) return null;
      final current = later && tag == null
          ? await _ensureLater(accountId)
          : await resolve();
      if (current == null ||
          !_privateTag(current, accountId, later: later) ||
          (tag == null
              ? !await _unpublished(accountId, current.id)
              : current.id != tag.id)) {
        return null;
      }
      final tagId = current.id;
      final lastId = _db.taggedItems.id.max();
      final before = (await (_db.selectOnly(_db.taggedItems)
                    ..addColumns([lastId]))
                  .getSingle())
              .read(lastId) ??
          0;
      var count = 0;
      var inserted = 0;
      await for (final ids in matches) {
        checkActive();
        if (ids.isEmpty) continue;
        inserted += await _tagRepo.tagItems(tagId, ids, accountId: accountId);
        count += ids.length;
        if (!await unchanged()) break;
        checkActive();
      }
      // Secure storage can change independently of this SQLite transaction.
      final unpublished = await _unpublished(accountId, tagId);
      final latest = await resolve();
      if (latest == null ||
          latest.id != tagId ||
          !_privateTag(latest, accountId, later: later) ||
          !await unchanged()) {
        // A reentrant editor shares the transaction. Keep its edit but undo
        // the new associations, including those on earlier pages.
        if (inserted > 0) {
          await (_db.delete(_db.taggedItems)
                ..where((t) =>
                    t.tagId.equals(tagId) & t.id.isBiggerThanValue(before)))
              .go();
          await (_db.update(_db.tags)..where((t) => t.id.equals(tagId))).write(
              TagsCompanion.custom(
                  itemCount: _db.tags.itemCount - Constant(inserted)));
        }
        return null;
      }
      if (!unpublished) {
        throw StateError('Tag $tagId no longer private');
      }
      final prior = _decodeConfig(expected, filter.id);
      final next = _configName(
          filter.id,
          FilterActionConfig(
            enabled: true,
            tagIds: prior.tagIds,
            addToLater: prior.addToLater,
            watermarks: {...prior.watermarks, target: throughId},
          ));
      checkActive();
      final changed = await (_db.update(_db.homeEntries)
            ..where((t) =>
                t.id.equals(expected.id) &
                t.scope.equals(expected.scope) &
                t.name.equals(expected.name)))
          .write(HomeEntriesCompanion(name: Value(next)));
      if (changed != 1) throw StateError('Config changed');
      checkActive();
      return (count, expected.copyWith(name: next));
    });
  }

  Stream<List<int>> _matchingBatches(
    int? accountId,
    int cursor,
    int throughId,
    FilterMatcher? matcher,
    SavedSearch? savedSearch,
    Map<int, FeedType>? feedTypes,
  ) async* {
    final items = _db.feedItems;
    final search = ArticleSearch(_db);
    final needsContent = matcher?.needsContent ?? false;
    final size = needsContent ? _bodyBatchSize : _idBatchSize;
    final columns = matcher == null
        ? [items.id]
        : [
            ...items.$columns.where((column) => !column.$nullable),
            if (needsContent) ...[items.summary, items.content],
          ];
    while (cursor < throughId) {
      final rows = await (_db.selectOnly(items)
            ..addColumns(columns)
            ..where(_accountScope(items, accountId) &
                items.id.isBiggerThanValue(cursor) &
                items.id.isSmallerOrEqualValue(throughId))
            ..orderBy([OrderingTerm.asc(items.id)])
            ..limit(size))
          .get();
      if (rows.isEmpty) break;
      final last = rows.last.read(items.id)!;
      if (savedSearch != null) {
        yield await search.matchingIds(
            savedSearch.query, accountId, savedSearch.options,
            insertedAfter: cursor, throughId: last, limit: size);
      } else if (matcher == null) {
        yield [for (final row in rows) row.read(items.id)!];
      } else {
        final ids = <int>[];
        for (final row in rows) {
          final item =
              items.map(row.rawData.data, tablePrefix: items.aliasedName);
          if (matcher.matches(item, feedTypes?[item.feedId] ?? FeedType.blog)) {
            ids.add(item.id);
          }
        }
        yield ids;
      }
      cursor = last;
    }
  }
}

/// Sync/refresh completion hook for filter actions.
///
/// Runs only when the resolved account is still active, and lets the service
/// re-check activity before each write so an account switch cannot cross data.
Future<int> runFilterActionsAfterSync({
  required Future<int?> Function() resolveAccount,
  required int? Function() currentAccount,
  required FilterActionService service,
  bool Function()? isMounted,
}) async {
  try {
    final account = await resolveAccount();
    if (isMounted != null && !isMounted()) return 0;
    if (currentAccount() != account) return 0;
    return await service.runPending(
      accountId: account,
      isStillActive: () {
        if (isMounted != null && !isMounted()) return false;
        return currentAccount() == account;
      },
    );
  } catch (_) {
    return 0;
  }
}
