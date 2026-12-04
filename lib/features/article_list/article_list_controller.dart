import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/utils/app_logger.dart';
import '../../data/models/feed.dart';
import '../../data/models/feed_item.dart';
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
import 'scroll_read_buffer.dart';

/// Provider family for article list controllers, keyed by timeline ID.
final articleListControllerProvider = StateNotifierProvider.family<
    ArticleListController, AsyncValue<ArticleListState>, String>(
  (ref, timelineId) => ArticleListController(ref, timelineId),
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

  late final ArticleRepository _articleRepo;
  late final FeedRepository _feedRepo;
  late final TagRepository _tagRepo;

  late final FeedRefreshService _refreshService;
  late final SyncBridge _syncBridge;

  static const int _pageSize = 30;
  int _currentOffset = 0;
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
  int _filterScanned = 0;
  bool _filterExhausted = false;
  int? _filterCacheId;

  /// How many raw rows one scan step pulls.
  static const int _filterScanStep = 200;

  void _resetFilterCache() {
    _filterMatches = null;
    _filterFeedTypes = null;
    _filterScanned = 0;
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

  ArticleListController(this._ref, this.timelineId)
      : super(const AsyncValue.loading()) {
    _articleRepo = ArticleRepository();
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
    _ref.read(sourceListControllerProvider.notifier).scheduleReload();
  }

  @override
  void dispose() {
    _scrollReadTimer?.cancel();
    // Don't lose what was already scrolled past: `ref` is unusable here, but
    // the sync bridge reference stays valid for the in-flight write.
    final pending = _scrollReadBuffer.takePending();
    if (pending.isNotEmpty) {
      unawaited(
        _syncBridge.markAsReadWithSync(pending).catchError((_) {}),
      );
    }
    super.dispose();
  }

  /// Loads the initial page of articles.
  Future<void> _loadInitial() async {
    _log.info('_loadInitial: timelineId=$timelineId');
    try {
      // accountSwitchProvider is async-initialized (starts null); gate the
      // initial load on the resolved account id so _loadItems sees a real
      // account instead of null.
      await _ref.read(activeAccountIdProvider.future);
      _accountId = await _ref.read(accountSwitchProvider.notifier).resolve();
      _currentOffset = 0;
      _resetFilterCache();
      final items = await _loadItems(offset: 0, limit: _pageSize);
      final feedMeta = await _loadFeedMetadata(items);

      // A sync-completed refresh can invalidate this notifier mid-load; writing
      // state after dispose throws in debug builds.
      if (!mounted) return;
      state = AsyncValue.data(ArticleListState(
        items: items,
        feedTitles: feedMeta.titles,
        feedIcons: feedMeta.icons,
        hasMore: items.length >= _pageSize,
      ));
    } catch (e, st) {
      if (mounted) state = AsyncValue.error(e, st);
    }
  }

  /// Loads more articles (infinite scroll).
  Future<void> loadMore() async {
    // Guard first: this is called from the scroll listener on every frame while
    // the user is near the bottom, so anything above the guards runs per tick.
    if (_isLoadingMore) return;
    final currentState = state.valueOrNull;
    if (currentState == null || !currentState.hasMore) return;

    _log.info('loadMore: offset=$_currentOffset');

    _isLoadingMore = true;
    _currentOffset += _pageSize;

    try {
      final newItems = await _loadItems(
        offset: _currentOffset,
        limit: _pageSize,
      );
      final feedMeta = await _loadFeedMetadata(newItems);

      // Another refresh may have invalidated this notifier while we loaded.
      if (!mounted) return;
      state = AsyncValue.data(ArticleListState(
        items: [...currentState.items, ...newItems],
        feedTitles: {...currentState.feedTitles, ...feedMeta.titles},
        feedIcons: {...currentState.feedIcons, ...feedMeta.icons},
        hasMore: newItems.length >= _pageSize,
      ));
    } catch (e) {
      // Don't replace state on load-more error, just stop loading
      _currentOffset -= _pageSize;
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

  /// Marks all articles in the current timeline as read (with remote sync).
  Future<bool> markAllAsRead() async {
    _log.info('markAllAsRead: timelineId=$timelineId');
    final accountId = _activeAccountId;
    final queue = _ref.read(syncQueueProvider);
    final pendingBefore = accountId == null ? 0 : await queue.getQueueSize(accountId);
    try {
      if (timelineId == 'all' || timelineId == 'unread') {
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
      } else if (timelineId.startsWith('filter_')) {
        final filterId = int.tryParse(timelineId.substring(7));
        if (filterId != null) {
          final db = AppDatabase.instance;
          final filter = await (db.select(db.filters)
                ..where((t) => t.id.equals(filterId)))
              .getSingleOrNull();
          if (filter != null) {
            final batch = await _articleRepo.getArticles(
              offset: 0,
              accountId: accountId,
            );
            final feeds = await _feedRepo.getAllFeeds(accountId: accountId);
            final feedTypeMap = <int, FeedType>{
              for (final f in feeds) f.id: f.type,
            };
            final matcher = FilterMatcher(filter);
            final matchedIds = batch
                .where((i) =>
                    matcher.matches(i, feedTypeMap[i.feedId] ?? FeedType.blog))
                .map((i) => i.id)
                .toList();
            if (matchedIds.isNotEmpty) {
              await _syncBridge.markAsReadWithSync(matchedIds,
                  accountId: accountId);
            }
          }
        }
      }
      // Reload the list to reflect changes
      if (mounted) await _loadInitial();
      if (mounted) await _ref.read(sourceListControllerProvider.notifier).reload();
      return accountId != null && await queue.getQueueSize(accountId) > pendingBefore;
    } catch (e, st) {
      _log.error('markAllAsRead failed', error: e, stackTrace: st);
      rethrow;
    }
  }

  /// Toggles the persisted "hide read articles" setting and reloads.
  Future<void> toggleHideRead() async {
    await _ref.read(settingsProvider.notifier).toggleHideReadArticles();
    await _loadInitial();
  }

  /// Loads items based on the timeline type, filtered by active account.
  Future<List<FeedItem>> _loadItems({
    required int offset,
    required int limit,
  }) async {
    final accountId = _activeAccountId;

    // Hide read articles when enabled, except for tag/filter timelines where
    // read items are still meaningful (bookmarks, favorites, saved filters).
    final unreadOnly = timelineId == 'unread' ||
        _ref.read(hideReadArticlesProvider);

    // Honor the user's sort-order preference (newest-first vs oldest-first).
    final oldestFirst = _ref.read(sortOrderProvider) == SortOrder.oldest;

    if (timelineId == 'all' || timelineId == 'unread') {
      return _articleRepo.getArticles(
        limit: limit,
        offset: offset,
        unreadOnly: unreadOnly,
        oldestFirst: oldestFirst,
        accountId: accountId,
      );
    }

    if (timelineId == 'articles') {
      return _articleRepo.getArticlesByContentType(
        ContentType.article,
        limit: limit,
        offset: offset,
        unreadOnly: unreadOnly,
        oldestFirst: oldestFirst,
        accountId: accountId,
      );
    }

    if (timelineId == 'podcasts') {
      return _articleRepo.getArticlesByContentType(
        ContentType.audio,
        limit: limit,
        offset: offset,
        unreadOnly: unreadOnly,
        oldestFirst: oldestFirst,
        accountId: accountId,
      );
    }

    if (timelineId == 'videos') {
      return _articleRepo.getArticlesByContentType(
        ContentType.video,
        limit: limit,
        offset: offset,
        unreadOnly: unreadOnly,
        oldestFirst: oldestFirst,
        accountId: accountId,
      );
    }

    if (timelineId.startsWith('feed_')) {
      final feedId = int.tryParse(timelineId.substring(5));
      if (feedId != null) {
        return _articleRepo.getArticlesByFeed(
          feedId,
          limit: limit,
          offset: offset,
          unreadOnly: unreadOnly,
          oldestFirst: oldestFirst,
          accountId: accountId,
        );
      }
    }

    if (timelineId.startsWith('folder_')) {
      final folderId = int.tryParse(timelineId.substring(7));
      if (folderId != null) {
        final feeds =
            await _feedRepo.getFeedsByFolder(folderId, accountId: accountId);
        final feedIds = feeds.map((f) => f.id).toList();
        return _articleRepo.getArticlesByFeeds(
          feedIds,
          limit: limit,
          offset: offset,
          unreadOnly: unreadOnly,
          oldestFirst: oldestFirst,
          accountId: accountId,
        );
      }
    }

    if (timelineId.startsWith('tag_')) {
      final tagId = int.tryParse(timelineId.substring(4));
      if (tagId != null) {
        // Built-in tags (Later / Bookmarks / Favorites) are app-global: their
        // rows are stored unscoped and their badge counts every account. The
        // list must use the same scope, otherwise the badge shows a number
        // while the timeline comes back empty. Custom tags stay account-scoped.
        //
        // Paginated by SQLite: previously every page re-read *all* tagged rows
        // (with their article HTML) and sliced in Dart.
        return _articleRepo.getArticlesByTag(
          tagId,
          limit: limit,
          offset: offset,
          oldestFirst: oldestFirst,
          accountId: await _tagScope(tagId, accountId),
        );
      }
    }

    if (timelineId.startsWith('filter_')) {
      return _loadFilterItems(offset: offset, limit: limit);
    }

    return _articleRepo.getArticles(
        limit: limit,
        offset: offset,
        oldestFirst: oldestFirst,
        accountId: accountId);
  }

  /// Pages through a `filter_*` timeline, scanning raw rows at most once.
  ///
  /// Keyword filters can only be evaluated in Dart, so the old code re-read
  /// `(offset + limit) * 3` rows from the top for *every* page and re-matched
  /// all of them — a 200-item filtered timeline re-scanned ~600 rows per page.
  Future<List<FeedItem>> _loadFilterItems({
    required int offset,
    required int limit,
  }) async {
    final filterId = int.tryParse(timelineId.substring(7));
    if (filterId == null) return [];

    if (_filterCacheId != filterId) {
      _resetFilterCache();
      _filterCacheId = filterId;
    }

    final accountId = _activeAccountId;
    final oldestFirst = _ref.read(sortOrderProvider) == SortOrder.oldest;

    final db = AppDatabase.instance;
    final filter = await (db.select(db.filters)
          ..where((t) => t.id.equals(filterId)))
        .getSingleOrNull();
    if (filter == null) return [];

    _filterFeedTypes ??= {
      for (final feed in await _feedRepo.getAllFeeds(accountId: accountId))
        feed.id: feed.type,
    };
    final feedTypes = _filterFeedTypes!;

    final matcher = FilterMatcher(filter);
    final matches = _filterMatches ??= <FeedItem>[];

    while (matches.length < offset + limit && !_filterExhausted) {
      final rows = await _articleRepo.getArticles(
        limit: _filterScanStep,
        offset: _filterScanned,
        oldestFirst: oldestFirst,
        accountId: accountId,
      );
      _filterScanned += rows.length;
      if (rows.length < _filterScanStep) _filterExhausted = true;
      for (final row in rows) {
        if (matcher.matches(row, feedTypes[row.feedId] ?? FeedType.blog)) {
          matches.add(row);
        }
      }
      if (rows.isEmpty) break;
    }

    if (offset >= matches.length) return [];
    final end = (offset + limit).clamp(0, matches.length);
    return matches.sublist(offset, end);
  }

  /// Loads feed titles and icons for the given items.
  Future<_FeedMetadata> _loadFeedMetadata(List<FeedItem> items) async {
    final titles = <int, String>{};
    final icons = <int, String?>{};
    final feedIds = items.map((i) => i.feedId).toSet();
    final accountId = _activeAccountId;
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
