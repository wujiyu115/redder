import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/utils/app_logger.dart';
import '../../data/models/feed.dart';
import '../../data/models/feed_item.dart';
import '../../data/datasources/local/article_search.dart';
import '../../data/models/search_options.dart';
import '../../data/models/filter_matcher.dart';
import '../../data/repositories/article_repository.dart';
import '../../data/repositories/feed_repository.dart';
import '../../data/repositories/tag_repository.dart';
import '../../data/services/feed_refresh_service.dart';
import '../../data/services/sync/sync_bridge.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/providers/settings_provider.dart';
import '../../shared/providers/sync_provider.dart';
import '../source_list/source_list_controller.dart';
import 'grouped_items.dart';
import 'scroll_read_buffer.dart';

final readingLengthProvider = StateProvider.family<ReadingLength?, String>((ref, _) {
  ref.watch(accountSwitchProvider);
  return null;
});

/// Provider family for article list controllers, keyed by timeline ID.
final articleListControllerProvider = StateNotifierProvider.family<
    ArticleListController, AsyncValue<ArticleListState>, String>(
  (ref, timelineId) {
    ref.watch(sortOrderProvider);
    ref.watch(timelineSinceProvider);
    ref.watch(hideReadArticlesProvider);
    ref.watch(accountSwitchProvider);
    return ArticleListController(ref, timelineId, ref.watch(readingLengthProvider(timelineId)));
  },
);

/// Controller for the article list page.
///
/// Manages article data loading, pagination, and refresh
/// for a specific timeline.
class ArticleListController
    extends StateNotifier<AsyncValue<ArticleListState>> {
  static const _log = AppLogger('ArticleList');

  final Ref _ref;
  final String timelineId;
  final ReadingLength? readingLength;

  late final ArticleRepository _articleRepo;
  late final FeedRepository _feedRepo;
  late final TagRepository _tagRepo;

  late final FeedRefreshService _refreshService;
  late final SyncBridge _syncBridge;

  static const int _pageSize = 30;
  int _loadGeneration = 0;
  int? _lastId;
  int updateCount = 0;
  Object window = Object();
  int? get accountId => _accountId;
  // Anchor the cursor to the same window until the next reload.
  DateTime? _recentAsOf;
  DateTime? get recentAsOf => _recentAsOf;
  bool _isLoadingInitial = false;
  bool _isLoadingMore = false;

  // ─── Filter timeline scan cache ────────────────────────────
  //
  // Keyword filters can only be evaluated in Dart, so the page request used to
  // re-read `(offset + limit) * 3` rows from the top and re-match all of them —
  // for a 200-item filtered timeline the last page scanned ~600 rows and ran
  // the matcher over every one of them, on every page. The matches are now kept
  // and the raw rows are scanned at most once.
  List<FeedItem>? _filterMatches;
  Map<int, FeedType>? _filterFeedTypes;
  FeedItem? _filterCursor;
  bool _filterExhausted = false;
  int? _filterCacheId;

  /// How many raw rows one scan step pulls.
  static const int _filterScanStep = 200;

  void _resetFilterCache() {
    _filterMatches = null;
    _filterFeedTypes = null;
    _filterCursor = null;
    _filterExhausted = false;
    _filterCacheId = null;
  }

  /// Articles scrolled past the viewport, waiting to be persisted.
  final ScrollReadBuffer _scrollReadBuffer = ScrollReadBuffer();
  Timer? _scrollReadTimer;

  /// How long scrolled-past articles are batched before one write + push.
  static const _scrollReadDebounce = Duration(milliseconds: 800);

  /// Per-account feed metadata cache so pagination doesn't re-fetch feeds
  /// already seen this session. Keyed by accountId because feeds are
  /// account-scoped — a cross-account cache would serve stale metadata
  /// after a switch.
  final Map<int, Map<int, Feed>> _feedMetaCacheByAccount = {};

  ArticleListController(this._ref, this.timelineId, this.readingLength)
      : super(const AsyncValue.loading()) {
    _articleRepo = _ref.read(articleRepositoryProvider);
    _feedRepo = _ref.read(feedRepositoryProvider);
    _tagRepo = _ref.read(tagRepositoryProvider);
    _refreshService = _ref.read(feedRefreshServiceProvider);
    _syncBridge = _ref.read(syncBridgeProvider);
    _loadInitial();
  }

  /// Active account resolved once at load time.
  ///
  /// Reading `accountSwitchProvider` directly is unsafe: it is async-initialised
  /// and returns null until its first DB read lands, so the read that *creates*
  /// the notifier always yields null. Timeline queries then ran unscoped (every
  /// account's rows) while later pages were scoped.
  int? _accountId;

  /// Gets the current active account ID.
  int? get _activeAccountId => _accountId ?? _ref.read(accountSwitchProvider);

  /// Account scope for a `tag_<id>` timeline.
  ///
  /// Built-in tags are app-global (null scope, matching their badge); custom
  /// tags are scoped to the active account. Legacy rows written before the
  /// association carried an account still resolve, because the tag queries
  /// scope by the *article's* account rather than the association's.
  Future<int?> _tagScope(int tagId, int? accountId) async {
    final tag = await _tagRepo.getTagById(tagId);
    return (tag?.isBuiltIn ?? false) ? null : accountId;
  }

  /// Marks articles the user scrolled past as read.
  ///
  /// The rows are updated in place (no reload) so the list never shifts under
  /// the user's finger, then persisted + pushed to the remote service as one
  /// debounced batch. Already-read and already-seen ids are ignored.
  void markReadOnScroll(List<int> ids) {
    if (ids.isEmpty) return;
    final current = state.valueOrNull;
    if (current == null) return;

    final reported = ids.toSet();
    final unread = <int>{
      for (final item in current.items)
        if (!item.isRead && reported.contains(item.id)) item.id,
    };
    if (unread.isEmpty) return;

    final fresh = _scrollReadBuffer.markSeen(unread);
    if (fresh.isEmpty) return;

    final freshIds = fresh.toSet();
    state = AsyncData(
      ArticleListState(
        items: [
          for (final item in current.items)
            freshIds.contains(item.id) ? item.copyWith(isRead: true) : item,
        ],
        feedTitles: current.feedTitles,
        feedIcons: current.feedIcons,
        hasMore: current.hasMore,
      ),
    );

    _scrollReadBuffer.enqueue(fresh);
    _scrollReadTimer?.cancel();
    _scrollReadTimer = Timer(_scrollReadDebounce, _flushScrollReads);
  }

  /// Persists the batched scrolled-past articles and pushes them remotely.
  Future<void> _flushScrollReads() async {
    final batch = _scrollReadBuffer.takePending();
    if (batch.isEmpty) return;

    _log.info('markReadOnScroll: persisting ${batch.length} articles');
    try {
      await _syncBridge.markAsReadWithSync(batch, accountId: _activeAccountId);
    } catch (e, st) {
      _log.error('markReadOnScroll: failed', error: e, stackTrace: st);
      return;
    }

    // Badge refresh only — coalesced so scrolling doesn't reload the sources.
    if (mounted) {
      _ref.read(sourceListControllerProvider.notifier).scheduleReload();
    }
  }

  @override
  void dispose() {
    _scrollReadTimer?.cancel();
    // Don't lose what was already scrolled past: `ref` is unusable here, but
    // the sync bridge reference stays valid for the in-flight write.
    final pending = _scrollReadBuffer.takePending();
    if (pending.isNotEmpty) {
      unawaited(
        _syncBridge
            .markAsReadWithSync(pending, accountId: _accountId)
            .catchError((_) {}),
      );
    }
    super.dispose();
  }

  /// Loads the initial page of articles.
  Future<void> _loadInitial() async {
    _log.info('_loadInitial: timelineId=$timelineId');
    final generation = ++_loadGeneration;
    _isLoadingInitial = true;
    if (timelineId == 'recent') _recentAsOf = _ref.read(timelineClockProvider)();
    _resetFilterCache();
    try {
      final accountId =
          await _ref.read(accountSwitchProvider.notifier).resolve();
      if (!mounted || generation != _loadGeneration) return;
      final previous = _lastId;
      final newest = AppDatabase.isInitialized
          ? (await AppDatabase.instance.customSelect('SELECT max(id) AS id FROM feed_items').getSingle()).readNullable<int>('id') ?? 0
          : null;
      if (!mounted || generation != _loadGeneration) return;
      var updates = 0;
      if (previous != null && newest != null && newest > previous) {
        FeedItem? cursor;
        while (true) {
          final added = await _loadItems(after: cursor, offset: updates,
              limit: _filterScanStep, accountId: accountId, generation: generation,
              insertedAfter: previous);
          if (!mounted || generation != _loadGeneration) return;
          updates += added.length;
          if (added.length < _filterScanStep) break;
          cursor = added.last;
        }
        _resetFilterCache();
      }
      final items = await _loadItems(
        offset: 0,
        limit: _pageSize,
        accountId: accountId,
        generation: generation,
      );
      final feedMeta = await _loadFeedMetadata(items, accountId);
      if (!mounted || generation != _loadGeneration) return;
      _accountId = accountId;
      _lastId = newest;
      updateCount += updates;
      window = Object();
      state = AsyncValue.data(ArticleListState(
        items: items,
        feedTitles: feedMeta.titles,
        feedIcons: feedMeta.icons,
        hasMore: items.length >= _pageSize,
      ));
    } catch (e, st) {
      if (mounted && generation == _loadGeneration) {
        state = AsyncValue.error(e, st);
      }
    } finally {
      if (generation == _loadGeneration) _isLoadingInitial = false;
    }
  }

  /// Loads more articles (infinite scroll).
  Future<void> loadMore({int limit = _pageSize}) async {
    if (_isLoadingInitial || _isLoadingMore) return;
    final currentState = state.valueOrNull;
    if (currentState == null || !currentState.hasMore) return;

    _isLoadingMore = true;
    final generation = _loadGeneration;
    final offset = currentState.items.length;
    final accountId = _accountId;
    _log.info('loadMore: offset=$offset');

    try {
      final newItems = await _loadItems(
        after: currentState.items.last,
        offset: offset,
        limit: limit,
        accountId: accountId,
        generation: generation,
      );
      final feedMeta = await _loadFeedMetadata(newItems, accountId);
      if (!mounted || generation != _loadGeneration) return;
      // Rows may have been marked read while the page was being fetched.
      final latest = state.requireValue;
      state = AsyncValue.data(ArticleListState(
        items: [...latest.items, ...newItems],
        feedTitles: {...latest.feedTitles, ...feedMeta.titles},
        feedIcons: {...latest.feedIcons, ...feedMeta.icons},
        hasMore: newItems.length >= limit,
      ));
    } catch (_) {
      // The next scroll can retry the same page.
    } finally {
      _isLoadingMore = false;
    }
  }

  /// Reloads the timeline from local storage without triggering a remote
  /// sync. Use after read/star state changes so the list reflects them
  /// immediately (e.g. hide-read removing the just-read article).
  Future<void> reload() => _loadInitial();

  /// Refreshes the timeline (pull-to-refresh).
  ///
  /// With a sync account the remote service is the source of truth, so this
  /// runs a sync and nothing else — fetching every feed's RSS URL directly
  /// used to import articles that had no remote id mapping (their read/star
  /// state could then never be pushed back).
  Future<void> refresh() async {
    _log.info(
        'refresh: timelineId=$timelineId, activeAccountId=$_activeAccountId');

    if (_activeAccountId != null) {
      if (!await _syncBridge.canSync()) {
        throw StateError('Unable to connect to the sync account');
      }
      final result = await _syncBridge.triggerIncrementalSync();
      if (result.hasErrors) throw StateError(result.errors.values.join(', '));
    } else {
      final result = await _refreshService.refreshAll();
      if (result.hasErrors) throw StateError('Some feeds failed to refresh');
    }

    if (!mounted) return;

    // Then reload the list
    await _loadInitial();
  }

  /// Snapshot the visible order, including rows beyond the loaded pages.
  Future<List<int>> unreadRange(int anchorId, {required bool above}) async {
    final generation = _loadGeneration;
    final grouped = _ref.read(groupByFeedProvider);
    final current = state.requireValue;
    final rows = [...current.items];
    if (rows.isEmpty || !rows.any((item) => item.id == anchorId)) return [];
    if (current.hasMore && (!above || grouped)) {
      while (true) {
        final next = await _loadItems(after: rows.last, offset: rows.length,
            limit: _filterScanStep, accountId: _accountId, generation: generation);
        if (!mounted || generation != _loadGeneration) return [];
        rows.addAll(next);
        if (next.length < _filterScanStep) break;
      }
    }
    final ordered = grouped
        ? groupItemsByFeed(rows).whereType<GroupedArticle>().map((row) => row.item).toList()
        : rows;
    final at = ordered.indexWhere((item) => item.id == anchorId);
    final range = above ? ordered.take(at) : ordered.skip(at + 1);
    final edge = _recentAsOf == null ? null :
        _ref.read(timelineClockProvider)().subtract(const Duration(hours: 24));
    return [for (final item in range)
      if (!item.isRead && item.accountId == _accountId &&
          (edge == null || !item.publishedAt.isBefore(edge))) item.id];
  }

  Future<void> markRangeAsRead(List<int> ids, Object expectedWindow) async {
    if (!mounted || window != expectedWindow || ids.isEmpty) return;
    for (var start = 0; start < ids.length; start += _filterScanStep) {
      if (!mounted || window != expectedWindow) return;
      await _syncBridge.markAsReadWithSync(
        ids.skip(start).take(_filterScanStep).toList(), accountId: _accountId);
    }
    if (mounted) await reload();
    if (mounted) await _ref.read(sourceListControllerProvider.notifier).reload();
  }

  /// Marks all articles in the current timeline as read (with remote sync).
  Future<bool> markAllAsRead() async {
    _log.info('markAllAsRead: timelineId=$timelineId');
    final accountId = _activeAccountId;
    final queue = _ref.read(syncQueueProvider);
    final pendingBefore =
        accountId == null ? 0 : await queue.getQueueSize(accountId);
    try {
      if (!mounted) return false;
      if (accountId == null || readingLength != null || timelineId == 'recent' ||
          _ref.read(timelineSinceProvider) != null ||
          SmartList.from(timelineId) != null || timelineId.startsWith('filter_')) {
        // Limit remote read updates to IDs inside the visible scope.
        final generation = _loadGeneration;
        // A long-open list may contain rows that have aged out since opening.
        final readSince = _recentAsOf == null
            ? null
            : _ref.read(timelineClockProvider)().subtract(const Duration(hours: 24));
        FeedItem? cursor;
        var offset = 0;
        while (mounted && generation == _loadGeneration) {
          final page = await _loadItems(
            offset: offset,
            limit: _filterScanStep,
            after: cursor,
            readSince: readSince,
            accountId: accountId,
            generation: generation,
          );
          if (!mounted || generation != _loadGeneration) break;
          final ids = [
            for (final item in page)
              if (!item.isRead) item.id
          ];
          if (ids.isNotEmpty) {
            await _syncBridge.markAsReadWithSync(ids, accountId: accountId);
          }
          if (page.length < _filterScanStep) break;
          cursor = page.last;
          offset += page.length;
        }
      } else if (timelineId == 'all' || timelineId == 'unread') {
        await _syncBridge.markAllAsReadWithSync(accountId: accountId);
      } else if (timelineId.startsWith('feed_')) {
        final feedId = int.tryParse(timelineId.substring(5));
        if (feedId != null) {
          await _syncBridge.markFeedAsReadWithSync(feedId,
              accountId: accountId);
        }
      } else if (timelineId.startsWith('folder_')) {
        final folderId = int.tryParse(timelineId.substring(7));
        if (folderId != null) {
          final feeds =
              await _feedRepo.getFeedsByFolder(folderId, accountId: accountId);
          await Future.wait([
            for (final feed in feeds)
              _syncBridge.markFeedAsReadWithSync(feed.id, accountId: accountId),
          ]);
        }
      } else if (timelineId == 'articles' ||
          timelineId == 'podcasts' ||
          timelineId == 'videos') {
        // Scope mark-all-read to this content type only — the account-wide
        // markAllAsRead(accountId:) would nuke unread state across every
        // timeline. markAllAsRead accepts the timeline name directly.
        // Local-only (no remote content-type sync); matches prior behavior.
        await _articleRepo.markAllAsRead(
          accountId: accountId,
          contentType: timelineId,
        );
      } else if (timelineId.startsWith('tag_')) {
        final tagId = int.tryParse(timelineId.substring(4));
        if (tagId != null) {
          final itemIds = await _tagRepo.getItemIdsByTag(
            tagId,
            accountId: await _tagScope(tagId, accountId),
          );
          if (itemIds.isNotEmpty) {
            await _syncBridge.markAsReadWithSync(itemIds, accountId: accountId);
          }
        }
      }
      // Reload the list to reflect changes
      if (mounted) await _loadInitial();
      if (mounted) {
        await _ref.read(sourceListControllerProvider.notifier).reload();
      }
      return accountId != null &&
          await queue.getQueueSize(accountId) > pendingBefore;
    } catch (e, st) {
      _log.error('markAllAsRead failed', error: e, stackTrace: st);
      rethrow;
    }
  }

  /// Toggles the persisted "hide read articles" setting and reloads.
  Future<void> toggleHideRead() async {
    await _ref.read(settingsProvider.notifier).toggleHideReadArticles();
  }

  /// Loads items based on the timeline type, filtered by active account.
  Future<List<FeedItem>> _loadItems({
    FeedItem? after,
    DateTime? readSince,
    int? insertedAfter,
    required int offset,
    required int limit,
    required int? accountId,
    required int generation,
  }) async {
    final oldestFirst = _ref.read(sortOrderProvider) == SortOrder.oldest;
    if (timelineId.startsWith('filter_')) {
      return _loadFilterItems(
        after: after,
        insertedAfter: insertedAfter,
        offset: offset,
        limit: limit,
        accountId: accountId,
        oldestFirst: oldestFirst,
        generation: generation,
      );
    }

    var since = _ref.read(timelineSinceProvider);
    if (readSince != null && (since == null || readSince.isAfter(since))) {
      since = readSince;
    }
    final hideRead = _ref.read(hideReadArticlesProvider);
    final contentType = switch (timelineId) {
      'articles' => ContentType.article,
      'podcasts' => ContentType.audio,
      'videos' => ContentType.video,
      _ => null,
    };
    List<int>? feedIds;
    if (timelineId.startsWith('feed_')) {
      final feedId = int.tryParse(timelineId.substring(5));
      if (feedId == null) return [];
      feedIds = [feedId];
    } else if (timelineId.startsWith('folder_')) {
      final folderId = int.tryParse(timelineId.substring(7));
      if (folderId == null) return [];
      final feeds =
          await _feedRepo.getFeedsByFolder(folderId, accountId: accountId);
      feedIds = feeds.map((feed) => feed.id).toList();
    }

    final tagId = timelineId.startsWith('tag_')
        ? int.tryParse(timelineId.substring(4))
        : null;
    final smartList = SmartList.from(timelineId);
    if (smartList == null && tagId == null &&
        feedIds == null &&
        contentType == null &&
        timelineId != 'all' &&
        timelineId != 'recent' &&
        timelineId != 'unread') {
      return [];
    }
    return _articleRepo.getTimelinePage(
      smartList: smartList,
      after: after,
      since: since,
      recentAsOf: _recentAsOf,
      insertedAfter: insertedAfter,
      readingLength: readingLength,
      limit: limit,
      offset: offset,
      oldestFirst: oldestFirst,
      unreadOnly: timelineId == 'unread' || (hideRead && tagId == null),
      accountId: tagId == null ? accountId : await _tagScope(tagId, accountId),
      feedIds: feedIds,
      contentType: contentType,
      tagId: tagId,
    );
  }

  /// Pages through a `filter_*` timeline, scanning raw rows at most once.
  ///
  /// Keyword filters can only be evaluated in Dart, so the old code re-read
  /// `(offset + limit) * 3` rows from the top for *every* page and re-matched
  /// all of them — a 200-item filtered timeline re-scanned ~600 rows per page.
  Future<List<FeedItem>> _loadFilterItems({
    FeedItem? after,
    int? insertedAfter,
    required int offset,
    required int limit,
    required int? accountId,
    required bool oldestFirst,
    required int generation,
  }) async {
    final filterId = int.tryParse(timelineId.substring(7));
    if (filterId == null) return [];

    if (_filterCacheId != filterId) {
      _resetFilterCache();
      _filterCacheId = filterId;
    }

    final db = AppDatabase.instance;
    final filter = await (db.select(db.filters)
          ..where((t) => t.id.equals(filterId)))
        .getSingleOrNull();
    if (!mounted || generation != _loadGeneration || filter == null || filter.accountId != accountId) return [];
    if (filter.savedSearch != null) {
      final search = SavedSearch.decode(filter.savedSearch!);
      return ArticleSearch(db).find(search.query, limit, accountId, search.options,
        after: after, oldestFirst: oldestFirst, insertedAfter: insertedAfter, readingLength: readingLength);
    }

    var feedTypes = _filterFeedTypes;
    if (feedTypes == null) {
      final feeds = await _feedRepo.getAllFeeds(accountId: accountId);
      if (!mounted || generation != _loadGeneration) return [];
      feedTypes = {for (final feed in feeds) feed.id: feed.type};
      _filterFeedTypes = feedTypes;
    }

    final matcher = FilterMatcher(filter);
    final matches = _filterMatches ??= <FeedItem>[];

    final since = _ref.read(timelineSinceProvider);
    while (matches.length < offset + limit && !_filterExhausted) {
      final rows = await _articleRepo.getTimelinePage(
        since: since,
        includeContent: matcher.needsContent,
        insertedAfter: insertedAfter,
        readingLength: readingLength,
        unreadOnly: false,
        limit: _filterScanStep,
        after: _filterCursor,
        offset: 0,
        oldestFirst: oldestFirst,
        accountId: accountId,
      );
      if (!mounted || generation != _loadGeneration) return [];
      if (rows.isNotEmpty) _filterCursor = rows.last;
      if (rows.length < _filterScanStep) _filterExhausted = true;
      for (final row in rows) {
        if (matcher.matches(row, feedTypes[row.feedId] ?? FeedType.blog)) {
          matches.add(row.content == null
              ? row
              : row.copyWith(content: const Value(null)));
        }
      }
      if (rows.isEmpty) break;
    }

    if (offset >= matches.length) return [];
    final end = (offset + limit).clamp(0, matches.length);
    return matches.sublist(offset, end);
  }

  /// Loads feed titles and icons for the given items.
  Future<_FeedMetadata> _loadFeedMetadata(
      List<FeedItem> items, int? accountId) async {
    final titles = <int, String>{};
    final icons = <int, String?>{};
    final feedIds = items.map((i) => i.feedId).toSet();
    // Per-account session cache so pagination doesn't re-fetch feeds already
    // seen. Keyed by accountId because feeds are account-scoped — a
    // cross-account cache would serve stale metadata after a switch.
    final cache = _feedMetaCacheByAccount.putIfAbsent(
        accountId ?? 0, () => <int, Feed>{});
    final missing = feedIds.where((id) => !cache.containsKey(id)).toSet();
    if (missing.isNotEmpty) {
      final fetched =
          await _feedRepo.getFeedsByIds(missing, accountId: accountId);
      cache.addAll(fetched);
    }
    for (final feedId in feedIds) {
      final feed = cache[feedId];
      if (feed != null) {
        titles[feedId] = feed.title;
        icons[feedId] = feed.iconUrl;
      }
    }

    return _FeedMetadata(titles: titles, icons: icons);
  }
}

/// State for the article list page.
class ArticleListState {
  final List<FeedItem> items;
  final Map<int, String> feedTitles;
  final Map<int, String?> feedIcons;
  final bool hasMore;

  const ArticleListState({
    required this.items,
    required this.feedTitles,
    required this.feedIcons,
    required this.hasMore,
  });
}

class _FeedMetadata {
  final Map<int, String> titles;
  final Map<int, String?> icons;

  const _FeedMetadata({required this.titles, required this.icons});
}
