import 'dart:async';

import 'package:drift/drift.dart' show TableUpdateQuery, Value;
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
import '../../data/services/article_duplicates.dart';
import '../../data/services/article_mutes.dart';
import '../../data/services/feed_refresh_service.dart';
import '../../data/services/sync/sync_bridge.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/providers/settings_provider.dart';
import '../../shared/providers/sync_provider.dart';
import '../filter/filter_action_providers.dart';
import '../source_list/source_list_controller.dart';
import 'article_highlights.dart';
import 'article_sources.dart';
import 'grouped_items.dart';
import 'scroll_read_buffer.dart';

final readingLengthProvider = StateProvider.family<ReadingLength?, String>((ref, _) {
  ref.watch(accountSwitchProvider);
  return null;
});

/// Open pages reload in place so their anchor and last known article ID survive.
final timelineSyncProvider = StateProvider<int>((ref) => 0);

/// Provider family for article list controllers, keyed by timeline ID.
final articleListControllerProvider = StateNotifierProvider.family<
    ArticleListController, AsyncValue<ArticleListState>, String>(
  (ref, timelineId) {
    ref.watch(sortOrderProvider);
    ref.watch(timelineSinceProvider);
    ref.watch(hideReadArticlesProvider);
    ref.watch(accountSwitchProvider);
    final controller = ArticleListController(
        ref, timelineId, ref.watch(readingLengthProvider(timelineId)));
    final importing = ref.read(initialImportProvider) != null;
    if (importing) {
      // An empty feed may receive its first articles in the last batch.
      ref.listen(initialImportProvider, (_, importing) {
        if (importing == null &&
            !controller.hasItems) {
          ref.invalidateSelf();
        }
      });
    }
    // Keep the warm page only while the local articles are unchanged.
    StreamSubscription<void>? changes;
    ref.onResume(() => changes?.cancel());
    ref.onDispose(() => changes?.cancel());
    ref.onCancel(() {
      unawaited(controller._flushScrollReads());
      final hadRetained = controller.leaveList();
      if (importing || controller._hasHiddenReads || controller.updateCount > 0 ||
          hadRetained) {
        ref.invalidateSelf();
      } else if (AppDatabase.isInitialized) {
        final db = AppDatabase.instance;
        changes = db.tableUpdates(TableUpdateQuery.onTable(db.feedItems))
            .listen((_) => ref.invalidateSelf());
      }
    });
    return controller;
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
  bool get hasItems => state.valueOrNull?.items.isNotEmpty == true;
  int updateCount = 0;
  Object window = Object();
  bool refreshedWindow = false;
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
  Future<void> _filterScan = Future<void>.value();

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

  late final bool unreadOnly = timelineId == 'unread' ||
      (_ref.read(hideReadArticlesProvider) &&
          !timelineId.startsWith('tag_') &&
          !timelineId.startsWith('filter_') &&
          SmartList.from(timelineId) == null);

  bool get _hasHiddenReads =>
      unreadOnly && (state.valueOrNull?.items.any((row) => row.isRead) ?? false);

  final _opened = <int>{};
  final pendingRemoval = <int>{};

  /// Article currently open in the reader; kept in this list until we leave it.
  int? _currentId;
  FeedItem? _retainedItem;
  bool _retainedPinned = false;

  // Next replaces the detail route. Collect visits until the final pop.
  void openedArticle(int id) {
    _opened.add(id);
    _currentId = id;
    final item = state.valueOrNull?.items.where((row) => row.id == id).firstOrNull;
    if (item != null) {
      _retainedItem = item;
      _retainedPinned = false;
    } else if (_retainedItem?.id != id) {
      _retainedItem = null;
      _retainedPinned = false;
    }
  }

  /// Leaving the list drops the retained row and lets the next visit reload.
  bool leaveList() {
    final hadRetained = _currentId != null && _retainedItem != null;
    _currentId = null;
    _retainedItem = null;
    _retainedPinned = false;
    return hadRetained;
  }

  Future<void> toggleDuplicateGroup(int groupId) async {
    final current = state.valueOrNull;
    if (current == null) return;
    final folded = {...current.foldedGroups};
    final collapse = folded.add(groupId);
    if (!collapse) folded.remove(groupId);
    state = AsyncData(current.withFolded(folded));
    try {
      await DuplicateFoldStore.setFolded(_accountId, groupId, folded: collapse);
    } catch (e, st) {
      _log.error('Failed to persist duplicate fold', error: e, stackTrace: st);
      if (mounted) state = AsyncData(current.withFolded(current.foldedGroups));
    }
  }

  List<FeedItem> _insertOrdered(List<FeedItem> items, FeedItem item) {
    final oldest = _ref.read(sortOrderProvider) == SortOrder.oldest;
    final ascendingId = oldest || timelineId.startsWith('tag_');
    int compare(FeedItem a, FeedItem b) {
      final byDate = oldest
          ? a.publishedAt.compareTo(b.publishedAt)
          : b.publishedAt.compareTo(a.publishedAt);
      if (byDate != 0) return byDate;
      return ascendingId ? a.id.compareTo(b.id) : b.id.compareTo(a.id);
    }
    final index = items.indexWhere((row) => compare(item, row) < 0);
    return [...items.take(index < 0 ? items.length : index), item,
      ...items.skip(index < 0 ? items.length : index)];
  }

  /// Reinserts the opened article after a reload excluded it (hide-read,
  /// unstarred favorites) so the visible list does not jump while reading.
  Future<List<FeedItem>> _withRetained(
      List<FeedItem> items, int generation) async {
    final id = _currentId;
    final cached = _retainedItem;
    if (id == null || cached == null) return items;
    if (items.any((row) => row.id == id)) {
      _retainedPinned = false;
      return items;
    }
    try {
      final row = await _articleRepo.getArticleById(id);
      if (!mounted || generation != _loadGeneration) return items;
      if (row == null || row.accountId != cached.accountId) return items;
      final item = row.content == null
          ? row
          : row.copyWith(content: const Value(null));
      _retainedItem = item;
      _retainedPinned = true;
      return _insertOrdered(items, item);
    } catch (e, st) {
      _log.error('Failed to retain current article', error: e, stackTrace: st);
      return items;
    }
  }

  void _rememberRetained(ArticleListState next) {
    final id = _currentId;
    if (id == null) return;
    final item = next.items.where((row) => row.id == id).firstOrNull;
    if (item != null) _retainedItem = item;
  }

  Future<void> finishReading() async {
    if (!mounted || _opened.isEmpty || !hasItems) return;
    final visited = _opened.toSet();
    _opened.clear();
    if (timelineId.startsWith('filter_')) {
      await reload();
      return;
    }
    final generation = _loadGeneration;
    final tag = timelineId.startsWith('tag_') ? int.tryParse(timelineId.substring(4)) : null;
    final smart = SmartList.from(timelineId);
    final ids = [for (final row in state.requireValue.items) if (visited.contains(row.id)) row.id];
    if (ids.isEmpty) return;
    try {
      final scope = tag == null ? _accountId : await _tagScope(tag, _accountId);
      final updated = <int, FeedItem>{};
      for (var i = 0; i < ids.length; i += 400) {
        final rows = await _articleRepo.getTimelinePage(
          itemIds: ids.skip(i).take(400).toList(),
          tagId: tag,
          smartList: smart,
          accountId: scope,
          limit: 400,
          offset: 0,
          oldestFirst: false,
          unreadOnly: false,
        );
        if (!mounted || generation != _loadGeneration) return;
        for (final row in rows) {
          updated[row.id] = row;
        }
      }
      final currentId = _currentId;
      if (currentId != null && ids.contains(currentId) && !updated.containsKey(currentId)) {
        final row = await _articleRepo.getArticleById(currentId);
        if (!mounted || generation != _loadGeneration) return;
        final cached = _retainedItem;
        if (row != null && (cached == null || row.accountId == cached.accountId)) {
          final item = row.content == null
              ? row
              : row.copyWith(content: const Value(null));
          updated[currentId] = item;
          _retainedItem = item;
        }
      }
      final current = state.requireValue;
      pendingRemoval.removeAll(ids);
      if (unreadOnly) {
        pendingRemoval.addAll(updated.values.where((row) => row.isRead).map((row) => row.id));
      }
      final missing = ids.toSet().difference(updated.keys.toSet());
      final next = current.withUpdates(updated);
      _publish(missing.isEmpty ? next : next.without(missing));
      if (current.hasMore && current.items.every((row) => row.isRead || pendingRemoval.contains(row.id))) {
        await loadMore();
      }
    } catch (e, st) {
      _log.error('Failed to refresh opened articles', error: e, stackTrace: st);
      if (mounted && generation == _loadGeneration) await reload();
    }
  }

  final _groupOrder = <int>{};

  List<GroupedRow> groupedRows(List<FeedItem> items) => groupItemsByFeed(items, order: _groupOrder);

  void removeOffscreen(Set<int> ids) {
    final current = state.requireValue;
    if (_ref.read(groupByFeedProvider)) {
      _groupOrder.addAll(current.items.map((item) => item.feedId));
    }
    pendingRemoval.removeAll(ids);
    _publish(current.without(ids));
  }

  void _publish(ArticleListState next) {
    if (!next.hasMore && pendingRemoval.isNotEmpty && next.items.every((row) => row.isRead)) {
      next = ArticleListState(items: const [], feedTitles: next.feedTitles,
          feedIcons: next.feedIcons, feedFolders: next.feedFolders,
          foldedGroups: next.foldedGroups, hasMore: false);
      pendingRemoval.clear();
    }
    _rememberRetained(next);
    state = AsyncData(next);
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
    final next = current.withUpdates({
      for (final item in current.items)
        if (freshIds.contains(item.id)) item.id: item.copyWith(isRead: true),
    });
    _rememberRetained(next);
    state = AsyncData(next);

    _scrollReadBuffer.enqueue(fresh);
    _scrollReadTimer?.cancel();
    _scrollReadTimer = Timer(_scrollReadDebounce, _flushScrollReads);
  }

  /// Persists the batched scrolled-past articles and pushes them remotely.
  Future<void> _flushScrollReads() async {
    final batch = _scrollReadBuffer.takePending();
    if (batch.isEmpty) return;

    final sources = _ref.read(sourceListControllerProvider.notifier);
    _log.info('markReadOnScroll: persisting ${batch.length} articles');
    try {
      await _syncBridge.markAsReadWithSync(batch, accountId: _activeAccountId);
    } catch (e, st) {
      _log.error('markReadOnScroll: failed', error: e, stackTrace: st);
      return;
    }

    // Badge refresh only — coalesced so scrolling doesn't reload the sources.
    sources.scheduleReload();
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
  Future<void> _loadInitial({bool manualRefresh = false}) async {
    _log.info('_loadInitial: timelineId=$timelineId');
    final generation = ++_loadGeneration;
    _isLoadingInitial = true;
    if (timelineId == 'recent') _recentAsOf = _ref.read(timelineClockProvider)();
    _resetFilterCache();
    try {
      if (_scrollReadBuffer.hasPending) {
        await _flushScrollReads();
        if (!mounted || generation != _loadGeneration) return;
      }
      final accountId =
          await _ref.read(accountSwitchProvider.notifier).resolve();
      if (!mounted || generation != _loadGeneration) return;
      final previous = manualRefresh ? null : _lastId;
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
      final hasMore = items.length >= _pageSize;
      final folded = await DuplicateFoldStore.list(accountId);
      final visibleItems = await _withRetained(items, generation);
      final feedMeta = await _loadFeedMetadata(visibleItems, accountId);
      if (!mounted || generation != _loadGeneration) return;
      _accountId = accountId;
      _lastId = newest;
      refreshedWindow = manualRefresh;
      updateCount = manualRefresh ? 0 : updateCount + updates;
      _groupOrder.clear();
      pendingRemoval.clear();
      window = Object();
      state = AsyncValue.data(ArticleListState(
        items: visibleItems,
        feedTitles: feedMeta.titles,
        feedIcons: feedMeta.icons,
        feedFolders: feedMeta.folders,
        foldedGroups: folded,
        hasMore: hasMore,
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
      var cursor = currentState.items.last;
      final retained = _retainedItem;
      if (_retainedPinned && retained != null && cursor.id == retained.id) {
        // The pinned current row may sit older than the last fetched page;
        // cursor from the newest natural row so paging cannot skip rows.
        cursor = currentState.items.length > 1
            ? currentState.items[currentState.items.length - 2]
            : cursor;
      }
      final newItems = await _loadItems(
        after: cursor,
        offset: offset,
        limit: limit,
        accountId: accountId,
        generation: generation,
      );
      final feedMeta = await _loadFeedMetadata(newItems, accountId);
      if (!mounted || generation != _loadGeneration) return;
      // Rows may have been marked read while the page was being fetched.
      final latest = state.requireValue;
      var merged = [...latest.items, ...newItems];
      final cached = _retainedItem;
      if (_retainedPinned && cached != null) {
        merged.removeWhere((row) => row.id == cached.id);
        merged = _insertOrdered(merged, cached);
      }
      _publish(ArticleListState(
        items: merged,
        feedTitles: {...latest.feedTitles, ...feedMeta.titles},
        feedIcons: {...latest.feedIcons, ...feedMeta.icons},
        feedFolders: {...latest.feedFolders, ...feedMeta.folders},
        foldedGroups: latest.foldedGroups,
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

    final accountId = _activeAccountId;
    if (accountId != null) {
      await _syncBridge.refreshAccount(accountId);
    } else {
      final result = await _refreshService.refreshAll();
      try {
        await _ref.read(filterActionServiceProvider).runPending(
              accountId: accountId,
              isStillActive: () => mounted && accountId == _activeAccountId,
            );
      } catch (_) {
        // Auto actions are best-effort and must never fail a manual refresh.
      }
      if (result.hasErrors) throw StateError('Some feeds failed to refresh');
    }

    if (!mounted) return;

    await _loadInitial(manualRefresh: true);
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
    final sources = ArticleSources(rows);
    var visible = sources.rows;
    if (current.foldedGroups.isNotEmpty) {
      final highlights =
          await _ref.read(articleHighlightsProvider(_accountId).future);
      if (!mounted || generation != _loadGeneration) return [];
      final folders = rows.length == current.items.length
          ? current.feedFolders
          : (await _loadFeedMetadata(rows, _accountId)).folders;
      if (!mounted || generation != _loadGeneration) return [];
      final visibility = DuplicateVisibility(
          DuplicateArticleGroups.build(visible, folders),
          current.foldedGroups,
          highlights);
      visible = visible.where(visibility.isVisible).toList();
    }
    final ordered = grouped
        ? groupedRows(visible).whereType<GroupedArticle>().map((row) => row.item).toList()
        : visible;
    final at = ordered.indexWhere((item) => item.id == anchorId);
    if (at < 0) return [];
    final range = above ? ordered.take(at) : ordered.skip(at + 1);
    final edge = _recentAsOf == null ? null :
        _ref.read(timelineClockProvider)().subtract(const Duration(hours: 24));
    return [for (final item in range)
      if (!item.isRead &&
          item.accountId == _accountId &&
          (edge == null || !item.publishedAt.isBefore(edge)))
        item.id];
  }

  Future<bool> markRangeAsRead(List<int> ids, Object expectedWindow) async {
    if (!mounted || window != expectedWindow || ids.isEmpty) return false;
    if (timelineId.startsWith('filter_')) {
      // The rule can change while the confirmation dialog is open.
      final filter = await _filterForAccount(
          int.parse(timelineId.substring(7)), _accountId);
      if (!mounted || window != expectedWindow || filter == null) return false;
      if (filter.savedSearch != null) SavedSearch.decode(filter.savedSearch!);
    }
    final pending = await _syncBridge.markReadBatch(ids, accountId: _accountId);
    if (mounted) await reload();
    if (mounted) await _ref.read(sourceListControllerProvider.notifier).reload();
    return pending;
  }

  ContentType? get _contentType => switch (timelineId) {
    'articles' => ContentType.article,
    'podcasts' => ContentType.audio,
    'videos' => ContentType.video,
    _ => null,
  };

  /// Marks all articles in the current timeline as read (with remote sync).
  Future<bool> markAllAsRead() async {
    _log.info('markAllAsRead: timelineId=$timelineId');
    final accountId = _activeAccountId;
    final generation = _loadGeneration;
    final expectedWindow = window;
    try {
      final feed = timelineId.startsWith('feed_') ? int.tryParse(timelineId.substring(5)) : null;
      final folder = timelineId.startsWith('folder_') ? int.tryParse(timelineId.substring(7)) : null;
      if (readingLength == null && (feed != null || folder != null ||
          _contentType != null || timelineId == 'unread' || timelineId == 'all')) {
        final ids = await _articleRepo.timelineUnreadIds(
          accountId: accountId,
          feedId: feed,
          folderId: folder,
          contentType: _contentType,
          since: _ref.read(timelineSinceProvider),
        );
        return await markRangeAsRead(ids, expectedWindow);
      }
      // Freeze the selection before writing so retries cannot include later arrivals.
      final readSince = _recentAsOf == null
          ? null
          : _ref.read(timelineClockProvider)().subtract(const Duration(hours: 24));
      final ids = <int>[];
      FeedItem? cursor;
      var offset = 0;
      while (true) {
        final page = await _loadItems(
          offset: offset,
          limit: _filterScanStep,
          after: cursor,
          readSince: readSince,
          accountId: accountId,
          generation: generation,
          // "Mark all as read" covers what the timeline would show, muted
          // rows included, so it stays a plain scan.
          skipMuted: false,
        );
        if (!mounted || generation != _loadGeneration) return false;
        for (final item in page) {
          if (!item.isRead && item.accountId == accountId) ids.add(item.id);
        }
        if (page.length < _filterScanStep) break;
        cursor = page.last;
        offset += page.length;
      }
      return await markRangeAsRead(ids, expectedWindow);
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
    bool skipMuted = true,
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
    final contentType = _contentType;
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
    final scope =
        tagId == null ? accountId : await _tagScope(tagId, accountId);
    final mutes =
        skipMuted ? await ArticleMuteStore.rules(accountId) : MuteRules.empty;
    final excludedFeedIds = mutes.sqlFeedIds;
    Future<List<FeedItem>> fetch({
      FeedItem? cursor,
      required int pageOffset,
      required int take,
    }) =>
        _articleRepo.getTimelinePage(
          smartList: smartList,
          after: cursor,
          since: since,
          recentAsOf: _recentAsOf,
          insertedAfter: insertedAfter,
          readingLength: readingLength,
          limit: take,
          offset: pageOffset,
          oldestFirst: oldestFirst,
          unreadOnly: unreadOnly,
          accountId: scope,
          feedIds: feedIds,
          excludeFeedIds: excludedFeedIds,
          contentType: contentType,
          tagId: tagId,
        );

    if (mutes.isEmpty) {
      return fetch(cursor: after, pageOffset: offset, take: limit);
    }
    // Queries already drop muted sources; keyword matches and the feed-id bind
    // cap are still filtered here, so keep topping up from the last raw row.
    final visible = <FeedItem>[];
    FeedItem? cursor = after;
    var pageOffset = offset;
    while (visible.length < limit) {
      final want = limit - visible.length;
      final rows =
          await fetch(cursor: cursor, pageOffset: pageOffset, take: want);
      if (rows.isEmpty) break;
      visible.addAll(rows.where((row) => !mutes.blocks(row)));
      if (rows.length < want) break;
      cursor = rows.last;
      pageOffset = 0;
    }
    return visible;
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
    final previous = _filterScan;
    final gate = Completer<void>();
    _filterScan = gate.future;
    await previous;
    try {
      return await _loadFilterItemsLocked(
        after: after,
        insertedAfter: insertedAfter,
        offset: offset,
        limit: limit,
        accountId: accountId,
        oldestFirst: oldestFirst,
        generation: generation,
      );
    } finally {
      gate.complete();
    }
  }

  Future<Filter?> _filterForAccount(int filterId, int? accountId) async {
    final db = AppDatabase.instance;
    final filter = await (db.select(db.filters)
          ..where((t) => t.id.equals(filterId)))
        .getSingleOrNull();
    return filter?.accountId == accountId ? filter : null;
  }

  Future<List<FeedItem>> _loadFilterItemsLocked({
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
    final filter = await _filterForAccount(filterId, accountId);
    if (!mounted || generation != _loadGeneration || filter == null) return [];
    final savedSearch = filter.savedSearch;
    if (savedSearch != null) {
      final search = SavedSearch.decode(savedSearch);
      final mutes = await ArticleMuteStore.rules(accountId);
      final visible = <FeedItem>[];
      var cursor = after;
      // Keywords stay in Dart filtering, so keep filling from the raw match.
      while (visible.length < limit) {
        final rows = await ArticleSearch(db).find(search.query, limit, accountId,
            search.options,
            after: cursor,
            oldestFirst: oldestFirst,
            insertedAfter: insertedAfter,
            readingLength: readingLength,
            excludeFeedIds: mutes.sqlFeedIds);
        if (!mounted || generation != _loadGeneration) return [];
        visible.addAll(rows.where((row) => !mutes.blocks(row)));
        if (rows.length < limit) break;
        cursor = rows.last;
      }
      return visible.take(limit).toList();
    }

    var feedTypes = _filterFeedTypes;
    if (feedTypes == null) {
      final feeds = await _feedRepo.getAllFeeds(accountId: accountId);
      if (!mounted || generation != _loadGeneration) return [];
      feedTypes = {for (final feed in feeds) feed.id: feed.type};
      _filterFeedTypes = feedTypes;
    }

    final matcher = FilterMatcher(filter);
    final mutes = await ArticleMuteStore.rules(accountId);
    final matches = _filterMatches ??= <FeedItem>[];

    final since = _ref.read(timelineSinceProvider);
    while (matches.length < offset + limit && !_filterExhausted) {
      final rows = await _articleRepo.getTimelinePage(
        since: since,
        includeContent: matcher.needsContent,
        excludeFeedIds: mutes.sqlFeedIds,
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
        if (matcher.matches(row, feedTypes[row.feedId] ?? FeedType.blog) &&
            !mutes.blocks(row)) {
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

  /// The home row already has the title and icon for this account.
  void seedFeed(Feed feed) {
    final cache = _feedMetaCacheByAccount.putIfAbsent(
        feed.accountId ?? 0, () => <int, Feed>{});
    cache[feed.id] = feed;
  }

  /// Loads feed titles and icons for the given items.
  Future<_FeedMetadata> _loadFeedMetadata(
      List<FeedItem> items, int? accountId) async {
    final titles = <int, String>{};
    final icons = <int, String?>{};
    final folders = <int, int?>{};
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
        folders[feedId] = feed.folderId;
      }
    }

    return _FeedMetadata(titles: titles, icons: icons, folders: folders);
  }
}

/// State for the article list page.
class ArticleListState {
  final List<FeedItem> items;
  final Map<int, String> feedTitles;
  final Map<int, String?> feedIcons;
  final Map<int, int?> feedFolders;
  final Set<int> foldedGroups;
  final bool hasMore;

  // State-only edits leave the list's grouping, deduplication and keys intact.
  final ArticleListState? layout;
  final Map<int, FeedItem> updates;

  ArticleListState withUpdates(Map<int, FeedItem> changes) => ArticleListState(
    items: [for (final item in items) changes[item.id] ?? item],
    layout: layout ?? this,
    updates: {...updates, ...changes},
    feedTitles: feedTitles, feedIcons: feedIcons, feedFolders: feedFolders,
    foldedGroups: foldedGroups, hasMore: hasMore,
  );

  ArticleListState without(Set<int> ids) => ArticleListState(
    items: items.where((row) => !ids.contains(row.id)).toList(),
    updates: updates,
    feedTitles: feedTitles, feedIcons: feedIcons, feedFolders: feedFolders,
    foldedGroups: foldedGroups, hasMore: hasMore,
  );

  /// Folding changes only which rows are shown, never their order.
  ArticleListState withFolded(Set<int> folded) => ArticleListState(
    items: items,
    updates: updates,
    feedTitles: feedTitles, feedIcons: feedIcons, feedFolders: feedFolders,
    foldedGroups: folded, hasMore: hasMore,
  );

  const ArticleListState({
    this.layout,
    this.updates = const {},
    this.feedFolders = const {},
    this.foldedGroups = const {},
    required this.items,
    required this.feedTitles,
    required this.feedIcons,
    required this.hasMore,
  });
}

class _FeedMetadata {
  final Map<int, String> titles;
  final Map<int, String?> icons;
  final Map<int, int?> folders;

  const _FeedMetadata({
    required this.titles,
    required this.icons,
    required this.folders,
  });
}
