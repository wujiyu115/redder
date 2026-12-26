import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/services.dart' show MissingPluginException;

import '../../core/database/app_database.dart';
import '../../core/utils/app_logger.dart';
import '../datasources/local/article_local_ds.dart';
import '../datasources/local/article_search.dart';
import '../models/feed.dart';
import '../models/filter_matcher.dart';
import '../models/search_options.dart';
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

  final AppDatabase? _dbOverride;
  final TagRepository? _tagRepositoryOverride;
  final TagAutoPublishChecker? _autoPublishChecker;

  late final AppDatabase _db = _dbOverride ?? AppDatabase.instance;
  late final TagRepository _tagRepo =
      _tagRepositoryOverride ?? TagRepository(db: _db);

  JsonFeedAutoPublishService? _autoPublishService;

  static int _scope(int? accountId) => accountId ?? 0;
  static String _rowPrefix(int filterId) => '$_prefix$filterId:';

  Expression<bool> _accountScope($FeedItemsTable t, int? accountId) =>
      accountId == null ? t.accountId.isNull() : t.accountId.equals(accountId);

  Future<bool> _defaultAutoPublishCheck(int? accountId, int tagId) async {
    try {
      final service = _autoPublishService ??= JsonFeedAutoPublishService(
        tagRepository: _tagRepo,
        articleRepository:
            ArticleRepository(localDs: ArticleLocalDataSource(db: _db)),
      );
      final configs = await service.listForTag(
        accountId: accountId,
        tagId: tagId,
      );
      return configs.isNotEmpty;
    } on MissingPluginException {
      // Test/unsupported platform without secure storage: no auto-publish
      // config can be read or written here.
      return false;
    } catch (_) {
      // Fail closed: never auto-apply a tag we cannot prove is private.
      return true;
    }
  }

  /// Whether [tag] may be used as an auto-action target for [accountId].
  ///
  /// Only the account's own custom, non-shared, non-auto-published tags are
  /// allowed. Built-ins (including Later) are handled explicitly elsewhere.
  Future<bool> isTagSelectable(Tag tag, int? accountId) async {
    if (tag.isBuiltIn || tag.accountId != accountId) return false;
    if (tag.isShared || tag.sharedFeedUrl != null) return false;
    final checker = _autoPublishChecker ?? _defaultAutoPublishCheck;
    return !(await checker(accountId, tag.id));
  }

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
    final selectable = <Tag>[];
    for (final tag in tags) {
      if (await isTagSelectable(tag, accountId)) selectable.add(tag);
    }
    return selectable;
  }

  Future<HomeEntry?> _configRow(int? accountId, int filterId) {
    return (_db.select(_db.homeEntries)
          ..where((t) =>
              t.scope.equals(_scope(accountId)) &
              t.name.like('${_rowPrefix(filterId)}%'))
          ..limit(1))
        .getSingleOrNull();
  }

  /// Loads the saved action config; missing/corrupt rows stay disabled.
  Future<FilterActionConfig> loadConfig({
    required int? accountId,
    required int filterId,
  }) async {
    final row = await _configRow(accountId, filterId);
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

  Future<void> _writeConfig(
    int? accountId,
    int filterId,
    FilterActionConfig config,
  ) async {
    final scope = _scope(accountId);
    final prefix = _rowPrefix(filterId);
    final name =
        '$prefix${base64.encode(utf8.encode(jsonEncode(config.toJson())))}';
    await _db.transaction(() async {
      await (_db.delete(_db.homeEntries)
            ..where((t) => t.scope.equals(scope) & t.name.like('$prefix%')))
          .go();
      await _db.into(_db.homeEntries).insert(
            HomeEntriesCompanion.insert(scope: scope, name: name),
          );
    });
  }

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
    final filter = await (_db.select(_db.filters)
          ..where((t) => t.id.equals(filterId)))
        .getSingleOrNull();
    if (filter == null) {
      throw StateError('Filter $filterId not found');
    }
    if (filter.accountId != accountId) {
      throw StateError('Filter $filterId belongs to another account');
    }

    final uniqueTagIds = tagIds.toSet().toList()..sort();
    for (final tagId in uniqueTagIds) {
      final tag = await _tagRepo.getTagById(tagId);
      if (tag == null) {
        throw StateError('Tag $tagId not found');
      }
      if (!await isTagSelectable(tag, accountId)) {
        throw StateError(
          'Tag "${tag.name}" cannot be used for auto actions',
        );
      }
    }

    final existing = await loadConfig(accountId: accountId, filterId: filterId);
    final next = FilterActionConfig(
      enabled: enabled,
      tagIds: uniqueTagIds,
      addToLater: addToLater,
      watermarks: const {},
    );
    final baseline = await _maxItemId(accountId);
    // First enable (or re-enable) starts from now: no retroactive tagging.
    final resetAll = !existing.enabled;
    final watermarks = <String, int>{};
    for (final key in next.targetKeys) {
      watermarks[key] =
          resetAll ? baseline : (existing.watermarks[key] ?? baseline);
    }
    await _writeConfig(
      accountId,
      filterId,
      FilterActionConfig(
        enabled: enabled,
        tagIds: uniqueTagIds,
        addToLater: addToLater,
        watermarks: watermarks,
      ),
    );
  }

  /// Deletes action config + cursors for one account/filter pair.
  Future<void> deleteConfig({
    required int? accountId,
    required int filterId,
  }) async {
    final prefix = _rowPrefix(filterId);
    await (_db.delete(_db.homeEntries)
          ..where((t) =>
              t.scope.equals(_scope(accountId)) & t.name.like('$prefix%')))
        .go();
  }

  Future<Map<int, FeedType>> _loadFeedTypes(int? accountId) async {
    final query = _db.select(_db.feeds)
      ..where((t) => accountId == null
          ? t.accountId.isNull()
          : t.accountId.equals(accountId));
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
      // shortcut: saved-search filters preview up to 10k matches; upgrade with
      // a dedicated count query if that window matters.
      final rows = await ArticleSearch(_db)
          .find(search.query, 10000, accountId, search.options);
      return FilterActionPreview(
        matchCount: rows.length,
        sampleTitles: rows.take(sampleLimit).map((row) => row.title).toList(),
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
    // Keep the required FeedItem fields, but skip galleries and other unused
    // metadata. Only keyword filters need the summary and full article body.
    final query = _db.selectOnly(items)
      ..addColumns([
        ...items.$columns.where((column) => !column.$nullable),
        if (matcher.needsContent) ...[items.summary, items.content],
      ])
      ..where(scope)
      ..orderBy(order);
    final rows = await query
        .map((row) => items.map(
              row.rawData.data,
              tablePrefix: items.aliasedName,
            ))
        .get();
    final titles = <String>[];
    var count = 0;
    for (final item in rows) {
      if (!matcher.matches(item, feedTypes[item.feedId] ?? FeedType.blog)) {
        continue;
      }
      count++;
      if (titles.length < sampleLimit) titles.add(item.title);
    }
    return FilterActionPreview(matchCount: count, sampleTitles: titles);
  }

  /// Runs all enabled filter actions for [accountId] on new articles only.
  Future<int> runPending({
    required int? accountId,
    bool Function()? isStillActive,
  }) async {
    final scope = _scope(accountId);
    final rows = await (_db.select(_db.homeEntries)
          ..where((t) => t.scope.equals(scope) & t.name.like('$_prefix%'))
          ..orderBy([(t) => OrderingTerm.asc(t.id)]))
        .get();

    var applied = 0;
    final seenFilterIds = <int>{};
    Map<int, FeedType>? feedTypes;
    for (final row in rows) {
      if (isStillActive != null && !isStillActive()) break;
      final rest = row.name.substring(_prefix.length);
      final split = rest.indexOf(':');
      if (split <= 0) continue;
      final filterId = int.tryParse(rest.substring(0, split));
      if (filterId == null || !seenFilterIds.add(filterId)) continue;

      var config = await loadConfig(accountId: accountId, filterId: filterId);
      if (!config.enabled || config.targetKeys.isEmpty) continue;

      final filter = await (_db.select(_db.filters)
            ..where((t) => t.id.equals(filterId)))
          .getSingleOrNull();
      if (filter == null) continue;
      if (filter.accountId != accountId) continue;

      FilterMatcher? matcher;
      SavedSearch? savedSearch;
      try {
        if (filter.savedSearch == null) {
          matcher = FilterMatcher(filter);
          if (filter.feedTypesList.isNotEmpty) {
            feedTypes ??= await _loadFeedTypes(accountId);
          }
        } else {
          savedSearch = SavedSearch.decode(filter.savedSearch!);
        }
      } catch (_) {
        _log.warning('Skipping filter $filterId with invalid saved search');
        continue;
      }

      var changed = false;
      for (final targetKey in config.targetKeys) {
        if (isStillActive != null && !isStillActive()) break;
        final watermark = config.watermarks[targetKey] ?? 0;

        List<FeedItem> candidates;
        if (savedSearch != null) {
          // shortcut: saved-search filters process up to 10k new matches per
          // run; upgrade with an id-cursor search if that window matters.
          candidates = await ArticleSearch(_db).find(
            savedSearch.query,
            10000,
            accountId,
            savedSearch.options,
            insertedAfter: watermark,
            oldestFirst: true,
          );
        } else {
          final query = _db.select(_db.feedItems)
            ..where((t) =>
                _accountScope(t, accountId) & t.id.isBiggerThanValue(watermark))
            ..orderBy([(t) => OrderingTerm.asc(t.id)]);
          candidates = await query.get();
        }
        if (candidates.isEmpty) continue;

        final targetTagId = targetKey == filterLaterTarget
            ? null
            : int.tryParse(
                targetKey.startsWith('tag:') ? targetKey.substring(4) : '');
        if (targetKey != filterLaterTarget && targetTagId == null) continue;

        if (targetTagId != null) {
          final tag = await _tagRepo.getTagById(targetTagId);
          if (tag == null || !await isTagSelectable(tag, accountId)) {
            _log.warning(
              'Skipping unsafe action tag $targetTagId for filter $filterId',
            );
            continue;
          }
        }

        var scannedMax = watermark;
        try {
          final matchedIds = <int>[];
          for (final item in candidates) {
            if (item.id > scannedMax) scannedMax = item.id;
            final matched = savedSearch != null ||
                matcher!.matches(
                  item,
                  feedTypes?[item.feedId] ?? FeedType.blog,
                );
            if (matched) matchedIds.add(item.id);
          }
          if (matchedIds.isNotEmpty) {
            var resolvedTagId = targetTagId;
            if (resolvedTagId == null) {
              var later = await _tagRepo.getLaterTag(accountId: accountId);
              if (later == null) {
                await _tagRepo.initializeBuiltInTags(accountId: accountId);
                later = await _tagRepo.getLaterTag(accountId: accountId);
              }
              if (later == null || !later.isBuiltIn) {
                throw StateError('Later tag is missing');
              }
              resolvedTagId = later.id;
            }
            if (isStillActive != null && !isStillActive()) break;
            await _tagRepo.tagItems(
              resolvedTagId,
              matchedIds,
              accountId: accountId,
            );
            applied += matchedIds.length;
          }
        } catch (e) {
          // Leave this target's cursor untouched so a retry can finish it;
          // batch tagging is transactional and skips existing associations, so
          // already-applied tags are not duplicated.
          _log.warning('Action $targetKey failed for filter $filterId: $e');
          continue;
        }

        if (scannedMax > watermark) {
          final updated = Map<String, int>.from(config.watermarks);
          updated[targetKey] = scannedMax;
          config = FilterActionConfig(
            enabled: config.enabled,
            tagIds: config.tagIds,
            addToLater: config.addToLater,
            watermarks: updated,
          );
          changed = true;
        }
      }

      if (changed) {
        await _writeConfig(accountId, filterId, config);
      }
    }
    return applied;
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
