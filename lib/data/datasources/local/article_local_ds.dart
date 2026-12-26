import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../models/feed.dart';
import '../../models/feed_item.dart';
import '../../models/filter_matcher.dart';
import '../../models/search_options.dart';
import 'article_search.dart';
import '../../models/tag.dart';

/// Local data source for FeedItem (article) operations using Drift.
///
/// Provides CRUD operations, queries, full-text search,
/// and pagination for the FeedItems table.
/// All query methods support optional [accountId] parameter for multi-account data isolation.
class ArticleLocalDataSource {
  final AppDatabase? _dbOverride;

  ArticleLocalDataSource({AppDatabase? db}) : _dbOverride = db;

  AppDatabase get _db => _dbOverride ?? AppDatabase.instance;

  /// Inserts or updates a feed item, keyed by `(account, feed, url)`.
  ///
  /// Drift targets a single constraint, and local-mode rows carry a NULL account
  /// (NULLs never conflict in SQLite). Look the existing row up first instead.
  Future<int> upsert(FeedItemsCompanion item, {int? accountId}) async {
    var companion = item;
    if (accountId != null) {
      companion = companion.copyWith(accountId: Value(accountId));
    }

    return _db.transaction(() async {
      final existing = await getByUrl(
        companion.url.value,
        accountId: companion.accountId.value,
        feedId: companion.feedId.value,
      );
      if (existing == null) {
        return _db.into(_db.feedItems).insert(companion);
      }

      await (_db.update(_db.feedItems)..where((t) => t.id.equals(existing.id)))
          .write(companion);
      return existing.id;
    });
  }

  /// Inserts or updates multiple feed items. See [upsert] for the conflict
  /// rules; later duplicates in [items] win.
  Future<void> upsertAll(List<FeedItemsCompanion> items,
      {int? accountId}) async {
    if (items.isEmpty) return;

    final byAccount = <int?, Map<(int,String), FeedItemsCompanion>>{};
    for (final item in items) {
      final companion =
          accountId == null ? item : item.copyWith(accountId: Value(accountId));
      final byUrl = byAccount.putIfAbsent(companion.accountId.value, () => {});
      byUrl[(companion.feedId.value, companion.url.value)] = companion;
    }

    await _db.transaction(() async {
      for (final account in byAccount.entries) {
        final byUrl = account.value;
        final existingIds = await getIdsByUrl(byUrl.keys.map((k) => k.$2).toSet().toList(), account.key);
        await _db.batch((batch) {
          for (final entry in byUrl.entries) {
            final id = existingIds[entry.key];
            if (id == null) {
              batch.insert(_db.feedItems, entry.value);
            } else {
              batch.update(_db.feedItems, entry.value,
                  where: (t) => t.id.equals(id));
            }
          }
        });
      }
    });
  }

  /// Item ids for [urls] under exactly [accountId] (`null` = local-only rows).
  Future<Map<(int,String), int>> getIdsByUrl(
      List<String> urls, int? accountId) async {
    final result = <(int,String), int>{};
    // Stay well below the SQLite variable limit for one statement.
    const chunkSize = 400;
    for (var start = 0; start < urls.length; start += chunkSize) {
      final end =
          (start + chunkSize < urls.length) ? start + chunkSize : urls.length;
      final query = _db.selectOnly(_db.feedItems)
        ..addColumns([_db.feedItems.id, _db.feedItems.feedId, _db.feedItems.url])
        ..where(_db.feedItems.url.isIn(urls.sublist(start, end)));
      query.where(accountId == null
          ? _db.feedItems.accountId.isNull()
          : _db.feedItems.accountId.equals(accountId));
      for (final row in await query.get()) {
        result[(row.read(_db.feedItems.feedId)!, row.read(_db.feedItems.url)!)] = row.read(_db.feedItems.id)!;
      }
    }
    return result;
  }

  Future<void> updateTranscripts(int feedId, int? account, Map<String,String> links) async {
    await _db.batch((batch) {
      for (final entry in links.entries) {
        batch.update(_db.feedItems, FeedItemsCompanion(transcriptUrl: Value(entry.value)),
            where:(t)=>t.feedId.equals(feedId) & t.url.equals(entry.key) &
                (account == null ? t.accountId.isNull() : t.accountId.equals(account)) &
                (t.transcriptUrl.isNull() | t.transcriptUrl.equals(entry.value).not()));
      }
    });
  }

  /// Gets a feed item by its ID.
  Future<FeedItem?> getById(int id, {int? accountId}) async {
    final query = _db.select(_db.feedItems)..where((t) => t.id.equals(id));
    if (accountId != null) {
      query.where((t) => t.accountId.equals(accountId));
    }
    return query.getSingleOrNull();
  }

  /// Gets the item for this URL in [accountId], or in local storage if null.
  Future<FeedItem?> getByUrl(String url, {int? accountId, int? feedId}) {
    final query = _db.select(_db.feedItems)
      ..orderBy([(t) => OrderingTerm.asc(t.id)])
      ..limit(1)
      ..where((t) => t.url.equals(url));
    if (feedId != null) query.where((t) => t.feedId.equals(feedId));
    query.where((t) => accountId == null
          ? t.accountId.isNull()
          : t.accountId.equals(accountId));
    return query.getSingleOrNull();
  }

  /// Gets all items for a specific feed, ordered by publish date descending.
  Future<List<FeedItem>> getByFeedId(
    int feedId, {
    int? limit,
    int? offset,
    bool unreadOnly = false,
    bool oldestFirst = false,
    int? accountId,
  }) {
    final query = _db.select(_db.feedItems)
      ..where((t) => t.feedId.equals(feedId))
      ..orderBy([
        (t) => oldestFirst
            ? OrderingTerm.asc(t.publishedAt)
            : OrderingTerm.desc(t.publishedAt)
      ]);
    if (accountId != null) {
      query.where((t) => t.accountId.equals(accountId));
    }
    if (unreadOnly) {
      query.where((t) => t.isRead.equals(false));
    }
    if (limit != null) query.limit(limit, offset: offset ?? 0);
    return query.get();
  }

  /// Gets all items ordered by publish date descending (unified timeline).
  Future<List<FeedItem>> getAll({
    int? limit,
    int? offset,
    bool unreadOnly = false,
    bool oldestFirst = false,
    int? accountId,
  }) {
    final query = _db.select(_db.feedItems)
      ..orderBy([
        (t) => oldestFirst
            ? OrderingTerm.asc(t.publishedAt)
            : OrderingTerm.desc(t.publishedAt)
      ]);
    if (accountId != null) {
      query.where((t) => t.accountId.equals(accountId));
    }
    if (unreadOnly) {
      query.where((t) => t.isRead.equals(false));
    }
    if (limit != null) query.limit(limit, offset: offset ?? 0);
    return query.get();
  }

  /// Whether [tagId] is the built-in "Favorites" tag.
  ///
  /// Favorites has no rows of its own in `taggedItems`: starring an article
  /// sets `FeedItems.isStarred`, and this tag id is only a timeline handle.
  /// Every reader that used to join `taggedItems` must branch on it.
  Future<bool> isFavoritesTagId(int tagId) async {
    final row = await (_db.select(_db.tags)
          ..where((t) =>
              t.id.equals(tagId) &
              t.isBuiltIn.equals(true) &
              t.name.equals(TagNames.favoritesName)))
        .getSingleOrNull();
    return row != null;
  }

  /// Gets items carrying [tagId], newest first, paginated in SQL.
  ///
  /// The tag timelines used to resolve every tagged item id first, fetch all of
  /// them in one go and slice in Dart — for a tag with a few hundred saved
  /// articles every `loadMore` re-read the whole set (full rows incl. article
  /// HTML). The join lets SQLite walk the index and return just the page.
  ///
  /// The Favorites tag is special-cased to `isStarred`; see
  /// [isFavoritesTagId].
  Future<List<FeedItem>> getByTagId(
    int tagId, {
    int? limit,
    int? offset,
    bool oldestFirst = false,
    int? accountId,
  }) async {
    // Favorites is not a tagging relation: the ♡ button writes
    // `FeedItems.isStarred` (so remote services stay in sync), and the
    // Favorites entry in the sidebar is a view over that flag. Reading
    // `taggedItems` for it returned an empty list forever — nothing ever wrote
    // those rows.
    if (await isFavoritesTagId(tagId)) {
      final starredQuery = _db.select(_db.feedItems)
        ..where((t) => t.isStarred.equals(true))
        ..orderBy([
          (t) => oldestFirst
              ? OrderingTerm.asc(t.publishedAt)
              : OrderingTerm.desc(t.publishedAt),
        ]);
      if (accountId != null) {
        starredQuery.where((t) => t.accountId.equals(accountId));
      }
      if (limit != null) starredQuery.limit(limit, offset: offset ?? 0);
      return starredQuery.get();
    }

    final query = _db.select(_db.feedItems).join([
      innerJoin(
        _db.taggedItems,
        _db.taggedItems.itemId.equalsExp(_db.feedItems.id),
      ),
    ])
      ..where(_db.taggedItems.tagId.equals(tagId));
    if (accountId != null) {
      // Same scoping as TagRepository.getItemIdsByTag: by the *article's*
      // account, so associations written without an account (every toggleTag
      // before it inherited one) still show up under their owner.
      query.where(_db.feedItems.accountId.equals(accountId));
    }
    query.orderBy([
      oldestFirst
          ? OrderingTerm.asc(_db.feedItems.publishedAt)
          : OrderingTerm.desc(_db.feedItems.publishedAt),
    ]);
    if (limit != null) query.limit(limit, offset: offset ?? 0);
    return query.map((row) => row.readTable(_db.feedItems)).get();
  }

  /// Gets items by content type.
  Future<List<FeedItem>> getByContentType(
    ContentType type, {
    int? limit,
    int? offset,
    bool unreadOnly = false,
    bool oldestFirst = false,
    int? accountId,
  }) {
    final query = _db.select(_db.feedItems)
      ..where((t) => t.contentType.equalsValue(type))
      ..orderBy([
        (t) => oldestFirst
            ? OrderingTerm.asc(t.publishedAt)
            : OrderingTerm.desc(t.publishedAt)
      ]);
    if (accountId != null) {
      query.where((t) => t.accountId.equals(accountId));
    }
    if (unreadOnly) {
      query.where((t) => t.isRead.equals(false));
    }
    if (limit != null) query.limit(limit, offset: offset ?? 0);
    return query.get();
  }

  /// Gets items for multiple feed IDs (for folder timeline).
  Future<List<FeedItem>> getByFeedIds(
    List<int> feedIds, {
    int? limit,
    int? offset,
    bool unreadOnly = false,
    bool oldestFirst = false,
    int? accountId,
  }) {
    final query = _db.select(_db.feedItems)
      ..where((t) => t.feedId.isIn(feedIds))
      ..orderBy([
        (t) => oldestFirst
            ? OrderingTerm.asc(t.publishedAt)
            : OrderingTerm.desc(t.publishedAt)
      ]);
    if (accountId != null) {
      query.where((t) => t.accountId.equals(accountId));
    }
    if (unreadOnly) {
      query.where((t) => t.isRead.equals(false));
    }
    if (limit != null) query.limit(limit, offset: offset ?? 0);
    return query.get();
  }

  /// Search includes items hidden by timeline expiry. Pass [after] to page.
  Future<List<FeedItem>> search(String query,
          {int limit = 50,
          int? accountId,
          SearchOptions options = const SearchOptions(),
          FeedItem? after}) =>
      ArticleSearch(_db).find(query, limit, accountId, options, after: after);

  /// Count of articles still waiting for their search index row.
  Future<int> pendingSearchCount({int? accountId}) =>
      ArticleSearch(_db).pendingCount(accountId: accountId);

  Iterable<GeneratedColumn> get _listColumns {
    final items = _db.feedItems;
    return items.$columns.where(
        (column) => column != items.content && column != items.imageUrls);
  }

  FeedItem _listItem(TypedResult row) => _db.feedItems.map(
        row.rawData.data,
        tablePrefix: _db.feedItems.aliasedName,
      );

  /// Gets the total count of items, optionally filtered by [accountId].
  Future<int> count({int? accountId}) async {
    final countExp = _db.feedItems.id.count();
    final query = _db.selectOnly(_db.feedItems)..addColumns([countExp]);
    if (accountId != null) {
      query.where(_db.feedItems.accountId.equals(accountId));
    }
    final result = await query.getSingle();
    return result.read(countExp)!;
  }

  /// Gets the count of unread items for a specific feed.
  Future<int> unreadCountForFeed(int feedId, {int? accountId}) async {
    final countExp = _db.feedItems.id.count();
    final query = _db.selectOnly(_db.feedItems)
      ..addColumns([countExp])
      ..where(_db.feedItems.feedId.equals(feedId))
      ..where(_db.feedItems.isRead.equals(false));
    if (accountId != null) {
      query.where(_db.feedItems.accountId.equals(accountId));
    }
    final result = await query.getSingle();
    return result.read(countExp)!;
  }

  // Recent items use an inclusive rolling window. A null account here means
  // local subscriptions only, even if inactive accounts still have articles.
  Expression<bool> _recentScope(DateTime asOf, int? accountId) {
    final items = _db.feedItems;
    final scope = accountId == null
        ? items.accountId.isNull()
        : items.accountId.equals(accountId);
    return scope &
        items.publishedAt.isBetweenValues(
          asOf.subtract(const Duration(hours: 24)), asOf,
        );
  }

  Future<int> recentUnreadCount(DateTime asOf,
      {int? accountId, DateTime? since, List<int>? excludeFeedIds}) async {
    final items = _db.feedItems;
    final count = items.id.count();
    final query = _db.selectOnly(items)
      ..addColumns([count])
      ..where(items.isRead.equals(false) & _recentScope(asOf, accountId));
    if (since != null) query.where(items.publishedAt.isBiggerOrEqualValue(since));
    if (excludeFeedIds != null && excludeFeedIds.isNotEmpty) {
      query.where(items.feedId.isNotInExp([
        for (final id in excludeFeedIds.toSet()) Constant<int>(id),
      ]));
    }
    return (await query.getSingle()).read(count)!;
  }

  /// Compute both sets of home badges in a single pass over unread rows.
  Future<
      ({
        Map<int, int> feeds,
        Map<ContentType, int> types,
        Map<int, Map<ContentType, int>> feedTypes,
      })> unreadSummary({
    int? accountId,
    DateTime? since,
  }) async {
    final items = _db.feedItems;
    final count = items.id.count();
    final query = _db.selectOnly(items)
      ..addColumns([items.feedId, items.contentType, count])
      ..where(items.isRead.equals(false))
      ..groupBy([items.accountId, items.feedId, items.contentType]);
    if (accountId != null) query.where(items.accountId.equals(accountId));
    if (since != null) {
      query.where(items.publishedAt.isBiggerOrEqualValue(since));
    }
    final feeds = <int, int>{};
    final types = <ContentType, int>{};
    final feedTypes = <int, Map<ContentType, int>>{};
    for (final row in await query.get()) {
      final feed = row.read(items.feedId)!;
      final type = row.readWithConverter(items.contentType)!;
      final n = row.read(count)!;
      feeds[feed] = (feeds[feed] ?? 0) + n;
      types[type] = (types[type] ?? 0) + n;
      (feedTypes[feed] ??= {})[type] = (feedTypes[feed]![type] ?? 0) + n;
    }
    return (feeds: feeds, types: types, feedTypes: feedTypes);
  }

  /// Gets unread counts for multiple feeds in a single query.
  ///
  /// Returns a map of `feedId -> unread count` for feeds that have at least
  /// one unread item. Feeds with zero unread items are omitted from the map.
  /// Callers should treat a missing feedId as 0.
  Future<Map<int, int>> unreadCountsForFeeds(Set<int> feedIds,
      {int? accountId}) async {
    if (feedIds.isEmpty) return <int, int>{};
    final feedIdCol = _db.feedItems.feedId;
    final countExp = _db.feedItems.id.count();
    final query = _db.selectOnly(_db.feedItems)
      ..addColumns([feedIdCol, countExp])
      ..where(_db.feedItems.feedId.isIn(feedIds))
      ..where(_db.feedItems.isRead.equals(false))
      ..groupBy([feedIdCol]);
    if (accountId != null) {
      query.where(_db.feedItems.accountId.equals(accountId));
    }
    final results = await query.get();
    return {
      for (final row in results) row.read(feedIdCol)!: row.read(countExp)!,
    };
  }

  /// Gets unread counts grouped by content type in a single query.
  ///
  /// Returns a map of `contentType -> unread count` for types that still have
  /// unread items. Missing types should be treated as 0. Feeds the 文章 /
  /// 播客 / 视频 rows of the source list.
  Future<Map<ContentType, int>> unreadCountsByContentType(
      {int? accountId}) async {
    final typeCol = _db.feedItems.contentType;
    final countExp = _db.feedItems.id.count();
    final query = _db.selectOnly(_db.feedItems)
      ..addColumns([typeCol, countExp])
      ..where(_db.feedItems.isRead.equals(false))
      ..groupBy([typeCol]);
    if (accountId != null) {
      query.where(_db.feedItems.accountId.equals(accountId));
    }
    final results = await query.get();
    return {
      for (final row in results)
        row.readWithConverter(typeCol)!: row.read(countExp)!,
    };
  }

  /// Gets multiple items by their IDs in a single query, ordered by publish
  /// date descending. Avoids the N+1 pattern of calling [getById] in a loop.
  Future<List<FeedItem>> getByIds(
    List<int> ids, {
    int offset = 0,
    int limit = 50,
    int? accountId,
  }) {
    final query = _db.select(_db.feedItems)
      ..where((t) => t.id.isIn(ids))
      ..orderBy([(t) => OrderingTerm.desc(t.publishedAt)])
      ..limit(limit, offset: offset);
    if (accountId != null) {
      query.where((t) => t.accountId.equals(accountId));
    }
    return query.get();
  }

  /// Reads timeline metadata without transferring article bodies or galleries.
  Future<List<FeedItem>> getTimelinePage({
    required int offset,
    required int limit,
    required bool oldestFirst,
    required bool unreadOnly,
    int? accountId,
    List<int>? feedIds,
    List<int>? excludeFeedIds,
    ContentType? contentType,
    int? tagId,
    FeedItem? after,
    DateTime? since,
    DateTime? recentAsOf,
    ReadingLength? readingLength,
    SmartList? smartList,
    List<int>? itemIds,
    int? insertedAfter,
    bool includeContent = false,
  }) async {
    final items = _db.feedItems;
    final ascendingId = oldestFirst || tagId != null;
    const multiImage = CustomExpression<int>(
      "COALESCE(CASE WHEN json_valid(image_urls) THEN "
      "(SELECT COUNT(DISTINCT value) FROM json_each(image_urls) "
      "WHERE type = 'text' AND trim(value) <> '') > 1 END, 0)",
    );
    final query = _db.selectOnly(items)
      ..addColumns([..._listColumns, multiImage])
      ..orderBy([
        oldestFirst
            ? OrderingTerm.asc(items.publishedAt)
            : OrderingTerm.desc(items.publishedAt),
        ascendingId ? OrderingTerm.asc(items.id) : OrderingTerm.desc(items.id),
      ])
      ..limit(limit, offset: after == null ? offset : 0);
    if (itemIds != null) query.where(items.id.isIn(itemIds));
    if (includeContent) query.addColumns([items.content]);
    if (since != null && smartList != SmartList.offline) {
      query.where(items.publishedAt.isBiggerOrEqualValue(since));
    }
    // Read rows can leave the result set between pages. Seek from the last
    // visible row, breaking timestamp ties in the same order as ORDER BY.
    if (after != null) {
      final date = items.publishedAt;
      final range = oldestFirst
          ? date.isBiggerOrEqualValue(after.publishedAt)
          : date.isSmallerOrEqualValue(after.publishedAt);
      final nextId = ascendingId
          ? items.id.isBiggerThanValue(after.id)
          : items.id.isSmallerThanValue(after.id);
      query.where(range & (date.isNotValue(after.publishedAt) | nextId));
    }
    if (smartList != null) {
      switch (smartList) {
        case SmartList.short:
          readingLength = ReadingLength.short;
        case SmartList.deep:
          readingLength = ReadingLength.long;
        case SmartList.resume:
          query.where(const CustomExpression<bool>('''(id IN (SELECT article_id FROM reading_positions WHERE fraction>0 AND fraction<1)
            OR id IN (SELECT article_id FROM listening_positions WHERE completed=0 AND position_ms>0))'''));
        case SmartList.commute:
          query.where(items.audioUrl.isNotNull() & items.audioUrl.equals('').not() & items.audioDuration.isBetweenValues(900, 2400));
        case SmartList.weekend:
          readingLength = ReadingLength.long;
          query.where(const CustomExpression<bool>("id IN (SELECT item_id FROM tagged_items JOIN tags ON tags.id=tag_id WHERE is_built_in=1 AND name='Later')"));
        case SmartList.offline:
          query.where(const CustomExpression<bool>('''(id IN (SELECT article_id FROM article_cache)
            OR EXISTS (SELECT 1 FROM episode_downloads d WHERE d.article_id=feed_items.id AND d.bytes>0 AND d.url=feed_items.audio_url))'''));
        case SmartList.favorites:
          query.where(items.isStarred.equals(true) & const CustomExpression<bool>("id IN (SELECT article_id FROM favorite_dates WHERE saved_at >= strftime('%s','now','-7 days'))"));
      }
    }
    if (unreadOnly && smartList == null) query.where(items.isRead.equals(false));
    if (insertedAfter != null) query.where(items.id.isBiggerThanValue(insertedAfter));
    if (readingLength != null) {
      final minutes = items.readingTimeMinutes;
      query.where(items.contentType.equalsValue(ContentType.article) &
          items.audioUrl.isNull() & items.videoUrl.isNull());
      query.where(readingLength == ReadingLength.short
          ? minutes.isBetweenValues(1, 5)
          : minutes.isBiggerOrEqualValue(15));
    }
    if (recentAsOf != null) {
      query.where(_recentScope(recentAsOf, accountId));
    } else if (accountId != null) {
      query.where(items.accountId.equals(accountId));
    } else if (tagId == null) {
      query.where(items.accountId.isNull());
    }
    if (feedIds != null) query.where(items.feedId.isIn(feedIds));
    if (excludeFeedIds != null && excludeFeedIds.isNotEmpty) {
      query.where(items.feedId.isNotIn(excludeFeedIds));
    }
    if (contentType != null) {
      query.where(items.contentType.equalsValue(contentType));
    }
    if (tagId != null) {
      if (await isFavoritesTagId(tagId)) {
        query.where(items.isStarred.equals(true));
      } else {
        final taggedItems = _db.taggedItems;
        final taggedIds = _db.selectOnly(taggedItems)
          ..addColumns([taggedItems.itemId])
          ..where(taggedItems.tagId.equals(tagId));
        query.where(items.id.isInQuery(taggedIds));
      }
    }
    return query.map((row) {
      final item = _listItem(row);
      return (row.read(multiImage) ?? 0) == 0
          ? item
          : item.copyWith(imageUrls: const Value(multiImageMarker));
    }).get();
  }

  /// Marks an item as read.
  Future<void> markAsRead(int id) async {
    await (_db.update(_db.feedItems)..where((t) => t.id.equals(id))).write(
      const FeedItemsCompanion(isRead: Value(true)),
    );
  }

  /// Marks an item as unread.
  Future<void> markAsUnread(int id) async {
    await (_db.update(_db.feedItems)..where((t) => t.id.equals(id))).write(
      const FeedItemsCompanion(isRead: Value(false)),
    );
  }

  /// Marks multiple items as read by their IDs.
  Future<void> markMultipleAsRead(List<int> ids) async {
    await (_db.update(_db.feedItems)..where((t) => t.id.isIn(ids))).write(
      const FeedItemsCompanion(isRead: Value(true)),
    );
  }

  /// Marks multiple items as unread by their IDs.
  Future<void> markMultipleAsUnread(List<int> ids) async {
    await (_db.update(_db.feedItems)..where((t) => t.id.isIn(ids))).write(
      const FeedItemsCompanion(isRead: Value(false)),
    );
  }

  /// Marks an item as starred.
  Future<void> markAsStarred(int id) async {
    await (_db.update(_db.feedItems)..where((t) => t.id.equals(id))).write(
      const FeedItemsCompanion(isStarred: Value(true)),
    );
  }

  /// Marks an item as unstarred.
  Future<void> markAsUnstarred(int id) async {
    await (_db.update(_db.feedItems)..where((t) => t.id.equals(id))).write(
      const FeedItemsCompanion(isStarred: Value(false)),
    );
  }

  /// Marks all items for a feed as read.
  Future<void> markAllAsReadForFeed(int feedId, {int? accountId}) async {
    final updateQuery = _db.update(_db.feedItems)
      ..where((t) => t.feedId.equals(feedId) & t.isRead.equals(false));
    if (accountId != null) {
      updateQuery.where((t) => t.accountId.equals(accountId));
    }
    await updateQuery.write(const FeedItemsCompanion(isRead: Value(true)));
  }

  /// Marks all items as read, optionally filtered by [accountId].
  ///
  /// Scope filters (all optional and composable):
  /// - [itemIds]: restrict to the given item IDs.
  /// - [contentType]: restrict to a content type (timeline name or enum name,
  ///   e.g. 'articles'/'article', 'podcasts'/'audio', 'videos'/'video',
  ///   'images'/'image').
  ///
  /// With no scope filters, marks every unread item in [accountId] (or every
  /// unread item across accounts when [accountId] is null), preserving the
  /// original behavior.
  Future<void> markAllAsRead({
    int? accountId,
    List<int>? itemIds,
    String? contentType,
  }) async {
    if (itemIds != null && itemIds.isEmpty) return;
    final type = _resolveContentType(contentType);
    if (contentType != null && type == null) {
      throw ArgumentError.value(contentType, 'contentType');
    }
    final updateQuery = _db.update(_db.feedItems)
      ..where((t) => t.isRead.equals(false));
    if (accountId != null) {
      updateQuery.where((t) => t.accountId.equals(accountId));
    }
    if (itemIds != null) {
      updateQuery.where((t) => t.id.isIn(itemIds));
    }
    if (type != null) {
      updateQuery.where((t) => t.contentType.equalsValue(type));
    }
    await updateQuery.write(const FeedItemsCompanion(isRead: Value(true)));
  }

  /// Resolves a content-type string (timeline name or enum name) to a
  /// [ContentType]. Returns null if [name] is null or unrecognized.
  ContentType? _resolveContentType(String? name) {
    if (name == null) return null;
    switch (name) {
      case 'articles':
      case 'article':
        return ContentType.article;
      case 'podcasts':
      case 'audio':
        return ContentType.audio;
      case 'videos':
      case 'video':
        return ContentType.video;
      case 'images':
      case 'image':
        return ContentType.image;
      default:
        return null;
    }
  }

  /// Uses the timeline's pagination order and visibility rules for next.
  Future<int?> getNextArticleId(
    int currentId, {
    required String timelineId,
    required int? accountId,
    bool oldestFirst = false,
    bool unreadOnly = false,
    DateTime? since,
    DateTime? recentAsOf,
    ReadingLength? readingLength,
  }) async {
    FeedItem? cursor = await getById(currentId, accountId: accountId);
    if (cursor == null) return null;
    List<int>? feedIds;
    int? tagId;
    FilterMatcher? matcher;
    final feedTypes = <int, FeedType>{};
    if (timelineId.startsWith('feed_')) {
      final id = int.tryParse(timelineId.substring(5));
      if (id == null) return null;
      feedIds = [id];
    } else if (timelineId.startsWith('folder_')) {
      final id = int.tryParse(timelineId.substring(7));
      if (id == null) return null;
      feedIds = await (_db.select(_db.feeds)
            ..where((f) => f.folderId.equals(id)))
          .map((f) => f.id)
          .get();
      if (feedIds.isEmpty) return null;
    } else if (timelineId.startsWith('tag_')) {
      tagId = int.tryParse(timelineId.substring(4));
      if (tagId == null) return null;
    } else if (timelineId.startsWith('filter_')) {
      final filterId = int.tryParse(timelineId.substring(7));
      if (filterId == null) return null;
      final filter = await (_db.select(_db.filters)
            ..where((t) => t.id.equals(filterId)))
          .getSingleOrNull();
      if (filter == null || filter.accountId != accountId) return null;
      if (filter.savedSearch != null) {
        final search = SavedSearch.decode(filter.savedSearch!);
        final rows = await ArticleSearch(_db).find(search.query, 1, accountId, search.options,
          after: cursor, oldestFirst: oldestFirst, readingLength: readingLength);
        return rows.firstOrNull?.id;
      }
      matcher = FilterMatcher(filter);
      for (final feed in await _db.select(_db.feeds).get()) {
        feedTypes[feed.id] = feed.type;
      }
    }

    final limit = matcher == null ? 1 : 100;
    while (true) {
      final rows = await getTimelinePage(
        after: cursor,
        offset: 0,
        limit: limit,
        since: since,
        readingLength: readingLength,
        recentAsOf: timelineId == 'recent' ? recentAsOf ?? DateTime.now() : null,
        oldestFirst: oldestFirst,
        accountId: accountId,
        tagId: tagId,
        feedIds: feedIds,
        smartList: SmartList.from(timelineId),
        contentType: _resolveContentType(timelineId),
        unreadOnly: timelineId == 'unread' ||
            (unreadOnly && matcher == null && tagId == null),
        includeContent: matcher?.needsContent ?? false,
      );
      for (final row in rows) {
        if (matcher == null ||
            matcher.matches(row, feedTypes[row.feedId] ?? FeedType.blog)) {
          return row.id;
        }
      }
      if (rows.length < limit) return null;
      cursor = rows.last;
    }
  }

  /// Toggles the starred state of an item.
  Future<void> toggleStarred(int id) async {
    final item = await getById(id);
    if (item != null) {
      await (_db.update(_db.feedItems)..where((t) => t.id.equals(id))).write(
        FeedItemsCompanion(isStarred: Value(!item.isStarred)),
      );
    }
  }

  /// Gets all starred items, optionally filtered by [accountId].
  Future<List<FeedItem>> getStarred({int? limit, int? offset, int? accountId}) {
    final query = _db.select(_db.feedItems)
      ..where((t) => t.isStarred.equals(true))
      ..orderBy([(t) => OrderingTerm.desc(t.publishedAt)]);
    if (accountId != null) {
      query.where((t) => t.accountId.equals(accountId));
    }
    if (limit != null) query.limit(limit, offset: offset ?? 0);
    return query.get();
  }

  /// Gets all unread item IDs, optionally filtered by [accountId].
  Future<List<int>> getUnreadIds({int? accountId}) async {
    final query = _db.selectOnly(_db.feedItems)
      ..addColumns([_db.feedItems.id])
      ..where(_db.feedItems.isRead.equals(false));
    if (accountId != null) {
      query.where(_db.feedItems.accountId.equals(accountId));
    }
    final results = await query.get();
    return results.map((r) => r.read(_db.feedItems.id)!).toList();
  }

  /// Snapshot IDs without loading bodies, sorting, or paginating a whole feed.
  Future<List<int>> timelineUnreadIds({
    required int? accountId,
    int? feedId,
    int? folderId,
    ContentType? contentType,
    DateTime? since,
  }) async {
    final items = _db.feedItems;
    final query = _db.selectOnly(items)
      ..addColumns([items.id])
      ..where(items.accountId.equalsNullable(accountId) & items.isRead.equals(false));
    if (feedId != null) query.where(items.feedId.equals(feedId));
    if (folderId != null) {
      final feeds = _db.feeds;
      final sources = _db.selectOnly(feeds)
        ..addColumns([feeds.id])
        ..where(feeds.folderId.equals(folderId) & feeds.accountId.equalsNullable(accountId));
      query.where(items.feedId.isInQuery(sources));
    }
    if (contentType != null) query.where(items.contentType.equalsValue(contentType));
    if (since != null) query.where(items.publishedAt.isBiggerOrEqualValue(since));
    return query.map((row) => row.read(items.id)!).get();
  }

  /// Gets all starred item IDs, optionally filtered by [accountId].
  Future<List<int>> getStarredIds({int? accountId}) async {
    final query = _db.selectOnly(_db.feedItems)
      ..addColumns([_db.feedItems.id])
      ..where(_db.feedItems.isStarred.equals(true));
    if (accountId != null) {
      query.where(_db.feedItems.accountId.equals(accountId));
    }
    final results = await query.get();
    return results.map((r) => r.read(_db.feedItems.id)!).toList();
  }

  /// Deletes a feed item by its ID.
  Future<bool> delete(int id) async {
    final rows =
        await (_db.delete(_db.feedItems)..where((t) => t.id.equals(id))).go();
    return rows > 0;
  }

  /// Deletes all items for a specific feed.
  Future<void> deleteByFeedId(int feedId) async {
    await (_db.delete(_db.feedItems)..where((t) => t.feedId.equals(feedId)))
        .go();
  }

  /// Deletes all items for a specific account.
  Future<int> deleteByAccountId(int accountId) async {
    return (_db.delete(_db.feedItems)
          ..where((t) => t.accountId.equals(accountId)))
        .go();
  }

  /// Deletes items older than the specified date.
  Future<int> deleteOlderThan(DateTime date) async {
    return (_db.delete(_db.feedItems)
          ..where((t) => t.publishedAt.isSmallerThanValue(date)))
        .go();
  }

  /// Watches all items for changes, optionally filtered by [accountId].
  Stream<List<FeedItem>> watchAll({int? accountId}) {
    final query = _db.select(_db.feedItems)
      ..orderBy([(t) => OrderingTerm.desc(t.publishedAt)]);
    if (accountId != null) {
      query.where((t) => t.accountId.equals(accountId));
    }
    return query.watch();
  }

  /// Watches items for a specific feed.
  Stream<List<FeedItem>> watchByFeedId(int feedId) {
    final query = _db.select(_db.feedItems)
      ..where((t) => t.feedId.equals(feedId))
      ..orderBy([(t) => OrderingTerm.desc(t.publishedAt)]);
    return query.watch();
  }

  /// Checks if an item URL already exists, optionally scoped to [accountId].
  Future<bool> exists(String url, {int? accountId}) async {
    final item = await getByUrl(url, accountId: accountId);
    return item != null;
  }

  /// Returns the subset of [urls] that already exist in the database.
  ///
  /// Uses a single `WHERE url IN (...)` query instead of one query per URL,
  /// avoiding the N+1 pattern during feed refresh deduplication.
  Future<Set<(int, String)>> prunedUrls(List<String> urls, int? accountId, {int? feedId}) async {
    final result = <(int, String)>{};
    for (var i = 0; i < urls.length; i += 400) {
      final chunk = urls.skip(i).take(400);
      final rows = await _db.customSelect('''SELECT p.feed_id,p.url FROM pruned_articles p
        JOIN feeds f ON f.id=p.feed_id WHERE f.account_id IS ?
        ${feedId == null ? '' : 'AND p.feed_id=?'} AND p.url IN (${chunk.map((_) => '?').join(',')})''',
        variables: [Variable<int>(accountId), if (feedId != null) Variable(feedId), ...chunk.map(Variable.withString)]).get();
      for (final r in rows) {
        result.add((r.read<int>('feed_id'), r.read<String>('url')));
      }
    }
    return result;
  }

  Future<Set<String>> existingUrls(List<String> urls, {int? accountId, int? feedId}) async {
    if (urls.isEmpty) return <String>{};
    final query = _db.selectOnly(_db.feedItems)
      ..addColumns([_db.feedItems.url])
      ..where(_db.feedItems.url.isIn(urls));
    if (feedId != null) query.where(_db.feedItems.feedId.equals(feedId));
    query.where(accountId == null
        ? _db.feedItems.accountId.isNull()
        : _db.feedItems.accountId.equals(accountId));
    final results = await query.get();
    final found = results.map((r) => r.read(_db.feedItems.url)!).toSet();
    if (feedId != null) {
      final removed = await prunedUrls(urls.where((u) => !found.contains(u)).toList(), accountId, feedId: feedId);
      found.addAll(removed.map((r) => r.$2));
    }
    return found;
  }
}
