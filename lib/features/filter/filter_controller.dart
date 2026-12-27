import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../data/datasources/local/article_search.dart';
import '../../data/models/feed.dart';
import '../../data/models/search_options.dart';
import '../../data/models/filter_helpers.dart';
import '../../shared/providers/account_provider.dart';
import '../../data/repositories/feed_repository.dart';
import '../../data/repositories/article_repository.dart';
import '../../data/services/filter_action_service.dart';
import '../article_list/article_list_controller.dart';
import '../source_list/source_list_controller.dart';

/// Provider for the list of all filters.
final filtersProvider =
    StateNotifierProvider<FiltersNotifier, AsyncValue<List<Filter>>>(
  (ref) => FiltersNotifier(ref),
);

/// Provider family for a single filter by ID.
final filterByIdProvider = FutureProvider.family<Filter?, int>((ref, id) async {
  ref.watch(accountSwitchProvider);
  final accountId = await ref.read(accountSwitchProvider.notifier).resolve();
  return _findFilter(id, accountId);
});

Future<Filter?> _findFilter(int id, int? accountId) {
  final db = AppDatabase.instance;
  return (db.select(db.filters)
        ..where((t) => t.id.equals(id) & t.accountId.equalsNullable(accountId)))
      .getSingleOrNull();
}

/// Provider for filter timeline items, keyed by filter ID.
final filterTimelineProvider = StateNotifierProvider.family<
    FilterTimelineController, AsyncValue<FilterTimelineState>, int>(
  (ref, filterId) {
    ref.watch(accountSwitchProvider);
    return FilterTimelineController(ref, filterId);
  },
);

/// Notifier that manages the list of all filters.
class FiltersNotifier extends StateNotifier<AsyncValue<List<Filter>>> {
  AppDatabase get _db => AppDatabase.instance;

  final Ref _ref;

  FiltersNotifier(this._ref) : super(const AsyncValue.loading()) {
    _ref.listen(accountSwitchProvider, (_, __) {
      state = const AsyncValue.loading();
      _load();
    });
    _load();
  }

  Future<void> _load() async {
    try {
      final accountId =
          await _ref.read(accountSwitchProvider.notifier).resolve();
      final filters = await (_db.select(_db.filters)
            ..where((t) => t.accountId.equalsNullable(accountId))
            ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]))
          .get();
      if (mounted && _ref.read(accountSwitchProvider) == accountId) {
        state = AsyncValue.data(filters);
      }
    } catch (e, st) {
      if (mounted) state = AsyncValue.error(e, st);
    }
  }

  /// Creates a new filter.
  Future<Filter> createFilter({
    SavedSearch? search,
    required String name,
    List<String> includeKeywords = const [],
    FilterMatchMode matchMode = FilterMatchMode.any,
    List<String> excludeKeywords = const [],
    List<String> mediaTypes = const [],
    List<String> feedTypes = const [],
    bool matchWholeWord = false,
  }) async {
    final accountId = await _ref.read(accountSwitchProvider.notifier).resolve();
    if (search != null && !search.isValid) throw const InvalidSavedSearch();
    final allFilters = await (_db.select(_db.filters)
          ..where((t) => t.accountId.equalsNullable(accountId)))
        .get();
    if (!mounted || _ref.read(accountSwitchProvider) != accountId) {
      throw StateError('Account changed');
    }
    final maxOrder = allFilters.isEmpty
        ? 0
        : allFilters.map((f) => f.sortOrder).reduce((a, b) => a > b ? a : b);

    final now = DateTime.now();
    final id = await _db.into(_db.filters).insert(
          FiltersCompanion.insert(
            name: name,
            accountId: Value(accountId),
            savedSearch: Value(search?.encode()),
            includeKeywords:
                Value(encodeFilterIncludeKeywords(includeKeywords, matchMode)),
            excludeKeywords: Value(jsonEncode(excludeKeywords)),
            mediaTypes: Value(jsonEncode(mediaTypes)),
            feedTypes: Value(jsonEncode(feedTypes)),
            matchWholeWord: Value(matchWholeWord),
            sortOrder: Value(maxOrder + 1),
            createdAt: now,
            updatedAt: now,
          ),
        );

    final filter = await (_db.select(_db.filters)
          ..where((t) => t.id.equals(id)))
        .getSingle();
    await _refreshHome(id);
    return filter;
  }

  /// Updates an existing filter.
  Future<void> updateFilter(
    int filterId, {
    SavedSearch? search,
    required String name,
    List<String> includeKeywords = const [],
    FilterMatchMode matchMode = FilterMatchMode.any,
    List<String> excludeKeywords = const [],
    List<String> mediaTypes = const [],
    List<String> feedTypes = const [],
    bool matchWholeWord = false,
  }) async {
    final accountId = await _ref.read(accountSwitchProvider.notifier).resolve();
    final filter = await _findFilter(filterId, accountId);
    if (!mounted ||
        _ref.read(accountSwitchProvider) != accountId ||
        filter == null) {
      throw StateError('Filter unavailable for this account');
    }
    if (search != null && !search.isValid) throw const InvalidSavedSearch();
    if (search == null && filter.savedSearch != null) {
      SavedSearch.decode(filter.savedSearch!);
    }
    final updated = await (_db.update(_db.filters)
          ..where((t) =>
              t.id.equals(filterId) & t.accountId.equalsNullable(accountId)))
        .write(FiltersCompanion(
      name: Value(name),
      savedSearch:
          search == null ? const Value.absent() : Value(search.encode()),
      includeKeywords:
          Value(encodeFilterIncludeKeywords(includeKeywords, matchMode)),
      excludeKeywords: Value(jsonEncode(excludeKeywords)),
      mediaTypes: Value(jsonEncode(mediaTypes)),
      feedTypes: Value(jsonEncode(feedTypes)),
      matchWholeWord: Value(matchWholeWord),
      updatedAt: Value(DateTime.now()),
    ));
    if (updated == 0) throw StateError('Filter unavailable for this account');
    await _refreshHome(filterId);
  }

  /// Deletes a filter by ID.
  Future<void> deleteFilter(int filterId) async {
    final accountId = await _ref.read(accountSwitchProvider.notifier).resolve();
    if (!mounted || _ref.read(accountSwitchProvider) != accountId) return;
    final deleted = await (_db.delete(_db.filters)
          ..where((t) =>
              t.id.equals(filterId) & t.accountId.equalsNullable(accountId)))
        .go();
    if (deleted > 0) {
      await FilterActionService(db: _db).deleteConfig(
        accountId: accountId,
        filterId: filterId,
      );
    }
    await _refreshHome(filterId);
  }

  Future<void> _refreshHome(int filterId) async {
    _ref.invalidate(filterByIdProvider(filterId));
    _ref.invalidate(filterTimelineProvider(filterId));
    _ref.invalidate(articleListControllerProvider('filter_$filterId'));
    _ref.invalidate(sourceListControllerProvider);
    await _load();
  }

  /// Reorders filters by updating their sortOrder.
  Future<void> reorderFilters(List<int> filterIds) async {
    final accountId = await _ref.read(accountSwitchProvider.notifier).resolve();
    if (!mounted || _ref.read(accountSwitchProvider) != accountId) return;
    await _db.batch((batch) {
      for (int i = 0; i < filterIds.length; i++) {
        batch.update(
          _db.filters,
          FiltersCompanion(sortOrder: Value(i)),
          where: ($FiltersTable t) =>
              t.id.equals(filterIds[i]) & t.accountId.equalsNullable(accountId),
        );
      }
    });
    await _load();
  }

  /// Reloads the filter list.
  Future<void> reload() => _load();
}

/// Controller for a filter's timeline (matching articles).
class FilterTimelineController
    extends StateNotifier<AsyncValue<FilterTimelineState>> {
  final Ref _ref;
  final int filterId;

  late final ArticleRepository _articleRepo;
  late final FeedRepository _feedRepo;

  static const int _pageSize = 30;
  int _currentOffset = 0;
  bool _isLoadingMore = false;

  /// Per-account feed metadata cache so pagination doesn't re-fetch feeds
  /// already seen this session. Keyed by accountId because feeds are
  /// account-scoped.
  final Map<int, Map<int, Feed>> _feedMetaCacheByAccount = {};

  FilterTimelineController(this._ref, this.filterId)
      : super(const AsyncValue.loading()) {
    _articleRepo = _ref.read(articleRepositoryProvider);
    _feedRepo = _ref.read(feedRepositoryProvider);
    _loadInitial();
  }

  AppDatabase get _db => AppDatabase.instance;

  /// Loads the initial page of filtered articles.
  Future<void> _loadInitial() async {
    try {
      _currentOffset = 0;
      final accountId =
          await _ref.read(accountSwitchProvider.notifier).resolve();
      final filter = await _findFilter(filterId, accountId);
      if (!mounted) return;
      if (filter == null) {
        state = const AsyncValue.data(FilterTimelineState(
          items: [],
          feedTitles: {},
          feedIcons: {},
          hasMore: false,
        ));
        return;
      }

      final items =
          await _loadFilteredItems(filter, offset: 0, limit: _pageSize);
      final feedMeta = await _loadFeedMetadata(items, accountId);
      if (!mounted) return;

      state = AsyncValue.data(FilterTimelineState(
        items: items,
        feedTitles: feedMeta.titles,
        feedIcons: feedMeta.icons,
        hasMore: items.length >= _pageSize,
      ));
    } catch (e, st) {
      if (mounted) state = AsyncValue.error(e, st);
    }
  }

  /// Loads more filtered articles (infinite scroll).
  Future<void> loadMore() async {
    if (_isLoadingMore) return;
    final currentState = state.valueOrNull;
    if (currentState == null || !currentState.hasMore) return;

    _isLoadingMore = true;
    _currentOffset += _pageSize;

    try {
      final accountId =
          await _ref.read(accountSwitchProvider.notifier).resolve();
      final filter = await _findFilter(filterId, accountId);
      if (!mounted) return;
      if (filter == null) return;

      final newItems = await _loadFilteredItems(
        filter,
        offset: _currentOffset,
        limit: _pageSize,
      );
      final feedMeta = await _loadFeedMetadata(newItems, accountId);
      if (!mounted) return;

      state = AsyncValue.data(FilterTimelineState(
        items: [...currentState.items, ...newItems],
        feedTitles: {...currentState.feedTitles, ...feedMeta.titles},
        feedIcons: {...currentState.feedIcons, ...feedMeta.icons},
        hasMore: newItems.length >= _pageSize,
      ));
    } on InvalidSavedSearch catch (e, st) {
      if (mounted) state = AsyncValue.error(e, st);
    } catch (e) {
      _currentOffset -= _pageSize;
    } finally {
      _isLoadingMore = false;
    }
  }

  /// Refreshes the filter timeline.
  Future<void> refresh() async {
    await _loadInitial();
  }

  /// Loads articles that match the filter criteria.
  Future<List<FeedItem>> _loadFilteredItems(
    Filter filter, {
    required int offset,
    required int limit,
  }) async {
    if (filter.savedSearch != null) {
      final search = SavedSearch.decode(filter.savedSearch!);
      final rows = await ArticleSearch(_db)
          .find(search.query, offset + limit, filter.accountId, search.options);
      return rows.skip(offset).toList();
    }
    // Load a larger batch and filter in memory
    final batchSize = (offset + limit) * 3;
    // getTimelinePage scopes a null account to local articles.
    final allItems = await _articleRepo.getTimelinePage(
      limit: batchSize,
      offset: 0,
      oldestFirst: false,
      unreadOnly: false,
      includeContent: true,
      accountId: filter.accountId,
    );

    // Build a feed type map for matching
    final feedTypeMap = <int, FeedType>{};
    final feeds = await _feedRepo.getAllFeeds(accountId: filter.accountId);
    for (final feed in feeds) {
      feedTypeMap[feed.id] = feed.type;
    }

    // Apply filter
    final matched = allItems.where((item) {
      final feedType = feedTypeMap[item.feedId] ?? FeedType.blog;
      return filter.matches(item, feedType);
    }).toList();

    // Apply pagination
    if (offset >= matched.length) return [];
    final end = (offset + limit).clamp(0, matched.length);
    return matched.sublist(offset, end);
  }

  /// Loads feed titles and icons for the given items.
  Future<_FeedMeta> _loadFeedMetadata(
      List<FeedItem> items, int? accountId) async {
    final titles = <int, String>{};
    final icons = <int, String?>{};
    final feedIds = items.map((i) => i.feedId).toSet();
    // Per-account session cache so pagination doesn't re-fetch feeds already
    // seen. Keyed by accountId because feeds are account-scoped.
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

    return _FeedMeta(titles: titles, icons: icons);
  }
}

/// State for a filter timeline.
class FilterTimelineState {
  final List<FeedItem> items;
  final Map<int, String> feedTitles;
  final Map<int, String?> feedIcons;
  final bool hasMore;

  const FilterTimelineState({
    required this.items,
    required this.feedTitles,
    required this.feedIcons,
    required this.hasMore,
  });
}

class _FeedMeta {
  final Map<int, String> titles;
  final Map<int, String?> icons;

  const _FeedMeta({required this.titles, required this.icons});
}
